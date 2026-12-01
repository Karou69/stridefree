// Algorytm wygładzania tętna z opaski optycznej (Decathlon HRM Band itp.)
// oraz kompensacja opóźnienia pomiaru z przedramienia.
import 'devices.dart';

class HrProcessor {
  final List<int> _medWin = [];
  double? _smoothed;
  double? _prevSmoothed;
  DateTime? _lastAt;
  int _trendCount = 0;
  int _trendSign = 0;
  int _lostContactCount = 0;
  int? _lastOutput;

  void reset() {
    _medWin.clear();
    _smoothed = null;
    _prevSmoothed = null;
    _lastAt = null;
    _trendCount = 0;
    _trendSign = 0;
    _lostContactCount = 0;
    _lastOutput = null;
  }

  int? process(HeartRateSample sample) {
    final now = DateTime.now();
    final dt = _lastAt == null
        ? 1.0
        : (now.difference(_lastAt!).inMilliseconds / 1000).clamp(0.3, 5.0);

    if (!sample.contactDetected || sample.bpm < 35 || sample.bpm > 235) {
      _lostContactCount++;
      return _lostContactCount <= 5 ? _lastOutput : null;
    }
    _lostContactCount = 0;
    _lastAt = now;

    // 1. Filtr medianowy z 3 ostatnich próbek odcina pojedyncze piki optyczne (bez alokacji listy)
    _medWin.add(sample.bpm);
    if (_medWin.length > 3) _medWin.removeAt(0);
    final double med;
    if (_medWin.length == 1) {
      med = _medWin[0].toDouble();
    } else if (_medWin.length == 2) {
      med = (_medWin[0] > _medWin[1] ? _medWin[0] : _medWin[1]).toDouble();
    } else {
      final a = _medWin[0], b = _medWin[1], c = _medWin[2];
      final m = a <= b
          ? (b <= c ? b : (a <= c ? c : a))
          : (a <= c ? a : (b <= c ? c : b));
      med = m.toDouble();
    }

    if (_smoothed == null) {
      _smoothed = med;
      _prevSmoothed = med;
      return _lastOutput = med.round();
    }

    // 2. Fizjologiczny ogranicznik tempa zmian (maks. ~6 bpm/s)
    final maxStep = (6.0 * dt).clamp(3.0, 18.0);
    final clamped = (med - _smoothed!).abs() > maxStep
        ? _smoothed! + maxStep * (med - _smoothed!).sign
        : med;

    // 3. Adaptacyjne wygładzanie EMA
    final alpha = sample.rrMs.isNotEmpty ? 0.35 : 0.25;
    _prevSmoothed = _smoothed;
    _smoothed = _smoothed! * (1.0 - alpha) + clamped * alpha;

    // 4. Predykcyjna kompensacja opóźnienia optycznego (~3.5 s przy stałym trendzie)
    final vel = (_smoothed! - _prevSmoothed!) / dt;
    final sign = vel.abs() < 0.2 ? 0 : (vel > 0 ? 1 : -1);
    if (sign != 0 && sign == _trendSign) {
      _trendCount++;
    } else {
      _trendSign = sign;
      _trendCount = sign == 0 ? 0 : 1;
    }
    final lead = _trendCount >= 3 ? (vel * 3.5).clamp(-4.0, 5.0) : 0.0;

    return _lastOutput = (_smoothed! + lead).round().clamp(35, 235);
  }
}

/// Przesuwa próbki tętna z opaski optycznej o [shiftSamples] (1 próbka = 5 s) wcześniej w czasie.
List<int> alignOpticalHrSamples(List<int> hrSamples, {int shiftSamples = 1}) {
  if (shiftSamples <= 0 || hrSamples.length <= shiftSamples) return hrSamples;
  return [
    for (var i = shiftSamples; i < hrSamples.length; i++) hrSamples[i],
    for (var i = 0; i < shiftSamples; i++) hrSamples.last,
  ];
}

/// Wylicza krzywą zależności średniego tętna od prędkości (co 0.5 km/h) bez zbędnych alokacji.
List<({double speedKmh, double avgHr})> computeSpeedVsHr(
  List<double> speeds,
  List<int> hrs, {
  int shiftSamples = 0,
}) {
  if (speeds.isEmpty || hrs.isEmpty) return const [];
  final shift = shiftSamples < 0 ? 0 : shiftSamples;
  final n = speeds.length < hrs.length ? speeds.length : hrs.length;
  final sum = <int, double>{};
  final cnt = <int, int>{};

  for (var i = 0; i < n; i++) {
    final s = speeds[i];
    final hrIdx = (i + shift) < hrs.length ? i + shift : hrs.length - 1;
    final h = hrs[hrIdx];
    if (s < 2.0 || h <= 0) continue;
    final bucket = (s * 2).round();
    sum[bucket] = (sum[bucket] ?? 0) + h;
    cnt[bucket] = (cnt[bucket] ?? 0) + 1;
  }

  final keys = sum.keys.toList()..sort();
  return [
    for (final k in keys) (speedKmh: k / 2.0, avgHr: sum[k]! / cnt[k]!),
  ];
}