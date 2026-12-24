// Wspólne komponenty interfejsu: kafelki metryk, sterowanie +/-, wykresy oraz renderer tekstu AI.
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import 'l10n.dart';
import 'models.dart';

const zoneColors = [
  Color(0xFF616161),
  Color(0xFF64B5F6),
  Color(0xFF4DB6AC),
  Color(0xFFFFD54F),
  Color(0xFFFF8A65),
  Color(0xFFE57373),
];

const List<String> _plZoneNames = [
  '—',
  'Rozgrzewka',
  'Spalanie',
  'Aerobowa',
  'Anaerobowa',
  'Maksymalna',
];

const List<String> _enZoneNames = [
  '—',
  'Warm-up',
  'Fat burn',
  'Aerobic',
  'Anaerobic',
  'Maximum',
];

List<String> get zoneNames => isEn ? _enZoneNames : _plZoneNames;

/// Czytelnie formatuje odpowiedzi trenera AI (obsługuje **pogrubienie**, *kursywę*,
/// poprawia błędne spacje wokół `* *` i zamienia znaczniki listy na estetyczne punkty).
class FormattedAiText extends StatelessWidget {
  final String text;
  const FormattedAiText(this.text, {super.key});

  static final _asteriskSpaceRegex = RegExp(r'\*\s+\*(?=[^\n*])');
  static final _boldTightRegex = RegExp(
    r'\*\*([^*]+?)\*\*(?=[\p{L}\p{N}])',
    unicode: true,
  );
  static final _punctSpaceRegex = RegExp(
    r'([.:;!?])(?=[\p{L}])',
    unicode: true,
  );
  static final _tokenRegex = RegExp(r'\*\*(.+?)\*\*|\*(.+?)\*');
  static final _bulletPrefixRegex = RegExp(r'^(?:[-•*]|\d+[.)])\s+(.*)$');
  static final _numberedPrefixRegex = RegExp(r'\d+[.)]');
  static final _wsRegex = RegExp(r'\s+');

  static String _normalize(String raw) {
    var s = raw.replaceAll('\r\n', '\n').trim();
    // Naprawia "* * tekst * *" lub "**tekst**coś" bez spacji
    s = s.replaceAll(_asteriskSpaceRegex, '**');
    s = s.replaceAllMapped(_boldTightRegex, (m) => '**${m[1]}** ');
    s = s.replaceAllMapped(_punctSpaceRegex, (m) => '${m[1]} ');
    return s;
  }

  static List<InlineSpan> _parseInline(
    String line,
    TextStyle base,
    TextStyle bold,
    TextStyle italic,
  ) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _tokenRegex.allMatches(line)) {
      if (m.start > last) {
        final plain = line.substring(last, m.start).replaceAll('*', '');
        if (plain.isNotEmpty) spans.add(TextSpan(text: plain, style: base));
      }
      if (m[1] != null) {
        spans.add(TextSpan(text: m[1]!.trim(), style: bold));
      } else if (m[2] != null) {
        spans.add(TextSpan(text: m[2]!.trim(), style: italic));
      }
      last = m.end;
    }
    if (last < line.length) {
      final tail = line.substring(last).replaceAll('*', '');
      if (tail.isNotEmpty) spans.add(TextSpan(text: tail, style: base));
    }
    if (spans.isEmpty) {
      spans.add(TextSpan(text: line.replaceAll('*', ''), style: base));
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final baseStyle = TextStyle(
      fontSize: 13.5,
      height: 1.45,
      color: cs.onSurface.withValues(alpha: 0.92),
    );
    final boldStyle = baseStyle.copyWith(
      fontWeight: FontWeight.w700,
      color: cs.onSurface,
    );
    final italicStyle = baseStyle.copyWith(fontStyle: FontStyle.italic);

    final sourceLines = _normalize(text).split('\n');
    final sourceLen = sourceLines.length;
    final lines = <String>[];
    for (int i = 0; i < sourceLen; ++i) {
      final line = sourceLines[i].trim();
      if (line.isNotEmpty) lines.add(line);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < lines.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          Builder(
            builder: (_) {
              var line = lines[i];
              String? bullet;
              final bulletMatch = _bulletPrefixRegex.firstMatch(line);
              if (bulletMatch != null) {
                bullet = line.startsWith(_numberedPrefixRegex)
                    ? line.split(_wsRegex).first
                    : '•';
                line = bulletMatch[1]!.trim();
              } else if (line.startsWith('*') && !line.startsWith('**')) {
                bullet = '•';
                line = line.substring(1).trim();
              }
              final rich = Text.rich(
                TextSpan(
                  children: _parseInline(
                    line,
                    baseStyle,
                    boldStyle,
                    italicStyle,
                  ),
                ),
              );
              if (bullet == null) return rich;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: bullet == '•' ? 14 : 22,
                    child: Text(
                      bullet,
                      style: boldStyle.copyWith(color: cs.primary),
                    ),
                  ),
                  Expanded(child: rich),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

class MetricTile extends StatelessWidget {
  final String label;
  final String value;
  final String? unit;
  final IconData icon;
  final Color? color;

  const MetricTile({
    super.key,
    required this.label,
    required this.value,
    this.unit,
    required this.icon,
    this.color,
  });

  /// Dekoracje kafelków są współdzielone poza build() — zero alokacji przy 1-2 Hz.
  static final Map<(Color, Color, double), BoxDecoration> _decorations = {};

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final borderColor = color ?? cs.surfaceContainerHighest;
    final borderWidth = color != null ? 2.0 : 1.0;
    final decoration = _decorations.putIfAbsent(
      (cs.surfaceContainerLow, borderColor, borderWidth),
      () => BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: borderWidth),
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: decoration,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: color ?? cs.onSurfaceVariant),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: value,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (unit != null)
                      TextSpan(
                        text: ' $unit',
                        style: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AdjustControl extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback onMinus;
  final VoidCallback onPlus;
  final bool compact;

  const AdjustControl({
    super.key,
    required this.label,
    required this.value,
    required this.onMinus,
    required this.onPlus,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final size = compact ? 36.0 : 56.0;
    Widget btn(IconData i, VoidCallback f) => SizedBox(
      width: size,
      height: size,
      child: IconButton.filledTonal(
        padding: EdgeInsets.zero,
        onPressed: f,
        icon: Icon(i, size: compact ? 18 : 28),
      ),
    );
    return Container(
      padding: EdgeInsets.all(compact ? 4 : 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(compact ? 12 : 20),
        border: Border.all(color: cs.surfaceContainerHighest, width: 1),
      ),
      child: Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          btn(Icons.remove, onMinus),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  value,
                  style: TextStyle(
                    fontSize: compact ? 15 : 22,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  label,
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          btn(Icons.add, onPlus),
        ],
      ),
    );
  }
}

class ProgramChart extends StatelessWidget {
  final WorkoutProgram program;
  final int? elapsedSec;
  final int? selectedIndex;
  final double height;

  const ProgramChart({
    super.key,
    required this.program,
    this.elapsedSec,
    this.selectedIndex,
    this.height = 70,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _ProgramPainter(
            program,
            elapsedSec,
            selectedIndex,
            cs.primary,
            cs.tertiary,
            cs.onSurface.withValues(alpha: 0.15),
          ),
        ),
      ),
    );
  }
}

class _ProgramPainter extends CustomPainter {
  final WorkoutProgram p;
  final int? elapsed;
  final int? selectedIndex;
  final Color active, incline, idle;

  _ProgramPainter(
    this.p,
    this.elapsed,
    this.selectedIndex,
    this.active,
    this.incline,
    this.idle,
  );

  @override
  void paint(Canvas canvas, Size size) {
    final total = p.totalSec;
    if (total <= 0 || p.segments.isEmpty) return;
    final maxS = p.maxSpeed <= 0 ? 1.0 : p.maxSpeed;
    final barPaint = Paint();
    final incPaint = Paint();

    double hFor(double spd) => size.height * (0.15 + 0.85 * spd / maxS);

    var x = 0.0, t = 0;
    var prevEndSpeed = p.segments.first.speed;

    for (var i = 0; i < p.segments.length; i++) {
      final s = p.segments[i];
      if (s.durationSec <= 0) continue;
      final w = size.width * s.durationSec / total;
      final endSpd = s.effectiveEndSpeed;

      final hEntry = hFor(i == 0 ? s.speed : prevEndSpeed);
      final hStart = hFor(s.speed);
      final hEnd = hFor(endSpd);

      final rampSec = i == 0
          ? 0.0
          : ((s.speed - prevEndSpeed).abs() / 0.6).clamp(
              0.0,
              s.durationSec * 0.45,
            );
      final rampW = w * (rampSec / s.durationSec);

      final x0 = x + 0.4;
      final x1 = x + (w - 0.8).clamp(0.5, double.infinity);
      final xRamp = (x0 + rampW).clamp(x0, x1);

      final done = elapsed != null && t + s.durationSec <= elapsed!;
      final current =
          elapsed != null && elapsed! >= t && elapsed! < t + s.durationSec;

      if (selectedIndex != null) {
        barPaint.color = i == selectedIndex
            ? active
            : active.withValues(alpha: 0.3);
      } else {
        barPaint.color = current
            ? active
            : done
            ? active.withValues(alpha: 0.45)
            : (elapsed == null ? active.withValues(alpha: 0.75) : idle);
      }

      final path = Path()
        ..moveTo(x0, size.height)
        ..lineTo(x0, size.height - hEntry)
        ..lineTo(xRamp, size.height - hStart)
        ..lineTo(x1, size.height - hEnd)
        ..lineTo(x1, size.height)
        ..close();
      canvas.drawPath(path, barPaint);

      if (s.incline > 0) {
        const ih = 3.0;
        incPaint.color = incline.withValues(
          alpha: 0.4 + 0.6 * (s.incline / 15).clamp(0, 1),
        );
        final incPath = Path()
          ..moveTo(x0, size.height - hEntry - 1)
          ..lineTo(xRamp, size.height - hStart - 1)
          ..lineTo(x1, size.height - hEnd - 1)
          ..lineTo(x1, size.height - hEnd - ih - 1)
          ..lineTo(xRamp, size.height - hStart - ih - 1)
          ..lineTo(x0, size.height - hEntry - ih - 1)
          ..close();
        canvas.drawPath(incPath, incPaint);
      }

      prevEndSpeed = endSpd;
      x += w;
      t += s.durationSec;
    }

    if (elapsed != null) {
      final ex = size.width * (elapsed! / total).clamp(0, 1);
      canvas.drawLine(
        Offset(ex, 0),
        Offset(ex, size.height),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ProgramPainter old) =>
      old.elapsed != elapsed ||
      old.selectedIndex != selectedIndex ||
      old.p != p;
}

List<FlSpot> _downsample(List<double> v, int maxPoints) {
  if (v.length <= maxPoints) {
    return [for (var i = 0; i < v.length; i++) FlSpot(i.toDouble(), v[i])];
  }
  final step = v.length / maxPoints;
  final out = <FlSpot>[];
  for (var b = 0; b < maxPoints; b++) {
    final from = (b * step).floor(),
        to = ((b + 1) * step).floor().clamp(from + 1, v.length);
    var sum = 0.0, n = 0;
    for (var i = from; i < to; i++) {
      if (v[i] > 0) {
        sum += v[i];
        n++;
      }
    }
    out.add(FlSpot((from + to - 1) / 2, n == 0 ? 0 : sum / n));
  }
  return out;
}

class SampleLineChart extends StatefulWidget {
  final List<double> values;
  final Color color;
  final String unit;
  const SampleLineChart({
    super.key,
    required this.values,
    required this.color,
    required this.unit,
  });

  @override
  State<SampleLineChart> createState() => _SampleLineChartState();
}

class _SampleLineChartState extends State<SampleLineChart> {
  late List<FlSpot> _spots;
  late double _step;
  late double _top;

  @override
  void initState() {
    super.initState();
    _recompute();
  }

  @override
  void didUpdateWidget(covariant SampleLineChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.values, widget.values) &&
        !listEquals(oldWidget.values, widget.values)) {
      _recompute();
    }
  }

  void _recompute() {
    if (widget.values.length < 2) {
      _spots = const [];
      _step = 1;
      _top = 1;
      return;
    }
    var maxY = widget.values[0];
    final valueCount = widget.values.length;
    for (int i = 1; i < valueCount; ++i) {
      if (widget.values[i] > maxY) maxY = widget.values[i];
    }
    final raw = maxY * 1.15 + 1;
    _step = _niceStep(raw / 4);
    _top = (raw / _step).ceil() * _step;
    _spots = _downsample(widget.values, 90);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (widget.values.length < 2) {
      return SizedBox(
        height: 160,
        child: Center(
          child: Text(
            tx('Za mało danych na wykres', 'Not enough data for a chart'),
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
        ),
      );
    }
    final len = widget.values.length;
    return RepaintBoundary(
      child: SizedBox(
        height: 180,
        child: LineChart(
          LineChartData(
            minY: 0,
            maxY: _top,
            gridData: FlGridData(
              drawVerticalLine: false,
              horizontalInterval: _step,
              getDrawingHorizontalLine: (_) => FlLine(
                color: cs.outlineVariant.withValues(alpha: 0.4),
                strokeWidth: 1,
              ),
            ),
            borderData: FlBorderData(show: false),
            titlesData: FlTitlesData(
              topTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
              rightTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 34,
                  interval: _step,
                  getTitlesWidget: (v, m) => Text(
                    v.toStringAsFixed(0),
                    style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
                  ),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 22,
                  interval: (len / 4).ceilToDouble().clamp(1, double.infinity),
                  getTitlesWidget: (v, m) => Text(
                    len * 5 < 180
                        ? tx('${(v * 5).round()} s', '${(v * 5).round()}s')
                        : tx(
                            '${(v * 5 / 60).round()} min',
                            '${(v * 5 / 60).round()}min',
                          ),
                    style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
                  ),
                ),
              ),
            ),
            lineTouchData: LineTouchData(
              touchTooltipData: LineTouchTooltipData(
                getTooltipItems: (spots) {
                  final len = spots.length;
                  final items = <LineTooltipItem>[];
                  for (int i = 0; i < len; ++i) {
                    final spot = spots[i];
                    items.add(
                      LineTooltipItem(
                        '${spot.y.toStringAsFixed(1)} ${widget.unit}',
                        TextStyle(
                          color: widget.color,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    );
                  }
                  return items;
                },
              ),
            ),
            lineBarsData: [
              LineChartBarData(
                spots: _spots,
                isCurved: true,
                preventCurveOverShooting: true,
                color: widget.color,
                barWidth: 2.5,
                dotData: const FlDotData(show: false),
                belowBarData: BarAreaData(
                  show: true,
                  color: widget.color.withValues(alpha: 0.15),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

double _niceStep(double x) {
  if (x <= 1) return 1;
  var mag = 1.0;
  while (mag * 10 <= x) {
    mag *= 10;
  }
  for (final m in [1, 2, 5, 10]) {
    if (m * mag >= x) return m * mag;
  }
  return 10 * mag;
}

class PeriodBarChart extends StatelessWidget {
  final List<double> values;
  final List<String> labels;
  final int highlight;
  final String Function(double) format;

  const PeriodBarChart({
    super.key,
    required this.values,
    required this.labels,
    this.highlight = -1,
    required this.format,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = values.length;
    var maxY = 0.0;
    for (int i = 0; i < n; ++i) {
      if (values[i] > maxY) maxY = values[i];
    }
    final top = maxY <= 0 ? 1.0 : maxY * 1.2;
    final every = n > 20 ? 5 : (n > 12 ? 2 : 1);
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, c) {
          final barW = ((c.maxWidth / n) * 0.6).clamp(3.0, 22.0);
          return SizedBox(
            height: 160,
            child: BarChart(
              BarChartData(
                maxY: top,
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(show: false),
                alignment: BarChartAlignment.spaceAround,
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipItem: (g, gi, rod, ri) {
                      final label = (g.x >= 0 && g.x < labels.length)
                          ? labels[g.x]
                          : '';
                      return BarTooltipItem(
                        '$label\n${format(rod.toY)}',
                        TextStyle(
                          color: cs.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      );
                    },
                  ),
                ),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  leftTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 22,
                      getTitlesWidget: (v, m) {
                        final i = v.toInt();
                        if (i < 0 || i >= n) return const SizedBox();
                        final show =
                            every == 1 ||
                            i == 0 ||
                            (i + 1) % every == 0 ||
                            i == highlight;
                        if (!show) return const SizedBox();
                        return Text(
                          labels[i],
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: i == highlight
                                ? FontWeight.w700
                                : FontWeight.w400,
                            color: i == highlight
                                ? cs.primary
                                : cs.onSurfaceVariant,
                          ),
                        );
                      },
                    ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < n; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: [
                        BarChartRodData(
                          toY: values[i],
                          width: barW,
                          color: i == highlight
                              ? cs.primary
                              : cs.primary.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(barW / 3),
                          backDrawRodData: BackgroundBarChartRodData(
                            show: true,
                            toY: top,
                            color: cs.surfaceContainerHighest,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
