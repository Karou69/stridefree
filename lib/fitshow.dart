// Protokół Bluetooth FitShow (priorytetowy Stop z czyszczeniem kolejki, bezpieczny restart z PAU).
import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'ble_trace.dart';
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
    BleTrace.event(
      'FitShow',
      'try_attach_result',
      detail:
          'found=${txChar != null && rxChar != null} tx=${txChar?.uuid.str} rx=${rxChar?.uuid.str} '
          'txService=${txChar?.serviceUuid.str} rxService=${rxChar?.serviceUuid.str}',
    );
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
    BleTrace.event(
      'FitShow',
      'setup_start',
      serviceUuid: _tx.serviceUuid.str,
      characteristicUuid: _tx.uuid.str,
      detail:
          'device=${device.remoteId.str} name=$name rxService=${_rx.serviceUuid.str} '
          'rx=${_rx.uuid.str} withoutResponse=$_withoutResponse age=$age weightKg=$weightKg speedFactor=$speedFactor',
    );
    maxSpeed = 12;
    minSpeed = 1;
    maxIncline = 0;
    supportsIncline = false;

    _subs.add(
      device.connectionState.listen((s) {
        BleTrace.event(
          'FitShow',
          'connection_state',
          detail: 'state=$s device=${device.remoteId.str} fitshowState=$state',
        );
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

    _subs.add(
      _rx.onValueReceived.listen(
        _onRawBytes,
        onError: (Object e, StackTrace st) => BleTrace.event(
          'FitShow',
          'rx_notify_error',
          serviceUuid: _rx.serviceUuid.str,
          characteristicUuid: _rx.uuid.str,
          detail: 'error=$e stack=$st',
        ),
      ),
    );
    BleTrace.event(
      'FitShow',
      'subscribe_start',
      serviceUuid: _rx.serviceUuid.str,
      characteristicUuid: _rx.uuid.str,
      detail: 'kind=rx',
    );
    await _rx.setNotifyValue(true);
    BleTrace.event(
      'FitShow',
      'subscribe_success',
      serviceUuid: _rx.serviceUuid.str,
      characteristicUuid: _rx.uuid.str,
      detail: 'kind=rx isNotifying=${_rx.isNotifying}',
    );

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
    BleTrace.event(
      'FitShow',
      'setup_complete',
      detail: 'pollMs=1000 idleEvery=4',
    );
  }

  int _idleSkip = 0;

  void _pollStatus() {
    BleTrace.event(
      'FitShow',
      'poll_tick',
      detail:
          'state=$state disposed=$_disposed writing=$_writing queue=${_queue.length} idleSkip=$_idleSkip',
    );
    if (_disposed || _writing || _queue.isNotEmpty) return;
    if (state != fsStateRunning &&
        state != fsStateStarting &&
        state != fsStatePaused) {
      if ((++_idleSkip & 3) != 0) return;
    }
    BleTrace.tx(
      'FitShow',
      'poll_status_queued',
      serviceUuid: _tx.serviceUuid.str,
      characteristicUuid: _tx.uuid.str,
      bytes: _statusFrame,
      detail: 'state=$state queueBefore=${_queue.length}',
    );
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
            BleTrace.tx(
              'FitShow',
              'write_start',
              serviceUuid: _tx.serviceUuid.str,
              characteristicUuid: _tx.uuid.str,
              bytes: frame,
              detail:
                  'withoutResponse=$_withoutResponse timeoutMs=3000 queueRemaining=${_queue.length} state=$state',
            );
            await _tx
                .write(frame, withoutResponse: _withoutResponse)
                .timeout(const Duration(seconds: 3));
            BleTrace.tx(
              'FitShow',
              'write_success',
              serviceUuid: _tx.serviceUuid.str,
              characteristicUuid: _tx.uuid.str,
              bytes: frame,
              detail:
                  'withoutResponse=$_withoutResponse queueRemaining=${_queue.length}',
            );
          } catch (e, st) {
            debugPrint('FitShow write error: $e');
            BleTrace.tx(
              'FitShow',
              e is TimeoutException ? 'write_timeout' : 'write_error',
              serviceUuid: _tx.serviceUuid.str,
              characteristicUuid: _tx.uuid.str,
              bytes: frame,
              detail: 'withoutResponse=$_withoutResponse error=$e stack=$st',
            );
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
    BleTrace.tx(
      'FitShow',
      'send_payload_queued',
      serviceUuid: _tx.serviceUuid.str,
      characteristicUuid: _tx.uuid.str,
      bytes: fsFrame(payload),
      detail:
          'payload=${BleTrace.hexBytes(payload)} disposed=$_disposed queueBefore=${_queue.length} state=$state',
    );
    if (_disposed) return;
    if (payload.length >= 2 &&
        payload[0] == fsControl &&
        payload[1] == fsCtrlTarget) {
      final beforeRemove = _queue.length;
      _queue.removeWhere(
        (f) => f.length >= 3 && f[1] == fsControl && f[2] == fsCtrlTarget,
      );
      BleTrace.event(
        'FitShow',
        'queue_target_frames_replaced',
        detail:
            'removed=${beforeRemove - _queue.length} queue=${_queue.length}',
      );
    }
    _queue.add(fsFrame(payload));
    _drainQueue();
  }

  void _onRawBytes(List<int> raw) {
    BleTrace.rx(
      'FitShow',
      'rx_notify_raw',
      serviceUuid: _rx.serviceUuid.str,
      characteristicUuid: _rx.uuid.str,
      bytes: raw,
      detail:
          'disposed=$_disposed bufferBefore=${_rxBuffer.length} state=$state',
    );
    if (_disposed || raw.isEmpty) return;
    _rxBuffer.addAll(raw);

    if (_rxBuffer.length > 256) {
      BleTrace.event(
        'FitShow',
        'rx_buffer_trimmed',
        detail: 'before=${_rxBuffer.length} keep=128',
      );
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
        BleTrace.rx(
          'FitShow',
          payload == null ? 'rx_frame_candidate_invalid' : 'rx_frame_decoded',
          serviceUuid: _rx.serviceUuid.str,
          characteristicUuid: _rx.uuid.str,
          bytes: _rxBuffer.sublist(startIdx, endIdx + 1),
          detail:
              'start=$startIdx end=$endIdx payload=${payload == null ? '-' : BleTrace.hexBytes(payload)}',
        );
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
    BleTrace.rx(
      'FitShow',
      'rx_payload',
      serviceUuid: _rx.serviceUuid.str,
      characteristicUuid: _rx.uuid.str,
      bytes: p,
      detail: 'disposed=$_disposed stateBefore=$state',
    );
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
    if (st == null) {
      BleTrace.event(
        'FitShow',
        'rx_payload_not_status',
        detail: 'payload=${BleTrace.hexBytes(p)}',
      );
      return;
    }
    BleTrace.event(
      'FitShow',
      'status_parsed',
      detail:
          'state=${st.state} speedKmh=${st.speedKmh} incline=${st.incline} elapsedS=${st.elapsedS} '
          'kcal=${st.kcal} steps=${st.steps} heartRate=${st.heartRate} countdown=${st.countdown}',
    );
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
    BleTrace.marker(
      'fitshow_start_intent',
      detail:
          'state=$state wasPaused=$_wasPaused targetSpeed=$_targetSpeed targetIncline=$_targetIncline',
    );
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
    BleTrace.marker('fitshow_pause_intent', detail: 'state=$state');
    _stopRetryTimer?.cancel();
    _startSeq++;
    _stopping = false;
    _wasRunning = false;
    _wasPaused = true;
    _send([fsControl, fsCtrlPause]);
  }

  @override
  Future<void> stop() async {
    BleTrace.marker(
      'fitshow_stop_intent',
      detail: 'state=$state queue=${_queue.length}',
    );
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
    BleTrace.event(
      'FitShow',
      'stop_retry_scheduled',
      detail: 'delayMs=500 state=$state',
    );
    _stopRetryTimer = Timer(const Duration(milliseconds: 500), () {
      BleTrace.event(
        'FitShow',
        'stop_retry_timer_fired',
        detail: 'disposed=$_disposed stopping=$_stopping state=$state',
      );
      if (!_disposed && _stopping && state == fsStateRunning) {
        _send([fsControl, fsCtrlStop]);
      }
    });
  }

  @override
  Future<void> setSpeed(double kmh) async {
    BleTrace.marker(
      'fitshow_set_speed_intent',
      detail: 'kmh=$kmh state=$state stopping=$_stopping',
    );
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
    BleTrace.marker(
      'fitshow_set_incline_intent',
      detail:
          'pct=$pct state=$state supportsIncline=$supportsIncline stopping=$_stopping',
    );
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
    BleTrace.event(
      'FitShow',
      'disconnect_requested',
      detail:
          'disposed=$_disposed state=$state queue=${_queue.length} rxBuffer=${_rxBuffer.length}',
    );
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
      BleTrace.event(
        'FitShow',
        'unsubscribe_start',
        serviceUuid: _rx.serviceUuid.str,
        characteristicUuid: _rx.uuid.str,
      );
      await _rx.setNotifyValue(false);
      BleTrace.event(
        'FitShow',
        'unsubscribe_success',
        serviceUuid: _rx.serviceUuid.str,
        characteristicUuid: _rx.uuid.str,
      );
    } catch (e, st) {
      BleTrace.event(
        'FitShow',
        'unsubscribe_error',
        detail: 'error=$e stack=$st',
      );
    }
    try {
      await device.disconnect();
      BleTrace.event('FitShow', 'disconnect_success');
    } catch (e, st) {
      BleTrace.event(
        'FitShow',
        'disconnect_error',
        detail: 'error=$e stack=$st',
      );
    }
    await BleTrace.instance.flush();
    if (!_conn.isClosed) {
      _conn.add(false);
      await _conn.close();
    }
    if (!_data.isClosed) await _data.close();
  }
}
