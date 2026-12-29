import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'ble_trace.dart';
import 'devices.dart';
import 'l10n.dart';
import 'hr_processor.dart';
import 'models.dart';
import 'state.dart';

String _formatBleErr(Object e) {
  if (e is TimeoutException) {
    return tx(
      'Przekroczono czas połączenia z urządzeniem.',
      'Device connection timed out.',
    );
  }
  final raw = switch (e) {
    PlatformException(:final message, :final code) =>
      (message != null && message.isNotEmpty) ? message : code,
    _ => e.toString().replaceFirst(RegExp(r'^Exception:\s*'), ''),
  };
  final lower = raw.toLowerCase();
  if (lower.contains('turned off') || lower.contains('adapter is off')) {
    return tx('Bluetooth jest wyłączony.', 'Bluetooth is turned off.');
  }
  if (lower.contains('permission')) {
    return tx(
      'Brak uprawnień Bluetooth lub lokalizacji.',
      'Missing Bluetooth or location permissions.',
    );
  }
  if (lower.contains('timeout') || lower.contains('timed out')) {
    return tx(
      'Przekroczono czas połączenia z urządzeniem.',
      'Device connection timed out.',
    );
  }
  return tx(
    'Błąd połączenia Bluetooth: $raw',
    'Bluetooth connection error: $raw',
  );
}

class BleDeviceManager extends ChangeNotifier {
  Treadmill? treadmill;
  HeartRateMonitor? hrm;
  TreadmillData last = const TreadmillData();
  int? strapHr;
  int? hrmBattery;
  String? error;
  bool busy = false;
  bool keepAlive = false;
  bool reconnecting = false;

  final _dataCtrl = StreamController<TreadmillData>.broadcast();
  final _connCtrl = StreamController<bool>.broadcast();

  StreamSubscription<TreadmillData>? _dataSub;
  StreamSubscription<bool>? _connSub;
  StreamSubscription<HeartRateSample>? _hrSampleSub;
  StreamSubscription<int?>? _hrBatterySub;
  StreamSubscription<bool>? _hrConnSub;

  // Batching pakietów BLE: najświeższa próbka w oknie 100 ms, natychmiastowy
  // flush dla zmian stanu sprzętowego (safetyStop / hardwarePaused).
  // Identyczne pakiety cooperują jako „oddech” linku co 2 s, żeby licznik
  // braku danych w treningu nie zgłaszał fałszywej pauzy sprzętowej.
  TreadmillData? _pendingData;
  Timer? _dataBatchTimer;
  static final Stopwatch _clock = Stopwatch()..start();
  int _lastHrNotifyMs = -1000000;
  int _lastDataForwardMs = -1000000;
  static const Duration _dataBatchWindow = Duration(milliseconds: 100);
  static const int _dataHeartbeatMs = 1500;

  bool _disposed = false;
  bool _training = false;
  bool _reconnectInFlight = false;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  static const int _maxReconnectAttempts = 10;
  static const Duration _reconnectDelay = Duration(seconds: 3);

  BluetoothDevice? _reconnectDevice;
  int _age = 30;
  double _weightKg = 75;
  bool _fitshowMiles = false;
  bool _preferFitShow = false;

  final _hrProcessor = HrProcessor();

  bool get connected => treadmill != null && !reconnecting;
  int? get heartRate => strapHr ?? last.heartRate;
  Stream<TreadmillData> get data => _dataCtrl.stream;
  Stream<bool> get connection => _connCtrl.stream;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _flushData() {
    _dataBatchTimer = null;
    final d = _pendingData;
    _pendingData = null;
    if (d == null || _disposed) return;
    _lastDataForwardMs = _clock.elapsedMilliseconds;
    // Rutynowa telemetria idzie wyłącznie streamem do WorkoutController;
    // Provider notify tutaj przebudowywał selektory UI bez potrzeby.
    if (!_dataCtrl.isClosed) _dataCtrl.add(d);
  }

  void configure({
    required int age,
    required double weightKg,
    required bool fitshowMiles,
    required bool preferFitShow,
  }) {
    _age = age;
    _weightKg = weightKg;
    _fitshowMiles = fitshowMiles;
    _preferFitShow = preferFitShow;
  }

  Future<void> connectDemo() {
    BleTrace.marker('connect_demo_requested');
    return _attach(() async => SimulatedTreadmill());
  }

  Future<void> connectTreadmill(
    BluetoothDevice device, [
    SettingsStore? settings,
  ]) async {
    if (settings != null) {
      configure(
        age: settings.age,
        weightKg: settings.weightKg,
        fitshowMiles: settings.fitshowMiles,
        preferFitShow: settings.preferFitShow,
      );
    }
    await _attach(
      () => connectAnyTreadmill(
        device,
        age: _age,
        weightKg: _weightKg,
        fitshowMiles: _fitshowMiles,
        preferFitShow: _preferFitShow,
      ),
      device: device,
    );
  }

  Future<bool> _attach(
    Future<Treadmill> Function() make, {
    BluetoothDevice? device,
    bool silent = false,
  }) async {
    BleTrace.event(
      'BLE',
      'attach_treadmill_start',
      detail:
          'device=${device?.remoteId.str} silent=$silent disposed=$_disposed',
    );
    if (_disposed) return false;
    _stopReconnect();
    if (!silent) {
      busy = true;
      error = null;
      _notify();
    }
    var ok = false;
    try {
      await _clearTreadmill(disconnectDevice: true);
      if (_disposed) return false;
      final t = await make();
      if (_disposed) {
        await t.disconnect();
        return false;
      }
      treadmill = t;
      BleTrace.event(
        'BLE',
        'attach_treadmill_success',
        detail:
            'name=${t.name} demo=${t.isDemo} device=${device?.remoteId.str}',
      );
      _reconnectDevice = t.isDemo ? null : device;
      _reconnectAttempts = 0;
      last = const TreadmillData();

      _dataSub = t.data.listen((d) {
        BleTrace.event('APP', 'treadmill_data_to_manager', detail: '$d');
        if (_disposed) return;
        final statusChanged =
            d.safetyStop != last.safetyStop ||
            d.hardwarePaused != last.hardwarePaused;
        final heartbeatDue =
            _clock.elapsedMilliseconds - _lastDataForwardMs >= _dataHeartbeatMs;
        if (d.sameValuesAs(last) && !heartbeatDue) return;
        last = d;
        _pendingData = d;
        if (statusChanged) {
          _dataBatchTimer?.cancel();
          _dataBatchTimer = null;
          _flushData();
        } else {
          _dataBatchTimer ??= Timer(_dataBatchWindow, _flushData);
        }
      });

      _connSub = t.connection.listen((isConnected) {
        BleTrace.event(
          'BLE',
          'treadmill_connection_stream',
          detail:
              'connected=$isConnected name=${t.name} training=$_training keepAlive=$keepAlive',
        );
        if (_disposed) return;
        if (!_connCtrl.isClosed) _connCtrl.add(isConnected);
        if (!isConnected && treadmill == t) {
          final shouldReconnect =
              keepAlive && _training && _reconnectDevice != null;
          unawaited(
            _handleTreadmillDisconnected(t, shouldReconnect: shouldReconnect),
          );
        }
      });

      if (!_connCtrl.isClosed) _connCtrl.add(true);
      ok = true;
    } catch (e, st) {
      BleTrace.event(
        'BLE',
        'attach_treadmill_error',
        detail:
            'device=${device?.remoteId.str} silent=$silent error=$e stack=$st',
      );
      if (!silent) error = _formatBleErr(e);
      if (!_connCtrl.isClosed) _connCtrl.add(false);
    } finally {
      if (!silent) busy = false;
      _notify();
    }
    return ok;
  }

  Future<void> _handleTreadmillDisconnected(
    Treadmill t, {
    required bool shouldReconnect,
  }) async {
    if (_disposed || treadmill != t) return;
    BleTrace.event(
      'BLE',
      'treadmill_disconnected_handling',
      detail:
          'name=${t.name} shouldReconnect=$shouldReconnect training=$_training keepAlive=$keepAlive',
    );
    await _clearTreadmill(disconnectDevice: false);
    if (shouldReconnect) {
      _scheduleReconnect();
    } else {
      error ??= tx(
        'Utracono połączenie z bieżnią.',
        'Treadmill connection lost.',
      );
      _notify();
    }
  }

  void _scheduleReconnect() {
    if (_disposed ||
        reconnecting ||
        !keepAlive ||
        !_training ||
        _reconnectDevice == null) {
      return;
    }
    reconnecting = true;
    BleTrace.event(
      'BLE',
      'reconnect_scheduled',
      detail:
          'device=${_reconnectDevice?.remoteId.str} delaySec=3 maxAttempts=$_maxReconnectAttempts',
    );
    error = tx(
      'Połączenie zerwane, ponowne łączenie…',
      'Connection lost, reconnecting…',
    );
    _reconnectAttempts = 0;
    _notify();

    _reconnectTimer?.cancel();
    _reconnectTimer = Timer.periodic(_reconnectDelay, (_) async {
      if (_disposed || !reconnecting || !keepAlive || !_training) {
        _stopReconnect();
        return;
      }
      if (_reconnectAttempts >= _maxReconnectAttempts) {
        _stopReconnect();
        error = tx(
          'Nie udało się ponownie połączyć z bieżnią.',
          'Could not reconnect to the treadmill.',
        );
        _notify();
        return;
      }
      if (_reconnectInFlight) return;
      final device = _reconnectDevice;
      if (device == null) {
        _stopReconnect();
        return;
      }
      _reconnectInFlight = true;
      _reconnectAttempts++;
      BleTrace.event(
        'BLE',
        'reconnect_attempt',
        detail: 'attempt=$_reconnectAttempts device=${device.remoteId.str}',
      );
      try {
        final ok = await _attach(
          () => connectAnyTreadmill(
            device,
            age: _age,
            weightKg: _weightKg,
            fitshowMiles: _fitshowMiles,
            preferFitShow: _preferFitShow,
          ),
          device: device,
          silent: true,
        );
        if (ok && !_disposed) {
          _stopReconnect();
          error = null;
          _notify();
        }
      } finally {
        _reconnectInFlight = false;
      }
    });
  }

  void _stopReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectInFlight = false;
    if (reconnecting) {
      reconnecting = false;
    }
  }

  Future<void> _clearTreadmill({required bool disconnectDevice}) async {
    _dataBatchTimer?.cancel();
    _dataBatchTimer = null;
    _pendingData = null;
    await _dataSub?.cancel();
    await _connSub?.cancel();
    _dataSub = null;
    _connSub = null;
    final t = treadmill;
    treadmill = null;
    last = const TreadmillData();
    if (disconnectDevice && t != null) {
      await t.disconnect();
    }
  }

  Future<void> disconnectTreadmill() async {
    BleTrace.marker(
      'disconnect_treadmill_requested',
      detail: 'name=${treadmill?.name}',
    );
    _stopReconnect();
    keepAlive = false;
    _training = false;
    _reconnectDevice = null;
    await _clearTreadmill(disconnectDevice: true);
    if (!_connCtrl.isClosed) _connCtrl.add(false);
    _notify();
  }

  void setTrainingState(bool running) {
    BleTrace.marker('training_state_changed', detail: 'running=$running');
    _training = running;
    if (!running) {
      _stopReconnect();
    }
  }

  Future<void> connectHrm(BluetoothDevice d) async {
    BleTrace.marker(
      'connect_hrm_requested',
      detail: 'device=${d.remoteId.str}',
    );
    if (_disposed) return;
    busy = true;
    error = null;
    _notify();
    try {
      await disconnectHrm();
      if (_disposed) return;
      _hrProcessor.reset();
      final m = await HeartRateMonitor.connect(d);
      if (_disposed) {
        await m.disconnect();
        return;
      }
      hrm = m;
      hrmBattery = m.batteryPct;
      _hrSampleSub = m.samples.listen((sample) {
        if (_disposed) return;
        final next = _hrProcessor.process(sample);
        if (next != strapHr) {
          strapHr = next;
          // Wartość aktualna od razu dla ticka; rebuild UI max 1 Hz.
          final now = _clock.elapsedMilliseconds;
          if (now - _lastHrNotifyMs >= 1000) {
            _lastHrNotifyMs = now;
            _notify();
          }
        }
      });
      _hrBatterySub = m.battery.listen((b) {
        if (_disposed) return;
        if (b != hrmBattery) {
          hrmBattery = b;
          _notify();
        }
      });
      _hrConnSub = m.connection.listen((isConnected) {
        if (_disposed) return;
        if (!isConnected && hrm == m) {
          unawaited(disconnectHrm());
        }
      });
    } catch (e, st) {
      BleTrace.event(
        'HR',
        'manager_connect_error',
        detail: 'error=$e stack=$st',
      );
      error = _formatBleErr(e);
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<void> disconnectHrm() async {
    BleTrace.marker('disconnect_hrm_requested', detail: 'name=${hrm?.name}');
    final m = hrm;
    hrm = null;
    strapHr = null;
    hrmBattery = null;
    await _hrSampleSub?.cancel();
    await _hrBatterySub?.cancel();
    await _hrConnSub?.cancel();
    _hrSampleSub = null;
    _hrBatterySub = null;
    _hrConnSub = null;
    _hrProcessor.reset();
    await m?.disconnect();
    _notify();
  }

  Future<void> disconnect() async {
    await disconnectTreadmill();
    await disconnectHrm();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopReconnect();
    _dataBatchTimer?.cancel();
    _dataBatchTimer = null;
    _pendingData = null;
    _dataSub?.cancel();
    _connSub?.cancel();
    _hrSampleSub?.cancel();
    _hrBatterySub?.cancel();
    _hrConnSub?.cancel();
    _dataCtrl.close();
    _connCtrl.close();
    final t = treadmill;
    treadmill = null;
    unawaited(t?.disconnect());
    final m = hrm;
    hrm = null;
    unawaited(m?.disconnect());
    super.dispose();
  }
}
