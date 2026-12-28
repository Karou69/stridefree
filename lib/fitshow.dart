// Protokół Bluetooth FitShow (priorytetowy Stop z czyszczeniem kolejki, bezpieczny restart z PAU).
import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'devices.dart';
import 'l10n.dart';
import 'models.dart';

const fsInfo = 0x50;
const fsStatus = 0x51;
const fsControl = 0x53;

const fsInfoModel = 0x00;
const fsInfoSpeed = 0x02;
const fsInfoIncline = 0x03;

const fsCtrlUser = 0x00;
const fsCtrlStart = 0x01;
const fsCtrlTarget = 0x02;
const fsCtrlStop = 0x03;
const fsCtrlPause = 0x06;

const fsStateNormal = 0;
const fsStateEnd = 1;
const fsStateStarting = 2;
const fsStateRunning = 3;
const fsStateStopping = 4;
const fsStateError = 5;
const fsStateSafety = 6;
const fsStatePaused = 10;

final fitshowServices = [Guid('FFF0'), Guid('FFE0')];
final _writeChars = [Guid('FFF2'), Guid('FFE1')];
final _notifyChars = [Guid('FFF1'), Guid('FFE4')];

const List<int> _statusFrame = [0x02, fsStatus, fsStatus, 0x03];

Uint8List fsFrame(List<int> payload) {
  final len = payload.length;
  final out = Uint8List(len + 3);
  out[0] = 0x02;
  var x = 0;
  for (var i = 0; i < len; i++) {
    final b = payload[i] & 0xFF;
    out[i + 1] = b;
    x ^= b;
  }
  out[len + 1] = x & 0xFF;
  out[len + 2] = 0x03;
  return out;
}

List<int>? fsUnframe(List<int> data, [int start = 0, int? end]) {
  final endExclusive = end ?? data.length;
  final len = endExclusive - start;
  if (len < 4 || data[start] != 0x02 || data[endExclusive - 1] != 0x03) {
    return null;
  }
  final payloadLen = len - 3;
  final payload = List<int>.filled(payloadLen, 0, growable: false);
  var x = 0;
  for (var i = 0; i < payloadLen; i++) {
    final b = data[start + 1 + i];
    payload[i] = b;
    x ^= b;
  }
  return x == data[endExclusive - 2] ? payload : null;
}

class FitShowStatus {
  final int state;
  final double speedKmh;
  final double incline;
  final int elapsedS;
  final int kcal;
  final int steps;
  final int heartRate;
  final int countdown;

  const FitShowStatus({
    required this.state,
    this.speedKmh = 0,
    this.incline = 0,
    this.elapsedS = 0,
    this.kcal = 0,
    this.steps = 0,
    this.heartRate = 0,
    this.countdown = 0,
  });
}

FitShowStatus? parseFitShowStatus(List<int> p, {double speedFactor = 1}) {
  if (p.length < 2 || p[0] != fsStatus) return null;
  final state = p[1];
  if (state == fsStateStarting) {
    return FitShowStatus(state: state, countdown: p.length > 2 ? p[2] : 0);
  }
  if (p.length < 13) return FitShowStatus(state: state);
  final inc = p[3] >= 128 ? p[3] - 256 : p[3];
  return FitShowStatus(
    state: state,
    speedKmh: state == fsStateRunning ? p[2] / 10 * speedFactor : 0,
    incline: inc.toDouble(),
    elapsedS: p[4] | (p[5] << 8),
    kcal: p[8] | (p[9] << 8),
    steps: p[10] | (p[11] << 8),
    heartRate: p[12],
  );
}

class FitShowTreadmill extends Treadmill {
  final BluetoothDevice device;
  final double speedFactor;
  late BluetoothCharacteristic _tx;
  late BluetoothCharacteristic _rx;
  late bool _withoutResponse;

  final _data = StreamController<TreadmillData>.broadcast();
  final _conn = StreamController<bool>.broadcast();
  final List<StreamSubscription> _subs = [];
  final Queue<List<int>> _queue = Queue();
  final List<int> _rxBuffer = [];

  Timer? _pollTimer;
  Timer? _stopRetryTimer;
  Future<void> _writeLock = Future.value();
  bool _writing = false;
  bool _disposed = false;
  int _startSeq = 0;

  int state = fsStateNormal;
  double _targetSpeed = 0;
  double _targetIncline = 0;
  bool _pendingTarget = false;
  bool _wasRunning = false;
  bool _wasPaused = false;
  bool _stopping = false;

  TreadmillData? _pendingData;
  Timer? _batchTimer;
  static const Duration _batchWindow = Duration(milliseconds: 100);

  FitShowTreadmill._(this.device, this.speedFactor);

  @override
  String get name => device.platformName.isNotEmpty
      ? device.platformName
      : tx('Bieżnia FitShow', 'FitShow treadmill');

  @override
  Stream<TreadmillData> get data => _data.stream;

  @override
  Stream<bool> get connection => _conn.stream;

  static Future<FitShowTreadmill?> tryAttach(
    BluetoothDevice device,
    List<BluetoothService> services, {
    required int age,
    required double weightKg,
    bool miles = false,
  }) async {
    BluetoothCharacteristic? txChar, rxChar;
    final serviceCount = services.length;
    for (var pass = 0; pass < 2 && txChar == null; ++pass) {
      for (int i = 0; i < serviceCount; ++i) {
        final service = services[i];
        var isFitShow = false;
        final fitShowCount = fitshowServices.length;
        for (int j = 0; j < fitShowCount; ++j) {
          if (service.uuid == fitshowServices[j]) {
            isFitShow = true;
            break;
          }
        }
        if ((pass == 0) != isFitShow) continue;
        BluetoothCharacteristic? candidateTx, candidateRx;
        final characteristicCount = service.characteristics.length;
        for (int j = 0; j < characteristicCount; ++j) {
          final characteristic = service.characteristics[j];
          if (candidateTx == null) {
            for (final uuid in _writeChars) {
              if (characteristic.uuid == uuid) {
                candidateTx = characteristic;
                break;
              }
            }
          }
          if (candidateRx == null) {
            for (final uuid in _notifyChars) {
              if (characteristic.uuid == uuid) {
                candidateRx = characteristic;
                break;
              }
            }
          }
          if (candidateTx != null && candidateRx != null) break;
        }
        if (candidateTx != null && candidateRx != null) {
          txChar = candidateTx;
          rxChar = candidateRx;
          break;
        }
      }
    }
    if (txChar == null || rxChar == null) return null;

    final t = FitShowTreadmill._(device, miles ? 1.60934 : 1);
    t._tx = txChar;
    t._rx = rxChar;
    t._withoutResponse =
        !txChar.properties.write && txChar.properties.writeWithoutResponse;
    await t._setup(age: age, weightKg: weightKg);
    return t;
  }

  Future<void> _setup({required int age, required double weightKg}) async {
    maxSpeed = 12;
    minSpeed = 1;
    maxIncline = 0;
    supportsIncline = false;

    _subs.add(
      device.connectionState.listen((s) {
        if (!_conn.isClosed) {
          _conn.add(s == BluetoothConnectionState.connected);
        }
        if (s == BluetoothConnectionState.disconnected) {
          _pollTimer?.cancel();
          _stopRetryTimer?.cancel();
          _batchTimer?.cancel();
          _batchTimer = null;
          _pendingData = null;
          _startSeq++;
          _queue.clear();
          _rxBuffer.clear();
        }
      }),
    );

    _subs.add(_rx.onValueReceived.listen(_onRawBytes));
    await _rx.setNotifyValue(true);

    final now = DateTime.now();
    _send([
      fsControl,
      fsCtrlUser,
      0,
      0,
      110,
      age.clamp(10, 99),
      weightKg.round().clamp(30, 250),
    ]);
    _send([
      fsInfo,
      fsInfoModel,
      now.year - 2000,
      now.month,
      now.day,
      now.hour,
      now.minute,
      now.second,
    ]);
    _send([fsInfo, fsInfoSpeed]);
    _send([fsInfo, fsInfoIncline]);

    _pollTimer = Timer.periodic(
      const Duration(milliseconds: 1000),
      (_) => _pollStatus(),
    );
  }

  int _idleSkip = 0;

  void _pollStatus() {
    if (_disposed || _writing || _queue.isNotEmpty) return;
    if (state != fsStateRunning &&
        state != fsStateStarting &&
        state != fsStatePaused) {
      if ((++_idleSkip & 3) != 0) return;
    }
    _queue.add(_statusFrame);
    _drainQueue();
  }

  void _drainQueue() {
    if (_writing || _disposed || _queue.isEmpty) return;
    _writing = true;
    _writeLock = _writeLock.then((_) async {
      try {
        while (_queue.isNotEmpty && !_disposed) {
          final frame = _queue.removeFirst();
          try {
            await _tx
                .write(frame, withoutResponse: _withoutResponse)
                .timeout(const Duration(seconds: 3));
          } catch (e) {
            debugPrint('FitShow write error: $e');
          }
        }
      } finally {
        _writing = false;
        if (_queue.isNotEmpty && !_disposed) {
          _drainQueue();
        }
      }
    });
  }

  void _send(List<int> payload) {
    if (_disposed) return;
    if (payload.length >= 2 &&
        payload[0] == fsControl &&
        payload[1] == fsCtrlTarget) {
      _queue.removeWhere(
        (f) => f.length >= 3 && f[1] == fsControl && f[2] == fsCtrlTarget,
      );
    }
    _queue.add(fsFrame(payload));
    _drainQueue();
  }

  void _onRawBytes(List<int> raw) {
    if (_disposed || raw.isEmpty) return;
    _rxBuffer.addAll(raw);

    if (_rxBuffer.length > 256) {
      _rxBuffer.removeRange(0, _rxBuffer.length - 128);
    }

    var offset = 0;
    while (offset < _rxBuffer.length) {
      final startIdx = _rxBuffer.indexOf(0x02, offset);
      if (startIdx == -1) {
        _rxBuffer.clear();
        return;
      }

      var matched = false;
      var searchFrom = startIdx + 3;
      while (searchFrom < _rxBuffer.length) {
        final endIdx = _rxBuffer.indexOf(0x03, searchFrom);
        if (endIdx == -1 || endIdx - startIdx + 1 > 48) break;

        final payload = fsUnframe(_rxBuffer, startIdx, endIdx + 1);
        if (payload != null) {
          _onPayload(payload);
          offset = endIdx + 1;
          matched = true;
          break;
        }
        searchFrom = endIdx + 1;
      }

      if (!matched) {
        if (_rxBuffer.length - startIdx > 48) {
          offset = startIdx + 1;
          continue;
        }
        offset = startIdx;
        break;
      }
    }

    if (offset >= _rxBuffer.length) {
      _rxBuffer.clear();
    } else if (offset > 0) {
      _rxBuffer.removeRange(0, offset);
    }
  }

  void _onPayload(List<int> p) {
    if (_disposed || p.length < 2) return;

    if (p[0] == fsInfo) {
      if (p[1] == fsInfoSpeed && p.length >= 4) {
        maxSpeed = p[2] / 10 * speedFactor;
        minSpeed = (p[3] / 10 * speedFactor).clamp(0.5, maxSpeed);
      } else if (p[1] == fsInfoIncline && p.length >= 4) {
        final mx = p[2] >= 128 ? p[2] - 256 : p[2];
        final mn = p[3] >= 128 ? p[3] - 256 : p[3];
        maxIncline = mx.toDouble();
        minIncline = mn.toDouble();
        supportsIncline = mx > 0;
      }
      return;
    }

    final st = parseFitShowStatus(p, speedFactor: speedFactor);
    if (st == null) return;
    state = st.state;

    if (state == fsStateRunning && _pendingTarget && !_stopping) {
      _pendingTarget = false;
      _sendTarget();
    }

    bool? hwPaused;
    bool? safety;
    if (state == fsStateRunning && !_stopping) {
      _wasRunning = true;
      _wasPaused = false;
      hwPaused = false;
      safety = false;
    } else if (state == fsStateSafety || state == fsStateError) {
      _wasRunning = false;
      _wasPaused = true;
      hwPaused = true;
      safety = true;
    } else if (state == fsStatePaused) {
      _wasPaused = true;
      if (_wasRunning) {
        _wasRunning = false;
        hwPaused = true;
      }
      safety = false;
    } else if (_wasRunning && state != fsStateStarting) {
      _wasRunning = false;
      _wasPaused = true;
      hwPaused = true;
    }

    final next = TreadmillData(
      speedKmh: st.speedKmh,
      inclinePct: st.incline,
      kcal: st.kcal > 0 ? st.kcal : null,
      heartRate: st.heartRate > 0 ? st.heartRate : null,
      elapsedS: st.elapsedS,
      steps: st.steps > 0 ? st.steps : null,
      hardwarePaused: hwPaused,
      safetyStop: safety,
    );
    _pendingData = _pendingData?.merge(next) ?? next;
    final urgent = hwPaused != null || safety != null;
    if (urgent) {
      _batchTimer?.cancel();
      _batchTimer = null;
      _flushPending();
    } else {
      _batchTimer ??= Timer(_batchWindow, _flushPending);
    }
  }

  void _flushPending() {
    _batchTimer = null;
    final d = _pendingData;
    _pendingData = null;
    if (d != null && !_data.isClosed) _data.add(d);
  }

  void _sendTarget() {
    if (_stopping) return;
    final effSpeed = _targetSpeed > 0 ? _targetSpeed : minSpeed;
    final s = (effSpeed / speedFactor * 10).round().clamp(0, 255);
    final i = _targetIncline.round();
    _send([fsControl, fsCtrlTarget, s, i < 0 ? i + 256 : i]);
  }

  @override
  Future<void> start() async {
    _stopRetryTimer?.cancel();
    _stopping = false;
    final seq = ++_startSeq;
    final needReset = state == fsStatePaused || _wasPaused;
    _wasPaused = false;
    if (_targetSpeed > 0 || _targetIncline > 0) {
      _pendingTarget = true;
    }
    if (needReset) {
      _send([fsControl, fsCtrlStop]);
      await Future.delayed(const Duration(milliseconds: 1000));
      if (_disposed || _stopping || seq != _startSeq) return;
      if (_targetSpeed > 0 || _targetIncline > 0) {
        _pendingTarget = true;
      }
      _send([fsControl, fsCtrlStart]);
      return;
    }
    _send([fsControl, fsCtrlStart]);
  }

  @override
  Future<void> pause() async {
    _stopRetryTimer?.cancel();
    _startSeq++;
    _stopping = false;
    _wasRunning = false;
    _wasPaused = true;
    _send([fsControl, fsCtrlPause]);
  }

  @override
  Future<void> stop() async {
    _startSeq++;
    _stopRetryTimer?.cancel();
    _stopping = true;
    _wasRunning = false;
    _wasPaused = false;
    _pendingTarget = false;
    _targetSpeed = 0;
    _targetIncline = 0;
    _queue.clear();
    _send([fsControl, fsCtrlStop]);
    _stopRetryTimer = Timer(const Duration(milliseconds: 500), () {
      if (!_disposed && _stopping && state == fsStateRunning) {
        _send([fsControl, fsCtrlStop]);
      }
    });
  }

  @override
  Future<void> setSpeed(double kmh) async {
    if (_stopping) return;
    _targetSpeed = kmh.clamp(minSpeed, maxSpeed);
    if (state == fsStateRunning) {
      _sendTarget();
    } else {
      _pendingTarget = true;
    }
  }

  @override
  Future<void> setIncline(double pct) async {
    if (!supportsIncline || _stopping) return;
    _targetIncline = pct.clamp(minIncline, maxIncline);
    if (state == fsStateRunning) {
      _sendTarget();
    } else {
      _pendingTarget = true;
    }
  }

  @override
  Future<void> disconnect() async {
    if (_disposed) return;
    _disposed = true;
    _startSeq++;
    _wasRunning = false;
    _wasPaused = false;
    _pollTimer?.cancel();
    _stopRetryTimer?.cancel();
    _stopRetryTimer = null;
    _batchTimer?.cancel();
    _batchTimer = null;
    _pendingData = null;
    _queue.clear();
    _rxBuffer.clear();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    try {
      await _rx.setNotifyValue(false);
    } catch (_) {}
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
