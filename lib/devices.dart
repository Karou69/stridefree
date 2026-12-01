// Warstwa urządzeń Bluetooth: bieżnia FTMS (priorytetowy Stop, czysty restart z PAU), czujnik tętna oraz demo.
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
final fitnessMachineStatusChar = Guid('2ADA');
final speedRangeChar = Guid('2AD4');
final inclineRangeChar = Guid('2AD5');
final hrService = Guid('180D');
final hrMeasurementChar = Guid('2A37');
final batteryService = Guid('180F');
final batteryLevelChar = Guid('2A19');

class HeartRateSample {
  final int bpm;
  final bool contactDetected;
  final List<int> rrMs;

  const HeartRateSample({
    required this.bpm,
    this.contactDetected = true,
    this.rrMs = const [],
  });
}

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
    if (!f(0) && r.has(2)) {
      final rawSpd = r.u16();
      if (rawSpd != 0xFFFF && rawSpd <= 3500) speed = rawSpd / 100.0;
    }
    if (f(1) && r.has(2)) r.u16();
    if (f(2) && r.has(3)) {
      final rawDist = r.u24();
      if (rawDist != 0xFFFFFF) dist = rawDist;
    }
    if (f(3) && r.has(4)) {
      final rawInc = r.s16();
      r.s16();
      if (rawInc != 0x7FFF) incline = rawInc / 10.0;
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
    if (f(10) && r.has(2)) {
      final rawElapsed = r.u16();
      if (rawElapsed != 0xFFFF) elapsed = rawElapsed;
    }
  } catch (_) {}
  return TreadmillData(
    speedKmh: speed,
    inclinePct: incline,
    totalDistanceM: dist,
    kcal: (kcal != null && kcal != 0xFFFF) ? kcal : null,
    heartRate: (hr != null && hr > 0 && hr != 0xFF) ? hr : null,
    elapsedS: elapsed,
  );
}

@visibleForTesting
HeartRateSample parseHeartRateSample(List<int> b) {
  if (b.length < 2) return const HeartRateSample(bpm: 0);
  final flags = b[0];
  final is16 = (flags & 0x01) != 0;
  final contactSupported = (flags & 0x04) != 0;
  final contactDetected = !contactSupported || (flags & 0x02) != 0;
  final eePresent = (flags & 0x08) != 0;
  final rrPresent = (flags & 0x10) != 0;

  var idx = 1;
  final int bpm;
  if (is16 && idx + 1 < b.length) {
    bpm = b[idx] | (b[idx + 1] << 8);
    idx += 2;
  } else if (idx < b.length) {
    bpm = b[idx++];
  } else {
    return const HeartRateSample(bpm: 0);
  }

  if (eePresent && idx + 1 < b.length) idx += 2;

  final rr = <int>[];
  if (rrPresent) {
    while (idx + 1 < b.length) {
      final raw = b[idx] | (b[idx + 1] << 8);
      idx += 2;
      if (raw > 0) rr.add((raw * 1000 / 1024).round());
    }
  }

  return HeartRateSample(
    bpm: bpm,
    contactDetected: contactDetected,
    rrMs: rr,
  );
}

@visibleForTesting
int parseHeartRate(List<int> b) => parseHeartRateSample(b).bpm;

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
  bool _cpWithoutResponse = false;
  final _data = StreamController<TreadmillData>.broadcast();
  final _conn = StreamController<bool>.broadcast();
  final List<StreamSubscription> _subs = [];
  TreadmillData _merged = const TreadmillData();
  Future<void> _writeLock = Future.value();
  List<int>? _lastCommand;
  bool _retryingControl = false;
  bool _paused = false;
  bool _wasPaused = false;
  bool _startedOnce = false;
  bool _recoveringStart = false;
  bool _stopping = false;
  bool _disposed = false;
  Timer? _stopRetryTimer;
  int _startSeq = 0;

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
          var parsed = parseTreadmillData(v);
          final spd = parsed.speedKmh;
          if (spd != null && spd >= 0.4 && !_paused && !_stopping) {
            _wasPaused = false;
            _recoveringStart = false;
            if (_merged.hardwarePaused == true || _merged.safetyStop == true) {
              parsed = parsed.copyWith(hardwarePaused: false, safetyStop: false);
            }
          } else if (_startedOnce && spd != null && spd < 0.2) {
            _wasPaused = true;
          }
          _merged = _merged.merge(parsed);
          _data.add(_merged);
        }),
      );
      await dataC.setNotifyValue(true);
    }

    final statusC = find(fitnessMachineStatusChar);
    if (statusC != null) {
      _subs.add(statusC.onValueReceived.listen(_onMachineStatus));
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
      _cpWithoutResponse =
          !_cp!.properties.write && _cp!.properties.writeWithoutResponse;
      _subs.add(_cp!.onValueReceived.listen(_onControlResponse));
      try {
        await _cp!.setNotifyValue(true);
      } catch (_) {}
      await _write([0x00]);
    }
  }

  void _onMachineStatus(List<int> v) {
    if (_disposed || v.isEmpty || _data.isClosed) return;
    final op = v[0];
    bool? hwPaused;
    bool? safety;
    if (op == 0x01 || op == 0x02) {
      _paused = true;
      _wasPaused = true;
      hwPaused = true;
      safety = false;
    } else if (op == 0x03) {
      _paused = true;
      _wasPaused = true;
      hwPaused = true;
      safety = true;
    } else if (op == 0x04) {
      _paused = false;
      _wasPaused = false;
      _recoveringStart = false;
      hwPaused = false;
      safety = false;
    }
    if (hwPaused != null) {
      _merged = _merged.merge(
        TreadmillData(hardwarePaused: hwPaused, safetyStop: safety),
      );
      _data.add(_merged);
    }
  }

  Future<void> _resetAndStart([int? expectedSeq]) async {
    if (_disposed || _recoveringStart || _paused || _stopping) return;
    final seq = expectedSeq ?? _startSeq;
    _recoveringStart = true;
    await _write([0x08, 0x01]);
    await Future.delayed(const Duration(milliseconds: 1100));
    if (_disposed || _paused || _stopping || seq != _startSeq) {
      _recoveringStart = false;
      return;
    }
    await _write([0x00]);
    await Future.delayed(const Duration(milliseconds: 150));
    if (_disposed || _paused || _stopping || seq != _startSeq) {
      _recoveringStart = false;
      return;
    }
    await _write([0x07]);
    _recoveringStart = false;
  }

  void _onControlResponse(List<int> v) {
    if (_disposed || v.length < 3 || v[0] != 0x80) return;
    final op = v[1];
    final res = v[2];
    if (res == 0x01) {
      _retryingControl = false;
      return;
    }
    debugPrint(
      'FTMS CP response op=0x${op.toRadixString(16)} res=0x${res.toRadixString(16)}',
    );
    if (op == 0x08 &&
        _paused &&
        _lastCommand?.length == 2 &&
        _lastCommand![1] == 0x02) {
      unawaited(_write([0x08, 0x01]));
      return;
    }
    if (op == 0x07 && !_paused && !_stopping && res != 0x05 && !_recoveringStart) {
      unawaited(_resetAndStart());
      return;
    }
    if (res == 0x05 && op != 0x00 && !_retryingControl) {
      _retryingControl = true;
      final retryCmd = _lastCommand;
      unawaited(
        _writeSequence([
          [0x00],
          ?retryCmd,
        ]).whenComplete(() => _retryingControl = false),
      );
    }
  }

  Future<void> _writeSequence(List<List<int>> commands) {
    final cp = _cp;
    if (cp == null || _disposed || commands.isEmpty) return Future.value();
    _writeLock = _writeLock.then((_) async {
      for (final bytes in commands) {
        if (_disposed) return;
        if (_stopping &&
            bytes.isNotEmpty &&
            (bytes[0] == 0x02 || bytes[0] == 0x03)) {
          continue;
        }
        try {
          await cp
              .write(bytes, withoutResponse: _cpWithoutResponse)
              .timeout(const Duration(seconds: 4));
        } catch (e) {
          debugPrint('FTMS write error: $e');
        }
      }
    });
    return _writeLock;
  }

  Future<void> _write(List<int> bytes) {
    final cp = _cp;
    if (cp == null || _disposed) return Future.value();
    if (bytes.isNotEmpty && bytes[0] != 0x00) {
      _lastCommand = bytes;
    }
    _writeLock = _writeLock.then((_) async {
      if (_disposed) return;
      // Override: podczas stopu pomijamy zaległe komendy zmiany prędkości/nachylenia
      if (_stopping &&
          bytes.isNotEmpty &&
          (bytes[0] == 0x02 || bytes[0] == 0x03)) {
        return;
      }
      try {
        await cp
            .write(bytes, withoutResponse: _cpWithoutResponse)
            .timeout(const Duration(seconds: 4));
      } catch (e) {
        debugPrint('FTMS write error: $e');
      }
    });
    return _writeLock;
  }

  @override
  Future<void> start() async {
    _stopRetryTimer?.cancel();
    _stopping = false;
    _paused = false;
    final seq = ++_startSeq;
    final needReset = _wasPaused;
    _wasPaused = false;
    _merged = _merged.merge(
      const TreadmillData(hardwarePaused: false, safetyStop: false),
    );
    if (needReset) {
      await _resetAndStart(seq);
      _startedOnce = true;
      return;
    }
    _startedOnce = true;
    await _write([0x00]);
    await Future.delayed(const Duration(milliseconds: 120));
    if (_disposed || _paused || _stopping || seq != _startSeq) return;
    await _write([0x07]);
  }

  @override
  Future<void> pause() {
    _stopRetryTimer?.cancel();
    _startSeq++;
    _stopping = false;
    _paused = true;
    _wasPaused = true;
    _recoveringStart = false;
    _merged = _merged.merge(const TreadmillData(hardwarePaused: true));
    return _write([0x08, 0x02]);
  }

  @override
  Future<void> stop() async {
    _startSeq++;
    _stopRetryTimer?.cancel();
    _stopping = true;
    _paused = false;
    _wasPaused = false;
    _startedOnce = false;
    _recoveringStart = false;
    _merged = _merged.merge(const TreadmillData(hardwarePaused: true));
    await _write([0x00]);
    await _write([0x08, 0x01]);
    _stopRetryTimer = Timer(const Duration(milliseconds: 500), () {
      if (!_disposed && _stopping && (_merged.speedKmh ?? 0) >= 0.3) {
        unawaited(_write([0x08, 0x01]));
      }
    });
  }

  @override
  Future<void> setSpeed(double kmh) {
    if (_stopping || _paused) return Future.value();
    final v = (kmh.clamp(minSpeed, maxSpeed) * 100).round();
    return _write([0x02, v & 0xFF, (v >> 8) & 0xFF]);
  }

  @override
  Future<void> setIncline(double pct) {
    if (!supportsIncline || _stopping || _paused) return Future.value();
    var v = (pct.clamp(minIncline, maxIncline) * 10).round();
    if (v < 0) v += 0x10000;
    return _write([0x03, v & 0xFF, (v >> 8) & 0xFF]);
  }

  @override
  Future<void> disconnect() async {
    if (_disposed) return;
    _disposed = true;
    _startSeq++;
    _stopRetryTimer?.cancel();
    _stopRetryTimer = null;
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
// Bieżnia Demo
// ---------------------------------------------------------------------------

class SimulatedTreadmill extends Treadmill {
  final _data = StreamController<TreadmillData>.broadcast();
  final _conn = StreamController<bool>.broadcast();
  final _rnd = Random();
  Timer? _timer;
  double _speed = 0, _target = 0, _incline = 0, _targetIncline = 0, _dist = 0;
  bool _running = false;
  bool _disposed = false;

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
    if (_disposed || _data.isClosed) return;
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
        hardwarePaused: !_running && _speed < 0.1,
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
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    if (!_conn.isClosed) {
      _conn.add(false);
      await _conn.close();
    }
    if (!_data.isClosed) await _data.close();
  }
}

// ---------------------------------------------------------------------------
// Czujnik tętna (Heart Rate Service 0x180D + Battery Service 0x180F)
// ---------------------------------------------------------------------------

class HeartRateMonitor {
  final BluetoothDevice device;
  final _hr = StreamController<int>.broadcast();
  final _samples = StreamController<HeartRateSample>.broadcast();
  final _battery = StreamController<int?>.broadcast();
  final _conn = StreamController<bool>.broadcast();
  final List<StreamSubscription> _subs = [];
  int? batteryPct;

  HeartRateMonitor._(this.device);

  String get name => device.platformName.isNotEmpty
      ? device.platformName
      : tx('Czujnik tętna', 'Heart-rate strap');
  Stream<int> get heartRate => _hr.stream;
  Stream<HeartRateSample> get samples => _samples.stream;
  Stream<int?> get battery => _battery.stream;
  Stream<bool> get connection => _conn.stream;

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
      m._subs.add(
        device.connectionState.listen((s) {
          if (!m._conn.isClosed) {
            m._conn.add(s == BluetoothConnectionState.connected);
          }
        }),
      );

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
          final sample = parseHeartRateSample(v);
          if (!m._samples.isClosed) m._samples.add(sample);
          if (!m._hr.isClosed) m._hr.add(sample.bpm);
        }),
      );
      await c.setNotifyValue(true);

      final batSvc = services.where((s) => s.uuid == batteryService).firstOrNull;
      final batChar = batSvc?.characteristics
          .where((c) => c.uuid == batteryLevelChar)
          .firstOrNull;
      if (batChar != null) {
        try {
          final val = await batChar.read();
          if (val.isNotEmpty) {
            m.batteryPct = val.first.clamp(0, 100);
            if (!m._battery.isClosed) m._battery.add(m.batteryPct);
          }
          if (batChar.properties.notify) {
            m._subs.add(
              batChar.onValueReceived.listen((val) {
                if (val.isNotEmpty && !m._battery.isClosed) {
                  m.batteryPct = val.first.clamp(0, 100);
                  m._battery.add(m.batteryPct);
                }
              }),
            );
            await batChar.setNotifyValue(true);
          }
        } catch (_) {}
      }
      return m;
    } catch (e) {
      await m.disconnect();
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
    if (!_conn.isClosed) {
      _conn.add(false);
      await _conn.close();
    }
    if (!_hr.isClosed) await _hr.close();
    if (!_samples.isClosed) await _samples.close();
    if (!_battery.isClosed) await _battery.close();
  }
}