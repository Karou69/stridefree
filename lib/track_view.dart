// Rozwijane panele szczegółów metryk (tor 400 m, ranking na żywo, spalone kalorie, tempo, kroki, wznios, tętno).
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PathMetric, PointMode;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'l10n.dart';
import 'models.dart';
import 'ranking.dart';
import 'widgets.dart';

enum MetricDetail { track, calories, pace, steps, elevation, heartRate, ranking }

class MetricDetailPanel extends StatelessWidget {
  final MetricDetail detail;
  final double distanceM;
  final double speedKmh;
  final double kcal;
  final int elapsedSec;
  final int steps;
  final bool stepsEstimated;
  final double elevationM;
  final double inclinePct;
  final int? hr;
  final int maxHr;
  final int hrZone;
  final double heightCm;
  final int stepGoal;
  final LiveRaceEngine? race;
  final ValueChanged<int>? onSelectStepGoal;
  final VoidCallback onClose;

  const MetricDetailPanel({
    super.key,
    required this.detail,
    required this.distanceM,
    required this.speedKmh,
    required this.kcal,
    required this.elapsedSec,
    required this.steps,
    required this.stepsEstimated,
    required this.elevationM,
    required this.inclinePct,
    required this.hr,
    required this.maxHr,
    required this.hrZone,
    required this.heightCm,
    this.stepGoal = 10000,
    this.race,
    this.onSelectStepGoal,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    if (detail == MetricDetail.track) {
      return Track400View(
        distanceM: distanceM,
        speedKmh: speedKmh,
        hr: hr,
        onExitTrack: onClose,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final (icon, title, body) = switch (detail) {
      MetricDetail.ranking => (
        Icons.emoji_events,
        tx('Ranking · wyścig na żywo', 'Ranking · live race'),
        race != null
            ? LiveRankingDetail(race: race!)
            : Text(
                tx('Brak aktywnego wyścigu.', 'No active race.'),
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
      ),
      MetricDetail.calories => (
        Icons.local_fire_department,
        tx('Spalanie · ekwiwalenty', 'Burn · food equivalents'),
        _caloriesBody(cs),
      ),
      MetricDetail.pace => (
        Icons.speed,
        tx('Tempo · prognoza czasów', 'Pace · finish projections'),
        _paceBody(cs),
      ),
      MetricDetail.steps => (
        Icons.directions_walk,
        tx('Kroki · kadencja i cele', 'Steps · cadence & goals'),
        _stepsBody(cs),
      ),
      MetricDetail.elevation => (
        Icons.landscape,
        tx('Wznios · piętra i szczyty', 'Elevation · floors & peaks'),
        _elevationBody(cs),
      ),
      MetricDetail.heartRate => (
        Icons.favorite,
        tx('Tętno · strefy wysiłku', 'Heart rate · live zones'),
        _hrBody(cs),
      ),
      MetricDetail.track => (Icons.stadium_outlined, '', const SizedBox()),
    };

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0A0D),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: cs.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              InkWell(
                onTap: onClose,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.grid_view_rounded,
                        size: 14,
                        color: cs.primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        tx('Kafelki', 'Tiles'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          body,
        ],
      ),
    );
  }

  Widget _caloriesBody(ColorScheme cs) {
    final kcalPerMin = elapsedSec >= 10 ? kcal / (elapsedSec / 60) : 0.0;
    final items = [
      ('🍌', tx('Banan', 'Banana'), kcal / 90),
      ('🍫', tx('Kostka czekolady', 'Choc. square'), kcal / 27),
      ('🍩', tx('Pączek', 'Donut'), kcal / 290),
      ('🍕', tx('Kawałek pizzy', 'Pizza slice'), kcal / 280),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '${kcal.toStringAsFixed(0)} kcal',
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              '${kcalPerMin.toStringAsFixed(1)} kcal/min',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: cs.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (emoji, name, qty) in items)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cs.surfaceContainerHighest),
                ),
                child: Text(
                  '$emoji ${qty.toStringAsFixed(1)}× $name',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _paceBody(ColorScheme cs) {
    final curPace = speedKmh >= 0.5 ? 60 / speedKmh : null;
    final avgPace = (distanceM >= 20 && elapsedSec > 0)
        ? (elapsedSec / 60) / (distanceM / 1000)
        : null;
    final basePace = curPace ?? avgPace;
    final splits = [
      ('1 km', 1.0),
      ('3 km', 3.0),
      ('5 km', 5.0),
      ('10 km', 10.0),
      ('21.1 km', 21.097),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '${tx('Aktualne', 'Current')}: ${fmtPace(curPace)} /km',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: cs.primary,
              ),
            ),
            const Spacer(),
            Text(
              '${tx('Średnie', 'Avg')}: ${fmtPace(avgPace)} /km',
              style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (label, km) in splits)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cs.surfaceContainerHighest),
                ),
                child: Text(
                  '$label · ${basePace == null ? '--:--' : fmtDuration((basePace * 60 * km).round())}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _stepsBody(ColorScheme cs) {
    final strideM = speedKmh >= 0.5
        ? strideLengthM(heightCm, speedKmh, inclinePct: inclinePct)
        : 0.0;
    final liveSpm = (speedKmh >= 0.5 && strideM > 0)
        ? ((speedKmh / 3.6) / strideM * 60).round()
        : 0;
    final avgSpm = elapsedSec >= 10 ? (steps / (elapsedSec / 60)).round() : 0;
    final safeGoal = stepGoal < 1000 ? 10000 : stepGoal;
    final pctGoal = (steps / safeGoal).clamp(0.0, 1.0);
    final left = safeGoal - steps;
    final etaSec = (left > 0 && liveSpm > 0)
        ? (left / liveSpm * 60).round()
        : null;
    const goalChoices = [3000, 5000, 8000, 10000, 15000, 20000];
    final strideLabel = strideM > 0 ? '${(strideM * 100).round()} cm' : '—';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '${fmtSteps(steps, estimated: stepsEstimated)} ${tx('kroków', 'steps')}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            Text(
              '$liveSpm spm (${tx('śr.', 'avg')} $avgSpm)',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: cs.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '${tx('Długość kroku', 'Stride length')}: $strideLabel · ${tx('Cel', 'Goal')} ${fmtSteps(safeGoal)}: ${(pctGoal * 100).round()}%'
          '${etaSec != null ? ' (~${fmtDuration(etaSec)})' : left <= 0 ? ' ✓' : ''}',
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: pctGoal,
          minHeight: 7,
          borderRadius: BorderRadius.circular(4),
        ),
        if (onSelectStepGoal != null) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final g in goalChoices)
                ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  label: Text('${g ~/ 1000}k'),
                  selected: safeGoal == g,
                  onSelected: (_) => onSelectStepGoal!(g),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _elevationBody(ColorScheme cs) {
    final floors = (elevationM / 3).floor();
    final targets = [
      (tx('Pałac Kultury', 'Palace of Culture'), 237.0),
      (tx('Wieża Eiffla', 'Eiffel Tower'), 300.0),
      ('Giewont', 1895.0),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '${elevationM.toStringAsFixed(0)} m · $floors ${tx('pięter', 'floors')}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            Text(
              '${tx('Nachylenie', 'Incline')}: ${inclinePct.toStringAsFixed(1)}%',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: cs.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final (name, h) in targets) ...[
          Row(
            children: [
              Expanded(
                child: Text(name, style: const TextStyle(fontSize: 12)),
              ),
              Text(
                '${(elevationM / h * 100).clamp(0, 999).round()}% (${h.toInt()} m)',
                style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 3),
          LinearProgressIndicator(
            value: (elevationM / h).clamp(0.0, 1.0),
            minHeight: 5,
            borderRadius: BorderRadius.circular(3),
          ),
          const SizedBox(height: 6),
        ],
      ],
    );
  }

  Widget _hrBody(ColorScheme cs) {
    final pctMax = (hr != null && hr! > 0 && maxHr > 0)
        ? (hr! / maxHr * 100).round()
        : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '${hr ?? '--'} bpm ($pctMax% HRmax)',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: hrZone > 0 ? zoneColors[hrZone] : cs.onSurface,
              ),
            ),
            Text(
              hrZone > 0
                  ? '${tx('Strefa', 'Zone')} $hrZone · ${zoneNames[hrZone]}'
                  : '—',
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (var z = 1; z <= 5; z++)
              Expanded(
                child: Container(
                  margin: EdgeInsets.only(right: z < 5 ? 4 : 0),
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: BoxDecoration(
                    color: z == hrZone
                        ? zoneColors[z]
                        : zoneColors[z].withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    children: [
                      Text(
                        'Z$z',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: z == hrZone ? Colors.black : Colors.white70,
                        ),
                      ),
                      Text(
                        z == 1
                            ? '<${(maxHr * 0.6).round()}'
                            : '${(maxHr * (0.4 + z * 0.1)).round()}+',
                        style: TextStyle(
                          fontSize: 10,
                          color: z == hrZone ? Colors.black87 : Colors.white54,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class Track400View extends StatefulWidget {
  final double distanceM;
  final double speedKmh;
  final int? hr;
  final VoidCallback onExitTrack;

  const Track400View({
    super.key,
    required this.distanceM,
    required this.speedKmh,
    required this.hr,
    required this.onExitTrack,
  });

  @override
  State<Track400View> createState() => _Track400ViewState();
}

class _Track400ViewState extends State<Track400View> {
  int _lastLap = 0;
  final _geo = _TrackGeometry();

  @override
  void initState() {
    super.initState();
    _lastLap = (widget.distanceM / 400).floor();
  }

  @override
  void didUpdateWidget(covariant Track400View oldWidget) {
    super.didUpdateWidget(oldWidget);
    final currentLap = (widget.distanceM / 400).floor();
    if (currentLap > _lastLap && widget.distanceM >= 400) {
      _lastLap = currentLap;
      HapticFeedback.heavyImpact();
    } else if (widget.distanceM < 400) {
      _lastLap = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final laps = (widget.distanceM / 400).floor();
    final lapMeters = widget.distanceM % 400;
    final lapProgress = (lapMeters / 400).clamp(0.0, 1.0);
    final metersLeft = (400 - lapMeters).ceil();

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0A0D),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(Icons.stadium_outlined, size: 16, color: cs.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  tx(
                    'Tor 400 m · do końca kółka: $metersLeft m',
                    '400m Track · ${metersLeft}m to lap',
                  ),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              if (widget.hr != null && widget.hr! > 0) ...[
                const Icon(Icons.favorite, size: 13, color: Colors.redAccent),
                const SizedBox(width: 3),
                Text(
                  '${widget.hr}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
              ],
              InkWell(
                onTap: widget.onExitTrack,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.grid_view_rounded,
                        size: 14,
                        color: cs.primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        tx('Kafelki', 'Tiles'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          AspectRatio(
            aspectRatio: 2.35,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _TrackPainter(
                  progress: lapProgress,
                  accentColor: cs.primary,
                  geo: _geo,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            '$laps',
                            style: const TextStyle(
                              fontSize: 44,
                              height: 1.0,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            isEn
                                ? (laps == 1 ? 'LAP' : 'LAPS')
                                : plPlural(
                                    laps,
                                    'OKRĄŻENIE',
                                    'OKRĄŻENIA',
                                    'OKRĄŻEŃ',
                                  ),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.1,
                              color: cs.primary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${lapMeters.toStringAsFixed(0)} / 400 m',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TrackGeometry {
  static const double trackWidth = 22.0;
  static const int polylineSamples = 128;

  Size? size;
  double pad = 0;
  double startX = 0;
  double totalLen = 0;
  late RRect trackRect;
  late RRect innerLineRect;
  late RRect outerLineRect;
  late Path trackPath;
  late PathMetric metric;
  List<(Offset, Offset)> ticks = const [];

  /// Prealokowane buforowanie geometrii toru i aktywnego odcinka (zero alokacji w paint()).
  final Float32List trackPoints =
      Float32List((polylineSamples + 1) * 2);
  final Float32List activePoints =
      Float32List((polylineSamples + 1) * 2);

  Color? cachedColor;
  late Paint glowPaint;
  late Paint activePaint;
  late Paint haloPaint;
  late Paint dotPaint;

  void ensureAccent(Color accent) {
    if (cachedColor == accent) return;
    cachedColor = accent;
    glowPaint = Paint()
      ..color = accent.withValues(alpha: 0.28)
      ..style = PaintingStyle.stroke
      ..strokeWidth = trackWidth + 4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    activePaint = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = trackWidth - 4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    haloPaint = Paint()..color = accent.withValues(alpha: 0.35);
    dotPaint = Paint()..color = accent;
  }

  void ensure(Size s) {
    if (size == s) return;
    size = s;
    pad = trackWidth / 2 + 8;
    final w = s.width - pad * 2;
    final h = s.height - pad * 2;
    if (w <= 0 || h <= 0) {
      totalLen = 0;
      return;
    }

    final radius = h / 2;
    final straight = (w - h).clamp(0.0, double.infinity);
    final leftCx = pad + radius;
    final rightCx = pad + radius + straight;
    final cy = pad + radius;

    trackRect = RRect.fromLTRBR(
      pad,
      pad,
      pad + w,
      pad + h,
      Radius.circular(radius),
    );
    innerLineRect = trackRect.deflate(trackWidth / 2);
    outerLineRect = trackRect.inflate(trackWidth / 2);
    startX = leftCx + straight * 0.5;

    trackPath = Path()
      ..moveTo(startX, pad)
      ..lineTo(rightCx, pad)
      ..arcTo(
        Rect.fromCircle(center: Offset(rightCx, cy), radius: radius),
        -math.pi / 2,
        math.pi,
        false,
      )
      ..lineTo(leftCx, pad + h)
      ..arcTo(
        Rect.fromCircle(center: Offset(leftCx, cy), radius: radius),
        math.pi / 2,
        math.pi,
        false,
      )
      ..lineTo(startX, pad);

    metric = trackPath.computeMetrics().first;
    totalLen = metric.length;
    for (var i = 0; i <= polylineSamples; i++) {
      final t = metric.getTangentForOffset(totalLen * i / polylineSamples);
      trackPoints[i * 2] = t?.position.dx ?? startX;
      trackPoints[i * 2 + 1] = t?.position.dy ?? pad;
    }
    ticks = [
      for (final q in const [0.25, 0.50, 0.75])
        if (metric.getTangentForOffset(totalLen * q) case final t?)
          (
            t.position -
                Offset(-t.vector.dy, t.vector.dx) * (trackWidth * 0.45),
            t.position +
                Offset(-t.vector.dy, t.vector.dx) * (trackWidth * 0.45),
          ),
    ];
  }
}

class _TrackPainter extends CustomPainter {
  final double progress;
  final Color accentColor;
  final _TrackGeometry geo;

  _TrackPainter({
    required this.progress,
    required this.accentColor,
    required this.geo,
  });

  static final _basePaint = Paint()
    ..color = const Color(0xFF1E1F26)
    ..style = PaintingStyle.stroke
    ..strokeWidth = _TrackGeometry.trackWidth;

  static final _linePaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.14)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.0;

  static final _midLinePaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.08)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.0;

  static final _tickPaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.45)
    ..strokeWidth = 1.5;

  static final _whiteFill = Paint()..color = Colors.white;
  static final _blackFill = Paint()..color = Colors.black;

  @override
  void paint(Canvas canvas, Size size) {
    geo.ensure(size);
    if (geo.totalLen <= 0) return;
    geo.ensureAccent(accentColor);

    canvas.drawRRect(geo.trackRect, _basePaint);
    canvas.drawRRect(geo.innerLineRect, _linePaint);
    canvas.drawRRect(geo.outerLineRect, _linePaint);
    canvas.drawRRect(geo.trackRect, _midLinePaint);

    final activeLen = geo.totalLen * progress;
    if (activeLen > 0.5) {
      // Wypełniamy prealokowany Float32List bez alokacji Path / list.
      const n = _TrackGeometry.polylineSamples;
      final count = (progress * n).ceil().clamp(1, n);
      final end = count * 2;
      geo.activePoints.setRange(0, end, geo.trackPoints);
      final ex = geo.trackPoints[end - 2];
      final ey = geo.trackPoints[end - 1];
      for (var i = end; i < geo.activePoints.length; i += 2) {
        geo.activePoints[i] = ex;
        geo.activePoints[i + 1] = ey;
      }
      canvas.drawRawPoints(PointMode.polygon, geo.activePoints, geo.glowPaint);
      canvas.drawRawPoints(PointMode.polygon, geo.activePoints, geo.activePaint);
    }

    for (final (a, b) in geo.ticks) {
      canvas.drawLine(a, b, _tickPaint);
    }

    const rows = 4;
    const cols = 2;
    const cellH = _TrackGeometry.trackWidth / rows;
    const cellW = 4.0;
    final topY = geo.pad - _TrackGeometry.trackWidth / 2;
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        canvas.drawRect(
          Rect.fromLTWH(
            geo.startX - cellW + c * cellW,
            topY + r * cellH,
            cellW,
            cellH,
          ),
          (r + c).isEven ? _whiteFill : _blackFill,
        );
      }
    }

    final runnerTangent = geo.metric.getTangentForOffset(activeLen);
    if (runnerTangent != null) {
      final pos = runnerTangent.position;
      canvas.drawCircle(pos, 11, geo.haloPaint);
      canvas.drawCircle(pos, 7, _whiteFill);
      canvas.drawCircle(pos, 4.5, geo.dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _TrackPainter old) =>
      old.progress != progress ||
      old.accentColor != accentColor ||
      !identical(old.geo, geo);
}