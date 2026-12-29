// Warstwa urządzeń Bluetooth: bieżnia FTMS (priorytetowy Stop, czysty restart z PAU), czujnik tętna oraz demo.
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'app_logger.dart';
import 'fitshow.dart';
import 'ftms_translator.dart';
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

BluetoothService? _findService(List<BluetoothService> services, Guid uuid) {
  final len = services.length;
  for (int i = 0; i < len; ++i) {
    final service = services[i];
    if (service.uuid == uuid) return service;
  }
  return null;
}

BluetoothCharacteristic? _findCharacteristic(
  List<BluetoothCharacteristic> characteristics,
  Guid uuid,
) {
  final len = characteristics.length;
  for (int i = 0; i < len; ++i) {
    final characteristic = characteristics[i];
    if (characteristic.uuid == uuid) return characteristic;
  }
  return null;
}

String _hexBytes(List<int> bytes) {
  final len = bytes.length;
  if (len == 0) return '';
  final out = StringBuffer();
  for (int i = 0; i < len; ++i) {
    if (i > 0) out.write(' ');
    final hex = bytes[i].toRadixString(16).padLeft(2, '0');
    out.write(hex);
  }
  return out.toString();
}

/// Tłumaczy ramki 2ACD / 2ADA na pewne wznowienie z bieżni.
///
/// Logi HS-950WP pokazują dwa zdradliwe wzorce:
///  * po pauzie z panelu taśma hamuje ~1 km/h/s przez ~5 s, zanim przyjdzie
///    0x02 0x02 — ten spadek nie może zostać uznany za wznowienie;
///  * 0x04 bywa wysyłane z prędkością 0.0 km/h (również podczas stopu z apki).
class HardwareResumeDetector {
  double? _previousSpeedKmh;
  int _risingSamples = 0;
  bool _decelerating = false;

  void reset({double? baselineSpeedKmh}) {
    _previousSpeedKmh = baselineSpeedKmh;
    _risingSamples = 0;
    _decelerating = false;
  }

  bool add(TreadmillData data) {
    if (data.safetyStop == true) {
      reset(baselineSpeedKmh: data.speedKmh);
      return false;
    }

    final currentSpeed = data.speedKmh;
    if (data.hardwarePaused == false && currentSpeed == null) {
      reset();
      return true;
    }
    if (currentSpeed == null) return false;

    final previousSpeed = _previousSpeedKmh;
    if (currentSpeed < 0.3) {
      _risingSamples = 0;
      _decelerating = false;
    } else if (previousSpeed == null || currentSpeed < previousSpeed - 0.05) {
      // Hamowanie po pauzie / wyjęciu klucza — nigdy wznowienie.
      _risingSamples = 0;
      _decelerating = true;
    } else if (currentSpeed > previousSpeed + 0.05) {
      _risingSamples++;
      if (previousSpeed < 0.8) _decelerating = false;
    }
    _previousSpeedKmh = currentSpeed;

    if (data.hardwarePaused == false &&
        currentSpeed >= 0.8 &&
        !_decelerating) {
      return true;
    }
    return !_decelerating && currentSpeed >= 0.8 && _risingSamples >= 2;
  }
}

class TreadmillAppStatusEchoGuard {
  final Map<int, DateTime> _expected = {};

  void expect(
    Iterable<int> statusOpcodes, {
    Duration lifetime = const Duration(seconds: 3),
  }) {
    _expected.clear();
    final expiresAt = DateTime.now().add(lifetime);
    for (final opcode in statusOpcodes) {
      _expected[opcode] = expiresAt;
    }
  }

  void clear() => _expected.clear();

  bool consume(int opcode) {
    final expiresAt = _expected.remove(opcode);
    return expiresAt != null && DateTime.now().isBefore(expiresAt);
  }
}

@visibleForTesting
TreadmillData? parseFtmsMachineStatus(int opcode) => switch (opcode) {
  0x01 || 0x02 => const TreadmillData(hardwarePaused: true, safetyStop: false),
  0x03 => const TreadmillData(hardwarePaused: true, safetyStop: true),
  0x04 => const TreadmillData(hardwarePaused: false, safetyStop: false),
  _ => null,
};

const double defaultTreadmillSpeedCorrectionFactor = 1.06;
const double defaultTreadmillSpeedCalibration =
    1 / defaultTreadmillSpeedCorrectionFactor;

double calibratedTreadmillCommandSpeed(
  double targetSpeedKmh, {
  required double speedCalibration,
  required double minSpeed,
  required double maxSpeed,
}) {
  final commandSpeed = targetSpeedKmh / speedCalibration;
  return double.parse(
    commandSpeed.clamp(minSpeed, maxSpeed).toStringAsFixed(1),
  );
}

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
  Future<void> startFromApp() => start();
  Future<void> pauseFromApp() => stop();
  Future<void> stopFromApp() => stop();
  Future<void> resumeFromApp() => start();
  Future<void> setSpeed(double kmh);
  Future<void> setIncline(double pct);
  Future<void> disconnect();

  /// Releases stream/controller resources. Called by [disconnect] implementations.
  Future<void> disposeResources() async {}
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

  return HeartRateSample(bpm: bpm, contactDetected: contactDetected, rrMs: rr);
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
    final ftms = _findService(services, ftmsService);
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
  final Map<int, Completer<int>> _controlResponseWaiters = {};
  final TreadmillAppStatusEchoGuard _appStatusEchoGuard =
      TreadmillAppStatusEchoGuard();
  final FtmsStateInterpreter _stateInterpreter = FtmsStateInterpreter();
  final FtmsHeartbeatGate _heartbeatGate = FtmsHeartbeatGate();
  final FtmsCommandDeduplicator _speedDeduplicator = FtmsCommandDeduplicator();
  final FtmsStartSupervisor _startSupervisor = FtmsStartSupervisor();
  TreadmillData _merged = const TreadmillData();
  Future<void> _writeLock = Future.value();
  bool _paused = false;
  bool _wasPaused = false;
  bool _startedOnce = false;
  bool _recoveringStart = false;
  bool _startCommandSent = false;
  bool _waitingForHardwareStart = false;
  bool _stopping = false;
  bool _disposed = false;
  final HardwareResumeDetector _resumeDetector = HardwareResumeDetector();
  double? _lastAwaitingHardwareSpeed;
  Timer? _stopRetryTimer;
  Timer? _startGuardTimer;
  Timer? _startRecoveryTimer;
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

    BluetoothCharacteristic? find(Guid uuid) =>
        _findCharacteristic(ftms.characteristics, uuid);

    final dataC = find(treadmillDataChar);
    if (dataC != null) {
      _subs.add(
        dataC.onValueReceived.listen((v) {
          if (_data.isClosed || _disposed) return;
          // Pakiet pomocniczy producenta (01 20 00 00 00, bit 13 flag) nie
          // jest ramką FTMS Treadmill Data i nie powinien generować zdarzeń.
          if (!FtmsProtocolTranslator.isTreadmillDataPacket(v)) return;
          var parsed = parseTreadmillData(v);
          final spd = parsed.speedKmh;

          if (_stopping && spd != null && spd >= 0.8) {
            // Taśma została uruchomiona ponownie z panelu po stopie z apki.
            _stopping = false;
            _paused = false;
            _waitingForHardwareStart = false;
            _lastAwaitingHardwareSpeed = null;
            _stopRetryTimer?.cancel();
            _stopRetryTimer = null;
            _startSupervisor.cancel();
            _markStarted();
          }

          if (_waitingForHardwareStart) {
            if (!_recoveringStart &&
                !_startCommandSent &&
                spd != null &&
                _lastAwaitingHardwareSpeed != null &&
                spd > _lastAwaitingHardwareSpeed! + 0.05) {
              _stopRetryTimer?.cancel();
              _stopRetryTimer = null;
            }
            if (!_recoveringStart &&
                !_startCommandSent &&
                _resumeDetector.add(
                  TreadmillData(speedKmh: spd, safetyStop: _merged.safetyStop),
                )) {
              _paused = false;
              _wasPaused = false;
              _stopping = false;
              _waitingForHardwareStart = false;
              _lastAwaitingHardwareSpeed = null;
              _stopRetryTimer?.cancel();
              _stopRetryTimer = null;
              _startSupervisor.confirmRunning();
              _markStarted();
            }
            if (spd != null) _lastAwaitingHardwareSpeed = spd;
          }

          if (spd != null && spd >= 0.4 && !_paused && !_stopping) {
            _wasPaused = false;
            if (_startCommandSent) _markStarted();
            if (_merged.hardwarePaused == true || _merged.safetyStop == true) {
              parsed = parsed.copyWith(
                hardwarePaused: false,
                safetyStop: false,
              );
            }
          } else if (_startedOnce &&
              !_recoveringStart &&
              !_stopping &&
              spd != null &&
              spd < 0.2) {
            _wasPaused = true;
          }

          // Nawet przy identycznych wartościach ramka 2ACD potwierdza, że
          // połączenie BLE żyje. Bez tego „oddechu” aplikacja po 4 s
          // zgłaszała fałszywy hardware_pause_detected w trakcie biegu.
          final hasNewValues = !parsed.isSubsetOf(_merged);
          if (!_heartbeatGate.shouldEmit(
            hasNewValues: hasNewValues,
            nowMs: DateTime.now().millisecondsSinceEpoch,
          )) {
            return;
          }
          final next = _merged.merge(parsed);
          _merged = next;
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
    }
  }

  void _onMachineStatus(List<int> v) {
    if (_disposed || v.isEmpty || _data.isClosed) return;
    final event = FtmsProtocolTranslator.translateStatus(v);
    final isAppEcho = _appStatusEchoGuard.consume(event.opcode);
    AppLogger.log(
      'FTMS_STATUS',
      'rx ${_hexBytes(v)} (echo=$isAppEcho stopping=$_stopping '
          'recovering=$_recoveringStart started=$_startedOnce state=${event.state})',
    );
    final statusData = event.data;
    if (statusData == const TreadmillData()) return;

    final appEvent = _stateInterpreter.translate(
      event,
      appEcho: isAppEcho,
      appStopInFlight: _stopping,
      appStartInFlight: _recoveringStart,
      startedOnce: _startedOnce,
      reportedSpeedKmh: _merged.speedKmh,
    );
    if (appEvent == FtmsAppEvent.none &&
        event.state == FtmsMachineState.running &&
        _stopping) {
      // 0x04 podczas stopu z apki nie może anulować zatrzymania ani
      // oznaczać wznowienia (w logach pojawiało się przy 0.0 km/h).
      return;
    }
    if (appEvent == FtmsAppEvent.appEcho) {
      _merged = _merged.merge(statusData);
      return;
    }

    switch (appEvent) {
      case FtmsAppEvent.hardwarePaused:
        _paused = true;
        _wasPaused = true;
        _startSupervisor.cancel();
        _awaitHardwareStart(_merged.speedKmh);
      case FtmsAppEvent.hardwareResumed:
        _paused = false;
        _wasPaused = false;
        _stopping = false;
        _waitingForHardwareStart = false;
        _lastAwaitingHardwareSpeed = null;
        _stopRetryTimer?.cancel();
        _stopRetryTimer = null;
        _startSupervisor.confirmRunning();
        _markStarted();
        _resumeDetector.reset();
      case FtmsAppEvent.safetyStop:
        _startGuardTimer?.cancel();
        _startGuardTimer = null;
        _startCommandSent = false;
        _recoveringStart = false;
        _startSupervisor.cancel();
        _paused = true;
        _wasPaused = true;
        _awaitHardwareStart(_merged.speedKmh);
      case FtmsAppEvent.none || FtmsAppEvent.appEcho:
        break;
    }
    _merged = _merged.merge(statusData);
    _data.add(_merged);
  }

  void _awaitHardwareStart(double? baselineSpeedKmh) {
    _waitingForHardwareStart = true;
    _lastAwaitingHardwareSpeed = baselineSpeedKmh;
    _resumeDetector.reset(baselineSpeedKmh: baselineSpeedKmh);
  }

  Future<void> _startSequence(int seq, {required bool resetFirst}) async {
    if (_disposed || _recoveringStart || _paused || _stopping) return;
    _recoveringStart = true;
    _startCommandSent = false;
    _speedDeduplicator.reset();
    _startSupervisor.start(seq);
    _startGuardTimer?.cancel();
    _startRecoveryTimer?.cancel();
    _startRecoveryTimer = Timer(const Duration(milliseconds: 2500), () {
      if (!_disposed && seq == _startSeq) {
        unawaited(_recoverStartIfNeeded(seq));
      }
    });
    if (_cancelStartIfInvalid(seq)) return;
    final controlResult = await _writeAndWaitForResponse([
      0x00,
    ], timeout: const Duration(milliseconds: 800));
    if (_cancelStartIfInvalid(seq)) return;
    if (controlResult != null && controlResult != 0x01) {
      debugPrint(
        'FTMS request control rejected: 0x${controlResult.toRadixString(16)}',
      );
      _recoveringStart = false;
      _wasPaused = resetFirst;
      throw StateError(
        'FTMS request control rejected: 0x${controlResult.toRadixString(16)}',
      );
    }
    if (controlResult == null) {
      await Future.delayed(const Duration(milliseconds: 150));
    }
    if (_cancelStartIfInvalid(seq)) return;
    await _write([0x07]);
    if (_cancelStartIfInvalid(seq)) return;
    _startedOnce = true;
    _startCommandSent = true;
    _startGuardTimer = Timer(const Duration(seconds: 8), () {
      if (!_disposed && seq == _startSeq) {
        _recoveringStart = false;
        _startGuardTimer = null;
      }
    });
  }

  bool _cancelStartIfInvalid(int seq) {
    if (_disposed || _stopping || seq != _startSeq) {
      _recoveringStart = false;
      _startSupervisor.cancel();
      _startRecoveryTimer?.cancel();
      _startRecoveryTimer = null;
      return true;
    }
    if (_paused) {
      _recoveringStart = false;
      _startSupervisor.cancel();
      _startRecoveryTimer?.cancel();
      _startRecoveryTimer = null;
      _wasPaused = true;
      throw StateError('FTMS treadmill paused during app start');
    }
    return false;
  }

  void _markStarted() {
    _recoveringStart = false;
    _startCommandSent = false;
    _startGuardTimer?.cancel();
    _startGuardTimer = null;
    _startRecoveryTimer?.cancel();
    _startRecoveryTimer = null;
    _startSupervisor.confirmRunning();
  }

  /// Jednorazowa, nieblokująca korekta, gdy 0x07 zostało przyjęte (80 07 01),
  /// ale taśma nie ruszyła po pauzie z panelu. Nie zmienia stanu aplikacji.
  Future<void> _recoverStartIfNeeded(int seq) async {
    if (!_startSupervisor.shouldRecoverStart(seq)) return;
    if (_disposed || seq != _startSeq || _stopping || _paused) return;
    if (!_startCommandSent || (_merged.speedKmh ?? 0) >= 0.3) return;
    final v = (minSpeed.clamp(1.0, maxSpeed) * 100).round();
    await _write([0x02, v & 0xFF, (v >> 8) & 0xFF]);
    if (_disposed || seq != _startSeq || _stopping || _paused) return;
    await _write([0x07]);
  }

  void _onControlResponse(List<int> v) {
    if (_disposed || v.length < 3 || v[0] != 0x80) return;
    final op = v[1];
    final res = v[2];
    AppLogger.log(
      'FTMS_CP_RX',
      'op=0x${op.toRadixString(16)} res=0x${res.toRadixString(16)}',
    );
    final waiter = _controlResponseWaiters.remove(op);
    if (waiter != null && !waiter.isCompleted) waiter.complete(res);
    if (res == 0x01) return;
    debugPrint(
      'FTMS CP response op=0x${op.toRadixString(16)} res=0x${res.toRadixString(16)}',
    );
  }

  Future<int?> _writeAndWaitForResponse(
    List<int> command, {
    required Duration timeout,
  }) async {
    final op = command.first;
    final waiter = Completer<int>();
    _controlResponseWaiters[op] = waiter;
    try {
      await _write(command);
      return await waiter.future.timeout(timeout);
    } on TimeoutException {
      return null;
    } finally {
      if (identical(_controlResponseWaiters[op], waiter)) {
        _controlResponseWaiters.remove(op);
      }
    }
  }

  Future<void> _write(List<int> bytes) {
    final cp = _cp;
    if (cp == null || _disposed) return Future.value();
    _writeLock = _writeLock.then((_) async {
      if (_disposed) return;
      // Override: podczas stopu pomijamy zaległe komendy zmiany prędkości/nachylenia
      if (_stopping &&
          bytes.isNotEmpty &&
          (bytes[0] == 0x02 || bytes[0] == 0x03)) {
        return;
      }
      try {
        AppLogger.log(
          'FTMS_TX',
          'write ${_hexBytes(bytes)} (withoutResp=$_cpWithoutResponse)',
        );
        await cp
            .write(bytes, withoutResponse: _cpWithoutResponse)
            .timeout(const Duration(seconds: 4));
      } catch (e) {
        AppLogger.log('FTMS_ERR', 'FTMS write error: $e');
      }
    });
    return _writeLock;
  }

  @override
  Future<void> start() async {
    AppLogger.log('FTMS', 'start() called (wasPaused=$_wasPaused)');
    _stopRetryTimer?.cancel();
    _startRecoveryTimer?.cancel();
    _startRecoveryTimer = null;
    _stopping = false;
    _paused = false;
    _waitingForHardwareStart = false;
    _lastAwaitingHardwareSpeed = null;
    _speedDeduplicator.reset();
    _resumeDetector.reset();
    final seq = ++_startSeq;
    final needReset = _wasPaused;
    _wasPaused = false;
    _merged = _merged.merge(
      const TreadmillData(hardwarePaused: false, safetyStop: false),
    );
    await _startSequence(seq, resetFirst: needReset);
  }

  @override
  Future<void> startFromApp() async {
    _appStatusEchoGuard.expect(_wasPaused ? [0x01, 0x02, 0x04] : [0x04]);
    try {
      await start();
    } catch (_) {
      _appStatusEchoGuard.clear();
      rethrow;
    }
  }

  @override
  Future<void> pauseFromApp() async {
    await stopFromApp();
  }

  @override
  Future<void> stopFromApp() async {
    _appStatusEchoGuard.expect([0x01, 0x02]);
    await stop();
  }

  @override
  Future<void> resumeFromApp() async {
    _appStatusEchoGuard.expect([0x01, 0x02, 0x04]);
    try {
      await start();
    } catch (_) {
      _appStatusEchoGuard.clear();
      rethrow;
    }
  }

  @override
  Future<void> pause() {
    AppLogger.log('FTMS', 'pause() called');
    _stopRetryTimer?.cancel();
    _startRecoveryTimer?.cancel();
    _startRecoveryTimer = null;
    _startSupervisor.cancel();
    _startSeq++;
    _stopping = false;
    _paused = true;
    _wasPaused = true;
    _speedDeduplicator.reset();
    _awaitHardwareStart(_merged.speedKmh);
    _startGuardTimer?.cancel();
    _startGuardTimer = null;
    _startCommandSent = false;
    _recoveringStart = false;
    _resumeDetector.reset(baselineSpeedKmh: _merged.speedKmh);
    _merged = _merged.merge(const TreadmillData(hardwarePaused: true));
    return _write([0x08, 0x02]);
  }

  @override
  Future<void> stop() async {
    _startSeq++;
    _stopRetryTimer?.cancel();
    _startRecoveryTimer?.cancel();
    _startRecoveryTimer = null;
    _startSupervisor.cancel();
    _speedDeduplicator.reset();
    _stopping = true;
    _paused = false;
    _wasPaused = true;
    _startedOnce = false;
    _awaitHardwareStart(_merged.speedKmh);
    _startGuardTimer?.cancel();
    _startGuardTimer = null;
    _startCommandSent = false;
    _recoveringStart = false;
    _resumeDetector.reset();
    _merged = _merged.merge(const TreadmillData(hardwarePaused: true));
    await _write([0x00]);
    final stopRes = await _writeAndWaitForResponse([
      0x08,
      0x01,
    ], timeout: const Duration(milliseconds: 800));
    if (stopRes != 0x01) {
      _stopRetryTimer = Timer(const Duration(milliseconds: 500), () {
        if (!_disposed && _stopping && (_merged.speedKmh ?? 0) >= 0.3) {
          unawaited(_write([0x08, 0x01]));
        }
      });
    }
  }

  @override
  Future<void> setSpeed(double kmh) {
    if (_stopping || _paused || (_recoveringStart && !_startCommandSent)) {
      return Future.value();
    }
    final v = (kmh.clamp(minSpeed, maxSpeed) * 100).round();
    if (!_speedDeduplicator.shouldWriteSpeed(v)) return Future.value();
    return _write([0x02, v & 0xFF, (v >> 8) & 0xFF]);
  }

  @override
  Future<void> setIncline(double pct) {
    if (!supportsIncline || _stopping || _paused || _recoveringStart) {
      return Future.value();
    }
    var v = (pct.clamp(minIncline, maxIncline) * 10).round();
    if (v < 0) v += 0x10000;
    return _write([0x03, v & 0xFF, (v >> 8) & 0xFF]);
  }

  @override
  Future<void> disconnect() async {
    if (_disposed) return;
    _disposed = true;
    _startSeq++;
    _startSupervisor.cancel();
    _stopRetryTimer?.cancel();
    _stopRetryTimer = null;
    _startGuardTimer?.cancel();
    _startGuardTimer = null;
    _startRecoveryTimer?.cancel();
    _startRecoveryTimer = null;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    for (final waiter in _controlResponseWaiters.values) {
      if (!waiter.isCompleted) {
        waiter.complete(0xFF);
      }
    }
    _controlResponseWaiters.clear();
    try {
      await device.disconnect();
    } catch (_) {}
    await disposeResources();
  }

  @override
  Future<void> disposeResources() async {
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
        speedKmh: (_speed * 10).round() / 10,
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
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    await disposeResources();
  }

  @override
  Future<void> disposeResources() async {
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
      final svc = _findService(services, hrService);
      final c = svc == null
          ? null
          : _findCharacteristic(svc.characteristics, hrMeasurementChar);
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

      final batSvc = _findService(services, batteryService);
      final batChar = batSvc == null
          ? null
          : _findCharacteristic(batSvc.characteristics, batteryLevelChar);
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
