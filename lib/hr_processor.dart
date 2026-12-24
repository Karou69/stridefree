import 'dart:typed_data';

import 'devices.dart';

class HrProcessor {
  final Int32List _medWin = Int32List(3);
  int _medCount = 0;
  int _medNext = 0;
  double? _smoothed;
  double? _prevSmoothed;
  int _lastAtMs = 0;
  int _trendCount = 0;
  int _trendSign = 0;
  int _lostContactCount = 0;
  int? _lastOutput;

  void reset() {
    _medWin.fillRange(0, 3, 0);
    _medCount = 0;
    _medNext = 0;
    _smoothed = null;
    _prevSmoothed = null;
    _lastAtMs = 0;
    _trendCount = 0;
    _trendSign = 0;
    _lostContactCount = 0;
    _lastOutput = null;
  }

  @pragma('vm:prefer-inline')
  @pragma('vm:align-loops')
  int? process(HeartRateSample sample) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final lastAtMs = _lastAtMs;
    final dt = lastAtMs == 0
        ? 1.0
        : ((nowMs - lastAtMs) / 1000.0).clamp(0.3, 5.0);

    final bpm = sample.bpm;
    if (!sample.contactDetected || bpm < 35 || bpm > 235) {
      final lost = ++_lostContactCount;
      return lost <= 5 ? _lastOutput : null;
    }
    _lostContactCount = 0;
    _lastAtMs = nowMs;

    if (_medCount < 3) {
      _medWin[_medCount++] = bpm;
      _medNext = _medCount % 3;
    } else {
      _medWin[_medNext] = bpm;
      _medNext = (_medNext + 1) % 3;
    }

    final start = _medCount == 3 ? _medNext : 0;
    final a = _medWin[start];
    final b = _medCount > 1 ? _medWin[(start + 1) % 3] : a;
    final double med;
    if (_medCount == 1) {
      med = a.toDouble();
    } else if (_medCount == 2) {
      med = (a > b ? a : b).toDouble();
    } else {
      final c = _medWin[(start + 2) % 3];
      final m = a <= b
          ? (b <= c ? b : (a <= c ? c : a))
          : (a <= c ? a : (b <= c ? c : b));
      med = m.toDouble();
    }

    final smoothed = _smoothed;
    if (smoothed == null) {
      _smoothed = med;
      _prevSmoothed = med;
      return _lastOutput = med.round();
    }

    final maxStep = (6.0 * dt).clamp(3.0, 18.0);
    final delta = med - smoothed;
    final clamped = delta.abs() > maxStep
        ? smoothed + maxStep * delta.sign
        : med;
    final alpha = sample.rrMs.isNotEmpty ? 0.35 : 0.25;
    _prevSmoothed = smoothed;
    final nextSmoothed = smoothed * (1.0 - alpha) + clamped * alpha;
    _smoothed = nextSmoothed;

    final prevSmoothed = _prevSmoothed!;
    final vel = (nextSmoothed - prevSmoothed) / dt;
    final sign = vel.abs() < 0.2 ? 0 : (vel > 0 ? 1 : -1);
    if (sign != 0 && sign == _trendSign) {
      _trendCount++;
    } else {
      _trendSign = sign;
      _trendCount = sign == 0 ? 0 : 1;
    }
    final lead = _trendCount >= 3 ? (vel * 3.5).clamp(-4.0, 5.0) : 0.0;
    return _lastOutput = (nextSmoothed + lead).round().clamp(35, 235);
  }
}

@pragma('vm:align-loops')
List<int> alignOpticalHrSamples(List<int> hrSamples, {int shiftSamples = 1}) {
  final len = hrSamples.length;
  if (shiftSamples <= 0 || len <= shiftSamples) return hrSamples;
  final out = List<int>.filled(len, 0, growable: false);
  var i = 0;
  for (; i < len - shiftSamples; ++i) {
    out[i] = hrSamples[i + shiftSamples];
  }
  final last = hrSamples[len - 1];
  for (; i < len; ++i) {
    out[i] = last;
  }
  return out;
}

@pragma('vm:align-loops')
List<({double speedKmh, double avgHr})> computeSpeedVsHr(
  List<double> speeds,
  List<int> hrs, {
  int shiftSamples = 0,
}) {
  final speedLen = speeds.length;
  final hrLen = hrs.length;
  if (speedLen == 0 || hrLen == 0) return const [];
  final shift = shiftSamples < 0 ? 0 : shiftSamples;
  final n = speedLen < hrLen ? speedLen : hrLen;
  final keys = <int>[];
  final sums = <double>[];
  final counts = <int>[];

  for (int i = 0; i < n; ++i) {
    final speed = speeds[i];
    final hrIndex = i + shift < hrLen ? i + shift : hrLen - 1;
    final hr = hrs[hrIndex];
    if (speed < 2.0 || hr <= 0) continue;
    final bucket = (speed * 2).round();

    var lo = 0;
    var hi = keys.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (keys[mid] < bucket) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo < keys.length && keys[lo] == bucket) {
      sums[lo] += hr;
      counts[lo]++;
    } else {
      keys.insert(lo, bucket);
      sums.insert(lo, hr.toDouble());
      counts.insert(lo, 1);
    }
  }

  final out = <({double speedKmh, double avgHr})>[];
  final bucketCount = keys.length;
  for (int i = 0; i < bucketCount; ++i) {
    out.add((speedKmh: keys[i] / 2.0, avgHr: sums[i] / counts[i]));
  }
  return out;
}
