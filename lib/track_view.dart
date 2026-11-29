import 'dart:math' as math;
import 'dart:ui' show PathMetric;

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
                                : (laps == 1
                                      ? 'OKRĄŻENIE'
                                      : (laps % 10 >= 2 &&
                                            laps % 10 <= 4 &&
                                            (laps % 100 < 12 ||
                                                laps % 100 > 14))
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
          ),
        ],
      ),
    );
  }
}

class _TrackGeometry {
  static const double trackWidth = 22.0;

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

    canvas.drawRRect(geo.trackRect, _basePaint);
    canvas.drawRRect(geo.innerLineRect, _linePaint);
    canvas.drawRRect(geo.outerLineRect, _linePaint);
    canvas.drawRRect(geo.trackRect, _midLinePaint);

    final activeLen = geo.totalLen * progress;
    if (activeLen > 0.5) {
      final activePath = geo.metric.extractPath(0, activeLen);
      canvas.drawPath(
        activePath,
        Paint()
          ..color = accentColor.withValues(alpha: 0.28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = _TrackGeometry.trackWidth + 4
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawPath(
        activePath,
        Paint()
          ..color = accentColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = _TrackGeometry.trackWidth - 4
          ..strokeCap = StrokeCap.round,
      );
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
      canvas.drawCircle(
        pos,
        11,
        Paint()..color = accentColor.withValues(alpha: 0.35),
      );
      canvas.drawCircle(pos, 7, _whiteFill);
      canvas.drawCircle(pos, 4.5, Paint()..color = accentColor);
    }
  }

  @override
  bool shouldRepaint(covariant _TrackPainter old) =>
      old.progress != progress || old.accentColor != accentColor;
}
```

---

#### 11. `lib/main.dart`

```dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n.dart';
import 'models.dart';
import 'screens/history.dart';
import 'screens/home.dart';
import 'screens/programs.dart';
import 'screens/settings.dart';
import 'state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Color(0xFF000000),
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  prefs = await SharedPreferences.getInstance();

  final settings = SettingsStore()..applyLanguage();
  final history = HistoryStore();
  final devices = DeviceManager();
  final workout = WorkoutController(devices, settings, history);

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: history),
        ChangeNotifierProvider.value(value: devices),
        ChangeNotifierProvider.value(value: workout),
        ChangeNotifierProvider(create: (_) => ProgramStore()),
      ],
      child: const StrideFreeApp(),
    ),
  );
}

class StrideFreeApp extends StatelessWidget {
  const StrideFreeApp({super.key});

  static final ThemeData _amoledTheme = _buildAmoledTheme();

  static ThemeData _buildAmoledTheme() {
    final baseScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFFB6F35C),
      brightness: Brightness.dark,
    );
    final scheme = baseScheme.copyWith(
      surface: const Color(0xFF000000),
      surfaceContainerLowest: const Color(0xFF000000),
      surfaceContainerLow: const Color(0xFF090909),
      surfaceContainer: const Color(0xFF0E0E0E),
      surfaceContainerHigh: const Color(0xFF151515),
      surfaceContainerHighest: const Color(0xFF1D1D1D),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: const Color(0xFF000000),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF000000),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: Color(0xFF000000),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xFF0E0E0E),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Color(0xFF1F1F1F), width: 1),
        ),
      ),
      cardTheme: CardThemeData(
        margin: const EdgeInsets.symmetric(vertical: 4),
        color: const Color(0xFF0B0B0B),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF1C1C1C), width: 1),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.select<SettingsStore, String>((s) => s.language);
    return MaterialApp(
      key: ValueKey(lang),
      title: 'StrideFree',
      locale: Locale(appLang.name),
      debugShowCheckedModeBanner: false,
      theme: _amoledTheme,
      darkTheme: _amoledTheme,
      themeMode: ThemeMode.dark,
      home: const RootNav(),
    );
  }
}

class RootNav extends StatefulWidget {
  const RootNav({super.key});
  @override
  State<RootNav> createState() => _RootNavState();
}

class _RootNavState extends State<RootNav> {
  static int index = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkRecovery());
  }

  Future<void> _checkRecovery() async {
    final wc = context.read<WorkoutController>();
    final s = wc.recoverable;
    if (s == null || !mounted) return;
    final save = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.restore),
        title: Text(tx('Niedokończony trening', 'Unfinished workout')),
        content: Text(
          '${tx('Aplikacja została zamknięta podczas treningu. Ostatni zapisany stan:', 'The app closed during a workout. Last saved state:')}\n\n'
          '${s.title}\n${fmtDuration(s.durationSec)} · '
          '${s.distanceKm.toStringAsFixed(2)} km · ${s.kcal.round()} kcal',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tx('Usuń', 'Delete')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tx('Zapisz w historii', 'Save to history')),
          ),
        ],
      ),
    );
    wc.resolveRecovery(save: save ?? false);
  }

  static const pages = [
    HomeScreen(),
    ProgramsScreen(),
    HistoryScreen(),
    SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: IndexedStack(index: index, children: pages),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) {
          if (i != index) setState(() => index = i);
        },
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.directions_run),
            label: tx('Bieg', 'Run'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.view_timeline),
            label: tx('Programy', 'Programs'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.insights),
            label: tx('Historia', 'History'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.person),
            label: tx('Profil', 'Profile'),
          ),
        ],
      ),
    );
  }
}
