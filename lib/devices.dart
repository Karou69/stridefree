// Warstwa urządzeń Bluetooth: bieżnia FTMS, czujnik tętna oraz bieżnia demo.
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'fitshow.dart';
import 'l10n.dart';
import 'models.dart';

const kBleLicense = License.nonprofit;

final ftmsService = Guid('1826');
final treadmillDataChar = Guid('2ACD');
final controlPointChar = Guid('2AD9');
final machineStatusChar = Guid('2ADA');
final speedRangeChar = Guid('2AD4');
final inclineRangeChar = Guid('2AD5');
final hrService = Guid('180D');
final hrMeasurementChar = Guid('2A37');

abstract class Treadmill {
  String get name;
  bool get isDemo => false;
  Stream<TreadmillData> get data;
  Stream<bool> get connection;

  double minSpeed = 1.0;
  double maxSpeed = 16.0;
  double minIncline = 0;
  double maxIncline = 15;
  bool supportsIncline = true;

  Future<void> start();
  Future<void> pause();
  Future<void> stop();
  Future<void> setSpeed(double kmh);
  Future<void> setIncline(double pct);
  Future<void> disconnect();
}

class _Reader {
  final List<int> b;
  int i = 0;
  _Reader(this.b);
  bool has(int n) => i + n <= b.length;
  int u8() => b[i++];
  int u16() {
    final v = b[i] | (b[i + 1] << 8);
    i += 2;
    return v;
  }

  int s16() {
    final v = u16();
    return v >= 0x8000 ? v - 0x10000 : v;
  }

  int u24() {
    final v = b[i] | (b[i + 1] << 8) | (b[i + 2] << 16);
    i += 3;
    return v;
  }
}

@visibleForTesting
TreadmillData parseTreadmillData(List<int> bytes) {
  if (bytes.length < 2) return const TreadmillData();
  final r = _Reader(bytes);
  final flags = r.u16();
  bool f(int bit) => (flags & (1 << bit)) != 0;

  double? speed, incline;
  int? dist, kcal, hr, elapsed;
  try {
    if (!f(0) && r.has(2)) speed = r.u16() / 100.0;
    if (f(1) && r.has(2)) r.u16();
    if (f(2) && r.has(3)) dist = r.u24();
    if (f(3) && r.has(4)) {
      incline = r.s16() / 10.0;
      r.s16();
    }
    if (f(4) && r.has(4)) {
      r.u16();
      r.u16();
    }
    if (f(5) && r.has(1)) r.u8();
    if (f(6) && r.has(1)) r.u8();
    if (f(7) && r.has(5)) {
      kcal = r.u16();
      r.u16();
      r.u8();
    }
    if (f(8) && r.has(1)) hr = r.u8();
    if (f(9) && r.has(1)) r.u8();
    if (f(10) && r.has(2)) elapsed = r.u16();
  } catch (_) {}
  return TreadmillData(
    speedKmh: speed,
    inclinePct: incline,
    totalDistanceM: dist,
    kcal: (kcal != null && kcal != 0xFFFF) ? kcal : null,
    heartRate: (hr != null && hr > 0) ? hr : null,
    elapsedS: elapsed,
  );
}

@visibleForTesting
int parseHeartRate(List<int> b) {
  if (b.length < 2) return 0;
  final is16 = (b[0] & 0x01) != 0;
  if (is16 && b.length >= 3) return b[1] | (b[2] << 8);
  return b[1];
}

Future<Treadmill> connectAnyTreadmill(
  BluetoothDevice device, {
  required int age,
  required double weightKg,
  bool fitshowMiles = false,
  bool preferFitShow = false,
}) async {
  if (FlutterBluePlus.isScanningNow) {
    await FlutterBluePlus.stopScan();
  }
  await device.connect(
    license: kBleLicense,
    timeout: const Duration(seconds: 15),
  );
  try {
    final services = await device.discoverServices();
    final ftms = services.where((s) => s.uuid == ftmsService).firstOrNull;
    if (ftms != null && !preferFitShow) {
      return await FtmsTreadmill.attach(device, ftms);
    }
    final fs = await FitShowTreadmill.tryAttach(
      device,
      services,
      age: age,
      weightKg: weightKg,
      miles: fitshowMiles,
    );
    if (fs != null) return fs;
    if (ftms != null) return await FtmsTreadmill.attach(device, ftms);
  } catch (e) {
    try {
      await device.disconnect();
    } catch (_) {}
    rethrow;
  }
  try {
    await device.disconnect();
  } catch (_) {}
  throw Exception(
    tx(
      'Nie znaleziono obsługiwanego protokołu bieżni w tym urządzeniu (FTMS ani FitShow).',
      'No supported treadmill protocol found on this device (FTMS or FitShow).',
    ),
  );
}

class FtmsTreadmill extends Treadmill {
  final BluetoothDevice device;
  BluetoothCharacteristic? _cp;
  final _data = StreamController<TreadmillData>.broadcast();
  final _conn = StreamController<bool>.broadcast();
  final List<StreamSubscription> _subs = [];
  TreadmillData _merged = const TreadmillData();
  Future<void> _writeLock = Future.value();
  List<int>? _lastCommand;
  bool _retryingControl = false;
  bool _paused = false;
  bool _resumingFromPause = false;
  bool _disposed = false;

  FtmsTreadmill._(this.device);

  @override
  String get name => device.platformName.isNotEmpty
      ? device.platformName
      : (device.advName.isNotEmpty ? device.advName : device.remoteId.str);

  @override
  Stream<TreadmillData> get data => _data.stream;

  @override
  Stream<bool> get connection => _conn.stream;

  static Future<FtmsTreadmill> attach(
    BluetoothDevice device,
    BluetoothService ftms,
  ) async {
    final t = FtmsTreadmill._(device);
    await t._setup(ftms);
    return t;
  }

  Future<void> _setup(BluetoothService ftms) async {
    _subs.add(
      device.connectionState.listen((s) {
        if (!_conn.isClosed) {
          _conn.add(s == BluetoothConnectionState.connected);
        }
      }),
    );

    BluetoothCharacteristic? find(Guid g) =>
        ftms.characteristics.where((c) => c.uuid == g).firstOrNull;

    final dataC = find(treadmillDataChar);
    if (dataC != null) {
      _subs.add(
        dataC.onValueReceived.listen((v) {
          if (_data.isClosed) return;
          _merged = _merged.merge(parseTreadmillData(v));
          _data.add(_merged);
        }),
      );
      await dataC.setNotifyValue(true);
    }

    final statusC = find(machineStatusChar);
    if (statusC != null) {
      _subs.add(
        statusC.onValueReceived.listen((v) {
          if (_data.isClosed || v.isEmpty) return;
          final op = v[0];
          if (op == 0x02 || op == 0x03) {
            // 0x02 = Stopped or Paused by User, 0x03 = Safety Key
            _merged = _merged.merge(const TreadmillData(hardwarePaused: true));
            _data.add(_merged);
          } else if (op == 0x04) {
            // 0x04 = Started or Resumed by User
            _merged = _merged.merge(const TreadmillData(hardwarePaused: false));
            _data.add(_merged);
          }
        }),
      );
      try {
        await statusC.setNotifyValue(true);
      } catch (_) {}
    }

    final sr = find(speedRangeChar);
    if (sr != null) {
      try {
        final r = _Reader(await sr.read());
        if (r.has(4)) {
          minSpeed = r.u16() / 100;
          maxSpeed = r.u16() / 100;
        }
      } catch (_) {}
    }

    final ir = find(inclineRangeChar);
    supportsIncline = ir != null;
    if (ir != null) {
      try {
        final r = _Reader(await ir.read());
        if (r.has(4)) {
          minIncline = r.s16() / 10;
          maxIncline = r.s16() / 10;
        }
      } catch (_) {}
    }

    _cp = find(controlPointChar);
    if (_cp != null) {
      _subs.add(_cp!.onValueReceived.listen(_onControlResponse));
      try {
        await _cp!.setNotifyValue(true);
      } catch (_) {}
      await _write([0x00]);
    }
  }

  void _onControlResponse(List<int> v) {
    if (_disposed || v.length < 3 || v[0] != 0x80) return;
    final op = v[1];
    final res = v[2];
    if (res == 0x01) {
      _retryingControl = false;
      if (op == 0x07) _resumingFromPause = false;
      return;
    }
    debugPrint(
      'FTMS CP response op=0x${op.toRadixString(16)} res=0x${res.toRadixString(16)}',
    );
    if (op == 0x07 && _resumingFromPause) {
      _resumingFromPause = false;
      unawaited(
        _write([0x08, 0x01]).then((_) async {
          await Future.delayed(const Duration(milliseconds: 350));
          if (_disposed) return;
          await _write([0x00]);
          await _write([0x07]);
        }),
      );
      return;
    }
    if (res == 0x05 && op != 0x00 && !_retryingControl) {
      _retryingControl = true;
      final retryCmd = _lastCommand;
      unawaited(
        _write([0x00]).then((_) async {
          if (retryCmd != null && !_disposed) {
            await _write(retryCmd);
          }
          _retryingControl = false;
        }),
      );
    }
  }

  Future<void> _write(List<int> bytes) {
    final cp = _cp;
    if (cp == null || _disposed) return Future.value();
    if (bytes.isNotEmpty && bytes[0] != 0x00) {
      _lastCommand = bytes;
    }
    _writeLock = _writeLock.then((_) async {
      if (_disposed) return;
      try {
        await cp.write(bytes, withoutResponse: false);
      } catch (e) {
        debugPrint('FTMS write error: $e');
      }
    });
    return _writeLock;
  }

  @override
  Future<void> start() async {
    final wasPaused = _paused;
    _paused = false;
    _resumingFromPause = wasPaused;
    if (wasPaused) {
      await _write([0x00]);
    }
    await _write([0x07]);
  }

  @override
  Future<void> pause() {
    _paused = true;
    _resumingFromPause = false;
    return _write([0x08, 0x02]);
  }

  @override
  Future<void> stop() {
    _paused = false;
    _resumingFromPause = false;
    return _write([0x08, 0x01]);
  }

  @override
  Future<void> setSpeed(double kmh) {
    final v = (kmh.clamp(minSpeed, maxSpeed) * 100).round();
    return _write([0x02, v & 0xFF, (v >> 8) & 0xFF]);
  }

  @override
  Future<void> setIncline(double pct) {
    if (!supportsIncline) return Future.value();
    var v = (pct.clamp(minIncline, maxIncline) * 10).round();
    if (v < 0) v += 0x10000;
    return _write([0x03, v & 0xFF, (v >> 8) & 0xFF]);
  }

  @override
  Future<void> disconnect() async {
    if (_disposed) return;
    _disposed = true;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    try {
      await device.disconnect();
    } catch (_) {}
    if (!_conn.isClosed) {
      _conn.add(false);
      await _conn.close();
    }
    if (!_data.isClosed) await _data.close();
  }
}

// ---------------------------------------------------------------------------
// Bieżnia Demo – do testowania aplikacji bez sprzętu
// ---------------------------------------------------------------------------

class SimulatedTreadmill extends Treadmill {
  final _data = StreamController<TreadmillData>.broadcast();
  final _conn = StreamController<bool>.broadcast();
  final _rnd = Random();
  Timer? _timer;
  double _speed = 0, _target = 0, _incline = 0, _targetIncline = 0, _dist = 0;
  bool _running = false;

  SimulatedTreadmill() {
    maxSpeed = 18;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  String get name => tx('Bieżnia Demo', 'Demo Treadmill');
  @override
  bool get isDemo => true;
  @override
  Stream<TreadmillData> get data => _data.stream;
  @override
  Stream<bool> get connection => _conn.stream;

  void _tick() {
    if (_data.isClosed) return;
    final goal = _running ? _target : 0.0;
    final d = goal - _speed;
    _speed += d.abs() < 0.5 ? d : 0.5 * d.sign;
    final di = _targetIncline - _incline;
    _incline += di.abs() < 1.0 ? di : 1.0 * di.sign;
    _dist += _speed / 3.6;
    final hr = _speed < 0.5
        ? null
        : (70 + _speed * 8 + _incline * 2 + _rnd.nextInt(4)).round();
    _data.add(
      TreadmillData(
        speedKmh: double.parse(_speed.toStringAsFixed(1)),
        inclinePct: _incline,
        totalDistanceM: _dist.round(),
        heartRate: hr,
        hardwarePaused: !_running && _speed < 0.2,
      ),
    );
  }

  @override
  Future<void> start() async {
    _running = true;
    if (_target < minSpeed) _target = 3.0;
  }

  @override
  Future<void> pause() async => _running = false;
  @override
  Future<void> stop() async {
    _running = false;
    _target = 0;
    _targetIncline = 0;
  }

  @override
  Future<void> setSpeed(double kmh) async =>
      _target = kmh.clamp(minSpeed, maxSpeed);
  @override
  Future<void> setIncline(double pct) async =>
      _targetIncline = pct.clamp(minIncline, maxIncline);

  @override
  Future<void> disconnect() async {
    _timer?.cancel();
    if (!_conn.isClosed) {
      _conn.add(false);
      await _conn.close();
    }
    if (!_data.isClosed) await _data.close();
  }
}

// ---------------------------------------------------------------------------
// Czujnik tętna (standard Heart Rate Service 0x180D)
// ---------------------------------------------------------------------------

class HeartRateMonitor {
  final BluetoothDevice device;
  final _hr = StreamController<int>.broadcast();
  final List<StreamSubscription> _subs = [];

  HeartRateMonitor._(this.device);

  String get name => device.platformName.isNotEmpty
      ? device.platformName
      : tx('Czujnik tętna', 'Heart-rate strap');
  Stream<int> get heartRate => _hr.stream;

  static Future<HeartRateMonitor> connect(BluetoothDevice device) async {
    if (FlutterBluePlus.isScanningNow) {
      await FlutterBluePlus.stopScan();
    }
    final m = HeartRateMonitor._(device);
    await device.connect(
      license: kBleLicense,
      timeout: const Duration(seconds: 15),
    );
    try {
      final services = await device.discoverServices();
      final svc = services.where((s) => s.uuid == hrService).firstOrNull;
      final c = svc?.characteristics
          .where((c) => c.uuid == hrMeasurementChar)
          .firstOrNull;
      if (c == null) {
        throw Exception(
          tx(
            'Nie znaleziono usługi pomiaru tętna w tym urządzeniu.',
            'No heart-rate service found on this device.',
          ),
        );
      }
      m._subs.add(
        c.onValueReceived.listen((v) {
          if (!m._hr.isClosed) m._hr.add(parseHeartRate(v));
        }),
      );
      await c.setNotifyValue(true);
      return m;
    } catch (e) {
      try {
        await device.disconnect();
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> disconnect() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    try {
      await device.disconnect();
    } catch (_) {}
    if (!_hr.isClosed) await _hr.close();
  }
}