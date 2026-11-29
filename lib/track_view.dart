import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'l10n.dart';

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
            child: CustomPaint(
              painter: _TrackPainter(
                progress: lapProgress,
                accentColor: cs.primary,
                speedKmh: widget.speedKmh,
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
                              : (laps == 1
                                    ? 'OKRĄŻENIE'
                                    : (laps % 10 >= 2 &&
                                          laps % 10 <= 4 &&
                                          (laps % 100 < 12 || laps % 100 > 14))
                                    ? 'OKRĄŻENIA'
                                    : 'OKRĄŻEŃ'),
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
        ],
      ),
    );
  }
}

class _TrackPainter extends CustomPainter {
  final double progress;
  final Color accentColor;
  final double speedKmh;

  _TrackPainter({
    required this.progress,
    required this.accentColor,
    required this.speedKmh,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const trackWidth = 22.0;
    final pad = trackWidth / 2 + 8;
    final w = size.width - pad * 2;
    final h = size.height - pad * 2;
    if (w <= 0 || h <= 0) return;

    final radius = h / 2;
    final straight = (w - h).clamp(0.0, double.infinity);
    final leftCx = pad + radius;
    final rightCx = pad + radius + straight;
    final cy = pad + radius;

    final trackRect = RRect.fromLTRBR(
      pad,
      pad,
      pad + w,
      pad + h,
      Radius.circular(radius),
    );

    // 1. Tło bieżni (ciemny asfalt)
    final basePaint = Paint()
      ..color = const Color(0xFF1E1F26)
      ..style = PaintingStyle.stroke
      ..strokeWidth = trackWidth;
    canvas.drawRRect(trackRect, basePaint);

    // 2. Wewnętrzna i zewnętrzna biała linia toru
    final linePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.14)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawRRect(trackRect.deflate(trackWidth / 2), linePaint);
    canvas.drawRRect(trackRect.inflate(trackWidth / 2), linePaint);

    // Środek toru
    final midLinePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawRRect(trackRect, midLinePaint);

    // 3. Budowa ścieżki zaczynającej się na górnej prostej (Start / Meta)
    final path = Path();
    final startX = leftCx + straight * 0.5;
    path.moveTo(startX, pad);
    path.lineTo(rightCx, pad);
    path.arcTo(
      Rect.fromCircle(center: Offset(rightCx, cy), radius: radius),
      -math.pi / 2,
      math.pi,
      false,
    );
    path.lineTo(leftCx, pad + h);
    path.arcTo(
      Rect.fromCircle(center: Offset(leftCx, cy), radius: radius),
      math.pi / 2,
      math.pi,
      false,
    );
    path.lineTo(startX, pad);

    // 4. Świecący ślad bieżącego okrążenia
    final metric = path.computeMetrics().first;
    final totalLen = metric.length;
    final activeLen = totalLen * progress;

    if (activeLen > 0.5) {
      final activePath = metric.extractPath(0, activeLen);
      final glowPaint = Paint()
        ..color = accentColor.withValues(alpha: 0.28)
        ..style = PaintingStyle.stroke
        ..strokeWidth = trackWidth + 4
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(activePath, glowPaint);

      final progressPaint = Paint()
        ..color = accentColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = trackWidth - 4
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(activePath, progressPaint);
    }

    // 5. Znaczniki co 100 m (25%, 50%, 75%)
    final tickPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.45)
      ..strokeWidth = 1.5;
    for (final q in [0.25, 0.50, 0.75]) {
      final tangent = metric.getTangentForOffset(totalLen * q);
      if (tangent != null) {
        final normal = Offset(-tangent.vector.dy, tangent.vector.dx);
        canvas.drawLine(
          tangent.position - normal * (trackWidth * 0.45),
          tangent.position + normal * (trackWidth * 0.45),
          tickPaint,
        );
      }
    }

    // 6. Linia Start / Meta w szachownicę na górnej prostej
    const rows = 4;
    const cols = 2;
    final cellH = trackWidth / rows;
    const cellW = 4.0;
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final isWhite = (r + c) % 2 == 0;
        canvas.drawRect(
          Rect.fromLTWH(
            startX - cellW + c * cellW,
            pad - trackWidth / 2 + r * cellH,
            cellW,
            cellH,
          ),
          Paint()..color = isWhite ? Colors.white : Colors.black,
        );
      }
    }

    // 7. Kropka biegacza na czole postępu
    final runnerTangent = metric.getTangentForOffset(activeLen);
    if (runnerTangent != null) {
      final pos = runnerTangent.position;
      canvas.drawCircle(
        pos,
        11,
        Paint()..color = accentColor.withValues(alpha: 0.35),
      );
      canvas.drawCircle(pos, 7, Paint()..color = Colors.white);
      canvas.drawCircle(pos, 4.5, Paint()..color = accentColor);
    }
  }

  @override
  bool shouldRepaint(covariant _TrackPainter old) =>
      old.progress != progress || old.accentColor != accentColor;
}
