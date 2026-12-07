// Zarządza urządzeniami Bluetooth: bieżnią FTMS/FitShow/Demo oraz czujnikiem tętna.
// Dodaje automatyczne ponowne łączenie (auto-reconnect) gdy połączenie w treningu urwą się.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'devices.dart';
import 'models.dart';
import 'state.dart';

class BleDeviceManager extends ChangeNotifier {
  Treadmill? _treadmill;
  HeartRateMonitor? _hrm;
  final _dataCtrl = StreamController<TreadmillData>.broadcast();
  final _connCtrl = StreamController<bool>.broadcast();
  final List<StreamSubscription> _subs = [];

  bool _reconnecting = false;
  bool _busy = false;
  String? _error;
  int? _lastHr;
  bool keepAlive = false;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  static const int _maxReconnectAttempts = 10;
  static const Duration _reconnectDelay = Duration(seconds: 3);

  BluetoothDevice? _pendingDevice;
  int _age = 30;
  double _weightKg = 75;
  bool _fitshowMiles = false;
  bool _preferFitShow = false;

  Treadmill? get treadmill => _treadmill;
  HeartRateMonitor? get hrm => _hrm;
  bool get connected => _treadmill != null && !_reconnecting;
  bool get reconnecting => _reconnecting;
  bool get busy => _busy || _reconnecting;
  String? get error => _error;
  int? get strapHr => _lastHr;
  int? get hrmBattery => _hrm?.batteryPct;
  int? get heartRate => _lastHr ?? _treadmillData?.heartRate;

  Future<void> disconnectTreadmill() async {
    await disconnect();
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
    await connect(device);
  }

  Future<void> connectDemo() async {
    _stopReconnect();
    _error = null;
    _attachTreadmill(SimulatedTreadmill());
    _connCtrl.add(true);
    notifyListeners();
  }

  TreadmillData get last =>
      _treadmillData ?? const TreadmillData();
  TreadmillData? _treadmillData;

  Stream<TreadmillData> get data => _dataCtrl.stream;
  Stream<bool> get connection => _connCtrl.stream;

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

  Future<bool> connect(BluetoothDevice device) async {
    _stopReconnect();
    _pendingDevice = device;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      final t = await connectAnyTreadmill(
        device,
        age: _age,
        weightKg: _weightKg,
        fitshowMiles: _fitshowMiles,
        preferFitShow: _preferFitShow,
      );
      _attachTreadmill(t);
      _reconnectAttempts = 0;
      _connCtrl.add(true);
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('DeviceManager connect error: $e');
      _error = e.toString();
      _connCtrl.add(false);
      notifyListeners();
      return false;
    } finally {
      _busy = false;
      _pendingDevice = null;
      notifyListeners();
    }
  }

  void _attachTreadmill(Treadmill t) {
    _detachTreadmill();
    _treadmill = t;

    _subs.add(t.data.listen((d) {
      _treadmillData = d;
      if (!_dataCtrl.isClosed) _dataCtrl.add(d);
    }));

    _subs.add(t.connection.listen((connected) {
      if (!_connCtrl.isClosed) _connCtrl.add(connected);
      if (!connected && keepAlive && _training) {
        _scheduleReconnect();
      }
    }));
  }

  void _detachTreadmill() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _treadmill?.disconnect();
    _treadmill = null;
  }

  void setTrainingState(bool running) {
    _training = running;
  }
  bool _training = false;

  void _scheduleReconnect() {
    if (_reconnecting || !keepAlive || !_training) return;
    if (_reconnectAttempts >= _maxReconnectAttempts) {
      debugPrint('DeviceManager: max reconnect attempts reached');
      _connCtrl.add(false);
      notifyListeners();
      return;
    }
    _reconnecting = true;
    _reconnectAttempts++;
    notifyListeners();

    _reconnectTimer = Timer.periodic(_reconnectDelay, (_) async {
      if (!_reconnecting || !keepAlive || !_training) {
        _stopReconnect();
        return;
      }
      if (_pendingDevice == null) {
        _stopReconnect();
        return;
      }
      debugPrint('DeviceManager: reconnect attempt $_reconnectAttempts');
      final ok = await connect(_pendingDevice!);
      if (ok) {
        _stopReconnect();
        _connCtrl.add(true);
        notifyListeners();
      }
    });
  }

  void _stopReconnect() {
    _reconnecting = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    notifyListeners();
  }

  Future<void> disconnect() async {
    _stopReconnect();
    keepAlive = false;
    _training = false;
    _detachTreadmill();
    if (_hrm != null) {
      await _hrm!.disconnect();
      _hrm = null;
    }
    _connCtrl.add(false);
    notifyListeners();
  }

  Future<void> connectHrm(BluetoothDevice device) async {
    if (_hrm != null) await _hrm!.disconnect();
    _hrm = await HeartRateMonitor.connect(device);
    _subs.add(_hrm!.heartRate.listen((bpm) {
      _lastHr = bpm;
      notifyListeners();
    }));
    notifyListeners();
  }

  Future<void> disconnectHrm() async {
    if (_hrm != null) {
      await _hrm!.disconnect();
      _hrm = null;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    disconnect();
    _dataCtrl.close();
    _connCtrl.close();
    super.dispose();
  }
}

