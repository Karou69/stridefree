// Ekran aktywnego treningu: odliczanie, metryki na żywo, ranking po prawej w poziomie, nadzór trenera AI z czatem i sterowanie.
import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';

import '../ai_generator.dart';
import '../device_manager.dart';
import '../l10n.dart';
import '../models.dart';
import '../native_core.dart';
import '../ranking.dart';
import '../state.dart';
import '../track_view.dart';
import '../widgets.dart';
import 'history.dart';

/// Opens the existing full-screen workout. Minimizing only pops this route;
/// [WorkoutController] keeps owning the timers, device streams and coach.
Future<void> openWorkoutScreen(BuildContext context) async {
  final wc = context.read<WorkoutController>();
  if (!wc.active || wc.workoutScreenVisible) return;
  wc.setWorkoutScreenVisible(true);
  try {
    await Navigator.of(context).push(WorkoutSlideRoute());
  } finally {
    wc.setWorkoutScreenVisible(false);
  }
}

/// Pełny ekran treningu wjeżdża z dołu, a przy minimalizacji zsuwa się w dół.
/// Jedna transformacja warstwy + RepaintBoundary: zero przebudowy sesji/UI
/// w klatkach animacji.
class WorkoutSlideRoute extends PageRoute<void> {
  WorkoutSlideRoute();

  static final Animatable<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, 1),
    end: Offset.zero,
  ).chain(CurveTween(curve: Curves.easeOutCubic));

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get opaque => false;

  @override
  bool get fullscreenDialog => true;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 320);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 300);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => const RepaintBoundary(child: WorkoutScreen());

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => SlideTransition(
    position: animation.drive(_slide),
    child: RepaintBoundary(child: child),
  );
}

Future<void> openPendingWorkoutSummary(BuildContext context) async {
  final wc = context.read<WorkoutController>();
  final session = wc.lastFinished;
  if (session == null || !wc.workoutSummaryPending) return;
  wc.clearWorkoutSummaryPending();
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => SessionDetailScreen(session: session, isSummary: true),
    ),
  );
}

Future<void> startWorkout(
  BuildContext context, {
  WorkoutProgram? program,
  Goal goal = Goal.none,
}) async {
  final wc = context.read<WorkoutController>();
  if (wc.active) {
    await openWorkoutScreen(context);
    return;
  }
  if (!context.read<BleDeviceManager>().connected) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tx(
            'Najpierw połącz bieżnię (lub włącz tryb Demo).',
            'Connect to a treadmill first (or turn on Demo mode).',
          ),
        ),
      ),
    );
    return;
  }
  final started = await wc.begin(program: program, goal: goal);
  if (!context.mounted) return;
  if (!started) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tx(
            'Nie udało się uruchomić bieżni. Sprawdź połączenie i spróbuj ponownie.',
            'Could not start the treadmill. Check the connection and try again.',
          ),
        ),
      ),
    );
    return;
  }
  await openWorkoutScreen(context);
}

/// Compact workout bar shown above the root navigation while the full
/// workout screen is minimized.
class WorkoutMiniBar extends StatefulWidget {
  const WorkoutMiniBar({super.key});

  @override
  State<WorkoutMiniBar> createState() => _WorkoutMiniBarState();
}

class _WorkoutMiniBarState extends State<WorkoutMiniBar>
    with SingleTickerProviderStateMixin {
  static final Animatable<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, 1),
    end: Offset.zero,
  ).chain(CurveTween(curve: Curves.easeOutCubic));

  late final AnimationController _controller;
  late final Animation<Offset> _position;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    _position = _controller.drive(_slide);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else if (_controller.status == AnimationStatus.dismissed) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = context.select<WorkoutController, (RunState, String)>(
      (w) => (w.state, w.title),
    );
    final (state, title) = snapshot;
    if (state == RunState.idle) return const SizedBox.shrink();

    final wc = context.read<WorkoutController>();
    final cs = Theme.of(context).colorScheme;
    final paused = state == RunState.paused;
    final countdown = state == RunState.countdown;

    return ClipRect(
      child: SlideTransition(
        position: _position,
        child: RepaintBoundary(
          child: Material(
            color: cs.surfaceContainerHigh,
            child: InkWell(
              onTap: () => openWorkoutScreen(context),
              child: SafeArea(
                top: false,
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                  child: Row(
                    children: [
                      Icon(
                        paused
                            ? Icons.pause_circle_filled_rounded
                            : Icons.directions_run_rounded,
                        color: cs.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            ValueListenableBuilder<int>(
                              valueListenable: NativeCore.instance.slowPulse,
                              builder: (context, _, _) {
                                final speed = wc.speed;
                                final hr = wc.hr;
                                return Text(
                                  countdown
                                      ? tx(
                                          'Start za ${wc.countdown} s',
                                          'Starting in ${wc.countdown} s',
                                        )
                                      : '${fmtDuration(wc.elapsed)} · '
                                            '${(wc.distanceM / 1000).toStringAsFixed(2)} km · '
                                            '${speed.toStringAsFixed(1)} km/h'
                                            '${hr == null ? '' : ' · $hr bpm'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: paused
                            ? tx('Wznów', 'Resume')
                            : tx('Pauza', 'Pause'),
                        onPressed: countdown
                            ? null
                            : () async {
                                final ok = await wc.togglePause();
                                if (!ok && context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        tx(
                                          'Nie udało się wykonać polecenia. Spróbuj ponownie.',
                                          'The command could not be completed. Please try again.',
                                        ),
                                      ),
                                    ),
                                  );
                                }
                              },
                        icon: Icon(
                          paused
                              ? Icons.play_arrow_rounded
                              : Icons.pause_rounded,
                        ),
                      ),
                      IconButton(
                        tooltip: tx('Wróć do treningu', 'Back to workout'),
                        onPressed: () => openWorkoutScreen(context),
                        icon: const Icon(Icons.keyboard_arrow_up_rounded),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class WorkoutScreen extends StatefulWidget {
  const WorkoutScreen({super.key});

  @override
  State<WorkoutScreen> createState() => _WorkoutScreenState();
}

class _WorkoutScreenState extends State<WorkoutScreen> {
  bool _leaving = false;
  MetricDetail? activeDetail;
  bool rankingMinimized = false;
  final ValueNotifier<int> _uiRevision = ValueNotifier<int>(0);

  void _update(VoidCallback update) {
    update();
    _uiRevision.value++;
  }

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _uiRevision.dispose();
    super.dispose();
  }

  void _minimize(BuildContext context) {
    final wc = context.read<WorkoutController>();
    if (!wc.active) return;
    wc.setWorkoutScreenVisible(false);
    Navigator.of(context).pop();
  }

  Future<void> _confirmStop(BuildContext context) async {
    final wc = context.read<WorkoutController>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tx('Zakończyć trening?', 'Finish workout?')),
        content: Text(
          tx(
            'Bieżnia zatrzyma się, a trening zostanie zapisany.',
            'The treadmill will stop and the workout will be saved.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tx('Kontynuuj', 'Keep going')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tx('Zakończ', 'Finish')),
          ),
        ],
      ),
    );
    if (ok == true) wc.finish();
  }

  @override
  Widget build(BuildContext context) {
    final wc = context.read<WorkoutController>();
    final state = context.select<WorkoutController, RunState>((w) => w.state);
    final cs = Theme.of(context).colorScheme;
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;

    if (state == RunState.idle) {
      if (_leaving) return const Scaffold();
      _leaving = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final s = wc.lastFinished;
        if (s != null) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (_) => SessionDetailScreen(session: s, isSummary: true),
            ),
          );
        } else {
          Navigator.of(context).maybePop();
        }
      });
      return const Scaffold();
    }

    if (state == RunState.countdown) {
      final countdown = context.select<WorkoutController, int>(
        (w) => w.countdown,
      );
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _minimize(context);
        },
        child: Scaffold(
          body: SafeArea(
            child: Stack(
              children: [
                Align(
                  alignment: Alignment.topLeft,
                  child: IconButton(
                    tooltip: tx('Minimalizuj trening', 'Minimize workout'),
                    onPressed: () => _minimize(context),
                    icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  ),
                ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        wc.title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '$countdown',
                        style: TextStyle(
                          fontSize: 160,
                          fontWeight: FontWeight.w900,
                          color: cs.primary,
                        ),
                      ),
                      TextButton(
                        onPressed: wc.finish,
                        child: Text(tx('Anuluj', 'Cancel')),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final paused = state == RunState.paused;
    final btnHeight = isLandscape ? 44.0 : 56.0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _minimize(context);
      },
      child: Scaffold(
        appBar: null,
        body: SafeArea(
          child: ValueListenableBuilder<int>(
            valueListenable: _uiRevision,
            builder: (context, _, _) => LayoutBuilder(
              builder: (context, c) {
                final wide = c.maxWidth > 680;
                final splitMetrics = wide && isLandscape;
                final liveStats = _LiveWorkoutStats(
                  activeDetail: activeDetail,
                  rankingMinimized: rankingMinimized,
                  splitMetrics: splitMetrics,
                  onOpenDetail: (d) => _update(() => activeDetail = d),
                  onToggleMinimize: () =>
                      _update(() => rankingMinimized = !rankingMinimized),
                );

                Widget rightSidePanel = const _Controls();
                if (activeDetail != null) {
                  rightSidePanel = _LiveMetricDetailPanel(
                    detail: activeDetail!,
                    onClose: () => _update(() => activeDetail = null),
                  );
                } else if (splitMetrics) {
                  rightSidePanel = Column(
                    children: [
                      const _Controls(hideManualIncline: true),
                      const SizedBox(height: 8),
                      _LiveMetricTiles(
                        secondary: true,
                        compact: true,
                        onOpenDetail: (d) => _update(() => activeDetail = d),
                      ),
                    ],
                  );
                }

                return ListView(
                  padding: EdgeInsets.fromLTRB(16, isLandscape ? 8 : 0, 16, 12),
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                        tooltip: tx('Minimalizuj trening', 'Minimize workout'),
                        onPressed: () => _minimize(context),
                        icon: const Icon(Icons.keyboard_arrow_down_rounded),
                      ),
                    ),
                    _WorkoutHeader(compact: isLandscape),
                    SizedBox(height: isLandscape ? 6 : 12),
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: liveStats),
                          const SizedBox(width: 16),
                          Expanded(child: rightSidePanel),
                        ],
                      )
                    else ...[
                      liveStats,
                      const SizedBox(height: 14),
                      const _Controls(),
                      if (activeDetail != null) ...[
                        const SizedBox(height: 12),
                        rightSidePanel,
                      ],
                    ],
                  ],
                );
              },
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Container(
            padding: EdgeInsets.fromLTRB(16, 6, 16, isLandscape ? 8 : 12),
            decoration: const BoxDecoration(
              border: Border(
                top: BorderSide(color: Color(0xFF1A1A1A), width: 1),
              ),
            ),
            child: Row(
              mainAxisAlignment: isLandscape
                  ? MainAxisAlignment.end
                  : MainAxisAlignment.spaceBetween,
              children: [
                if (isLandscape)
                  SizedBox(
                    width: 180,
                    height: btnHeight,
                    child: _pauseBtn(context, wc, cs, paused, isLandscape),
                  )
                else
                  Expanded(
                    child: SizedBox(
                      height: btnHeight,
                      child: _pauseBtn(context, wc, cs, paused, isLandscape),
                    ),
                  ),
                const SizedBox(width: 12),
                SizedBox(
                  width: isLandscape ? 160 : null,
                  height: btnHeight,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: cs.errorContainer,
                      foregroundColor: cs.onErrorContainer,
                    ),
                    icon: Icon(Icons.stop_rounded, size: isLandscape ? 22 : 28),
                    label: Text(
                      tx('Zakończ', 'Finish'),
                      style: TextStyle(fontSize: isLandscape ? 15 : 17),
                    ),
                    onPressed: () => _confirmStop(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pauseBtn(
    BuildContext context,
    WorkoutController wc,
    ColorScheme cs,
    bool paused,
    bool isLandscape,
  ) => FilledButton.icon(
    style: FilledButton.styleFrom(
      backgroundColor: paused ? cs.primary : cs.secondaryContainer,
      foregroundColor: paused ? cs.onPrimary : cs.onSecondaryContainer,
    ),
    icon: Icon(
      paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
      size: isLandscape ? 22 : 28,
    ),
    label: Text(
      paused ? tx('Wznów', 'Resume') : tx('Pauza', 'Pause'),
      style: TextStyle(fontSize: isLandscape ? 15 : 17),
    ),
    onPressed: () async {
      final ok = await wc.togglePause();
      if (!ok && context.mounted) {
        final dev = context.read<BleDeviceManager>();
        final message = !dev.connected
            ? tx(
                'Bieżnia nie jest połączona. Możesz wznowić po ponownym połączeniu.',
                'Treadmill not connected. You can resume once it reconnects.',
              )
            : wc.pausedBySafetyKey
            ? tx(
                'Klucz bezpieczeństwa zatrzymał bieżnię. Włóż klucz i naciśnij Start.',
                'The safety key stopped the treadmill. Reinsert it and press Start.',
              )
            : tx(
                'Nie udało się wykonać polecenia. Spróbuj ponownie.',
                'The command could not be completed. Please try again.',
              );
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    },
  );
}

class _WorkoutHeader extends StatelessWidget {
  final bool compact;
  const _WorkoutHeader({this.compact = false});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: NativeCore.instance.slowPulse,
      builder: (context, _, _) => _buildHeader(context),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final wc = context.read<WorkoutController>();
    final dev = context.read<BleDeviceManager>();
    final cs = Theme.of(context).colorScheme;
    final seg = wc.currentSegment;
    final next = wc.nextSegment;
    final t = NativeCore.instance.telemetry;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wc.program != null) ...[
          ProgramChart(
            program: wc.program!,
            elapsedSec: t.elapsed.round(),
            height: compact ? 32 : 56,
          ),
          SizedBox(height: compact ? 4 : 8),
          if (seg != null)
            Row(
              children: [
                Text(
                  tx(
                    'Etap ${wc.segmentIndex + 1}/${wc.program!.segments.length}',
                    'Segment ${wc.segmentIndex + 1}/${wc.program!.segments.length}',
                  ),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                const Spacer(),
                Text(
                  next != null
                      ? tx(
                          'Następnie: ${next.speed.toStringAsFixed(1)} km/h${next.incline > 0 ? ' · ${next.incline.toStringAsFixed(0)}%' : ''} — ${fmtDuration(wc.segmentRemaining)}',
                          'Next: ${next.speed.toStringAsFixed(1)} km/h${next.incline > 0 ? ' · ${next.incline.toStringAsFixed(0)}%' : ''} — ${fmtDuration(wc.segmentRemaining)}',
                        )
                      : tx(
                          'Ostatni etap — ${fmtDuration(wc.segmentRemaining)}',
                          'Last segment — ${fmtDuration(wc.segmentRemaining)}',
                        ),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: wc.segmentRemaining <= 5
                        ? cs.tertiary
                        : cs.onSurface,
                  ),
                ),
              ],
            ),
        ] else if (wc.isAiSupervised) ...[
          _AiCoachLiveBanner(wc: wc, compact: compact),
        ] else if (wc.goal.type == GoalType.hrZone) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: cs.surfaceContainerHighest),
            ),
            child: Row(
              children: [
                const Icon(Icons.favorite, size: 15, color: Colors.redAccent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    tx(
                      'Okno tętna: ${wc.goal.label} · Auto-tempo aktywne',
                      'HR window: ${wc.goal.label} · Auto-pace active',
                    ),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '${wc.hr ?? '--'} bpm',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: cs.primary,
                  ),
                ),
              ],
            ),
          ),
        ] else if (wc.progress != null) ...[
          LinearProgressIndicator(
            value: wc.progress,
            minHeight: compact ? 6 : 10,
            borderRadius: BorderRadius.circular(5),
          ),
          const SizedBox(height: 4),
          Text(
            tx(
              'Cel: ${wc.goal.label} — ${(wc.progress! * 100).round()}%',
              'Goal: ${wc.goal.label} — ${(wc.progress! * 100).round()}%',
            ),
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ],
        if (wc.pausedBySafetyKey)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cs.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: cs.onErrorContainer),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tx(
                      'Zatrzymano kluczem bezpieczeństwa. Po włożeniu klucza naciśnij Start na bieżni lub „Wznów”.',
                      'Stopped by safety key. Reinsert key and tap Start on treadmill or "Resume".',
                    ),
                    style: TextStyle(color: cs.onErrorContainer),
                  ),
                ),
              ],
            ),
          )
        else if (wc.pausedByHardware)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cs.tertiaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.pan_tool_rounded, color: cs.onTertiaryContainer),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tx(
                      'Bieżnia zapauzowana z panelu (PAU). Naciśnij Kontynuuj na bieżni lub „Wznów” w aplikacji.',
                      'Treadmill paused from panel (PAU). Tap Continue on treadmill or "Resume" in the app.',
                    ),
                    style: TextStyle(color: cs.onTertiaryContainer),
                  ),
                ),
              ],
            ),
          ),
        if (wc.pausedByDisconnect || dev.reconnecting)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cs.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  dev.reconnecting
                      ? Icons.bluetooth_searching
                      : Icons.bluetooth_disabled,
                  color: cs.onErrorContainer,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    dev.reconnecting
                        ? tx(
                            'Utracono połączenie z bieżnią. Trening wstrzymany i zapisany; ponowne łączenie…',
                            'Treadmill connection lost. Workout paused and saved; reconnecting…',
                          )
                        : dev.connected
                        ? tx(
                            'Połączenie przywrócone. Naciśnij „Wznów”, aby kontynuować.',
                            'Connection restored. Tap "Resume" to continue.',
                          )
                        : tx(
                            'Nie udało się ponownie połączyć z bieżnią. Trening został zachowany; naciśnij „Zakończ”, aby go zapisać.',
                            'Could not reconnect to the treadmill. Your workout is kept; tap "Finish" to save it.',
                          ),
                    style: TextStyle(color: cs.onErrorContainer),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _AiCoachLiveBanner extends StatelessWidget {
  final WorkoutController wc;
  final bool compact;
  const _AiCoachLiveBanner({required this.wc, required this.compact});

  Future<void> _promptAi(
    BuildContext context, {
    bool startVoiceRecording = false,
  }) async {
    final req = await showDialog<String>(
      context: context,
      builder: (_) =>
          _AiCoachPromptDialog(startVoiceRecording: startVoiceRecording),
    );
    if (req != null && req.isNotEmpty && context.mounted) {
      await context.read<WorkoutController>().sendAiCoachMessage(req);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final modeColor = switch (wc.aiCoachMode) {
      'push' => Colors.orangeAccent,
      'recover' || 'cooldown' => Colors.tealAccent,
      'warmup' => Colors.lightBlueAccent,
      _ => cs.primary,
    };

    return Container(
      padding: EdgeInsets.all(compact ? 8 : 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: modeColor.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome, size: 15, color: modeColor),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: modeColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  aiCoachModeLabel(wc.aiCoachMode),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: modeColor,
                  ),
                ),
              ),
              if (wc.aiCoachOffline) ...[
                const SizedBox(width: 6),
                Text(
                  tx('offline', 'offline'),
                  style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
                ),
              ],
              const Spacer(),
              if (wc.aiCoachBusy)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Text(
                  tx(
                    'ocena za ${fmtDuration(wc.aiNextCheckInSec)}',
                    'next ${fmtDuration(wc.aiNextCheckInSec)}',
                  ),
                  style: TextStyle(
                    fontSize: 11,
                    color: cs.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            wc.aiCoachMessage,
            style: TextStyle(
              fontSize: compact ? 12 : 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (!compact) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: LinearProgressIndicator(
                    value: wc.progress ?? 0,
                    minHeight: 5,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: wc.toggleAiCoachAuto,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: wc.aiCoachAuto
                          ? cs.primaryContainer
                          : cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      wc.aiCoachAuto
                          ? tx('Auto-tempo', 'Auto-pace')
                          : tx('Tylko rady', 'Advice only'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: wc.aiCoachAuto
                            ? cs.onPrimaryContainer
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton.icon(
                onPressed: wc.aiCoachBusy ? null : () => _promptAi(context),
                icon: const Icon(Icons.edit_outlined, size: 17),
                label: Text(tx('Napisz do AI', 'Talk to AI')),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
              IconButton(
                onPressed: wc.aiCoachBusy
                    ? null
                    : () => _promptAi(context, startVoiceRecording: true),
                icon: const Icon(Icons.mic),
                tooltip: tx('Powiedz do AI', 'Speak to AI'),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AiCoachPromptDialog extends StatefulWidget {
  final bool startVoiceRecording;

  const _AiCoachPromptDialog({required this.startVoiceRecording});

  @override
  State<_AiCoachPromptDialog> createState() => _AiCoachPromptDialogState();
}

class _AiCoachPromptDialogState extends State<_AiCoachPromptDialog> {
  static const _maxRecordingDuration = Duration(seconds: 25);
  static const _sampleRate = 16000;

  final _controller = TextEditingController();
  final _recorder = AudioRecorder();
  BytesBuilder _pcm = BytesBuilder(copy: false);
  StreamSubscription<Uint8List>? _audioSubscription;
  Completer<void>? _streamClosed;
  Timer? _recordingTimer;
  bool _recording = false;
  bool _transcribing = false;
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);
  String? _streamError;
  String? _error;

  void _update(VoidCallback update) {
    update();
    _revision.value++;
  }

  @override
  void initState() {
    super.initState();
    if (widget.startVoiceRecording) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_startRecording());
      });
    }
  }

  Future<void> _startRecording() async {
    if (_recording || _transcribing) return;
    final settings = context.read<SettingsStore>();
    if (settings.aiApiKey.trim().isEmpty) {
      _update(() {
        _error = tx(
          'Dodaj klucz API w Profil → Generator AI, aby użyć transkrypcji AI.',
          'Add an API key in Profile → AI Generator to use AI transcription.',
        );
      });
      return;
    }

    _update(() => _error = null);
    try {
      if (!await _recorder.hasPermission()) {
        throw StateError(
          tx(
            'Brak zgody na użycie mikrofonu.',
            'Microphone permission was not granted.',
          ),
        );
      }
      if (!mounted) return;

      _pcm = BytesBuilder(copy: false);
      _streamError = null;
      _streamClosed = Completer<void>();
      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: _sampleRate,
          numChannels: 1,
          autoGain: true,
          echoCancel: true,
          noiseSuppress: true,
        ),
      );
      _audioSubscription = stream.listen(
        _pcm.add,
        onError: (Object error, StackTrace stackTrace) {
          _streamError = error.toString();
          final closed = _streamClosed;
          if (closed != null && !closed.isCompleted) closed.complete();
        },
        onDone: () {
          final closed = _streamClosed;
          if (closed != null && !closed.isCompleted) closed.complete();
        },
      );
      if (!mounted) {
        await _recorder.cancel();
        return;
      }
      _update(() => _recording = true);
      _recordingTimer = Timer(
        _maxRecordingDuration,
        () => unawaited(_transcribeRecording()),
      );
    } catch (error) {
      if (mounted) {
        _update(() {
          _recording = false;
          _error = tx(
            'Nie udało się rozpocząć nagrywania: $error',
            'Could not start recording: $error',
          );
        });
      }
    }
  }

  Future<void> _transcribeRecording() async {
    if (!mounted || !_recording || _transcribing) return;
    _recordingTimer?.cancel();
    final settings = context.read<SettingsStore>();
    _update(() {
      _recording = false;
      _transcribing = true;
      _error = null;
    });

    try {
      await _recorder.stop();
      await _streamClosed?.future.timeout(const Duration(seconds: 3));
      if (_streamError != null) throw StateError(_streamError!);
      final pcmBytes = _pcm.takeBytes();
      final transcript = await transcribeWorkoutSpeech(
        provider: settings.aiProvider,
        apiKey: settings.aiApiKey,
        model: settings.aiModel,
        baseUrl: settings.aiBaseUrl,
        wavAudio: pcm16MonoToWav(pcmBytes, sampleRate: _sampleRate),
      );
      if (!mounted) return;
      _controller.value = TextEditingValue(
        text: transcript,
        selection: TextSelection.collapsed(offset: transcript.length),
      );
      _update(() => _transcribing = false);
    } catch (error) {
      if (mounted) {
        _update(() {
          _transcribing = false;
          _error = tx(
            'Nie udało się uzyskać transkrypcji AI: $error',
            'AI transcription failed: $error',
          );
        });
      }
    }
  }

  @override
  void dispose() {
    _recordingTimer?.cancel();
    final subscription = _audioSubscription;
    if (subscription != null) unawaited(subscription.cancel());
    unawaited(_recorder.dispose());
    _controller.dispose();
    _revision.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: _revision,
    builder: (context, _, _) => _buildDialog(context),
  );

  Widget _buildDialog(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      scrollable: true,
      title: Text(tx('Powiedz coś Trenerowi AI', 'Tell AI Coach')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _controller,
              autofocus: !widget.startVoiceRecording,
              minLines: 1,
              maxLines: 3,
              textInputAction: TextInputAction.newline,
              decoration: InputDecoration(
                hintText: tx(
                  'np. zwolnij trochę, ciężko mi / zrób mocniejszy interwał',
                  'e.g. slow down a bit, hard effort / push harder',
                ),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  onPressed: _recording
                      ? _transcribeRecording
                      : _transcribing
                      ? null
                      : _startRecording,
                  icon: _transcribing
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(_recording ? Icons.stop : Icons.mic),
                  tooltip: _recording
                      ? tx('Zakończ nagranie', 'Stop recording')
                      : tx('Nagraj wiadomość głosową', 'Record voice message'),
                ),
              ),
            ),
            if (_recording || _transcribing) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  if (_transcribing)
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    Icon(Icons.mic, size: 16, color: cs.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _recording
                          ? tx(
                              'Nagrywam — zatrzymaj, aby wysłać audio do AI. Limit 25 s.',
                              'Recording — stop to send audio to AI. 25 s limit.',
                            )
                          : tx(
                              'AI przepisuje nagranie…',
                              'AI is transcribing the recording…',
                            ),
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: cs.error, fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tx('Anuluj', 'Cancel')),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (context, value, _) => FilledButton(
            onPressed: value.text.trim().isEmpty || _recording || _transcribing
                ? null
                : () => Navigator.pop(context, value.text.trim()),
            child: Text(tx('Wyślij', 'Send')),
          ),
        ),
      ],
    );
  }
}

class _LiveMetricDetailPanel extends StatelessWidget {
  final MetricDetail detail;
  final VoidCallback onClose;

  const _LiveMetricDetailPanel({required this.detail, required this.onClose});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: NativeCore.instance.slowPulse,
      builder: (context, _, _) {
        final wc = context.read<WorkoutController>();
        final settings = context.read<SettingsStore>();
        final t = NativeCore.instance.telemetry;
        final hr = t.f[FSlot.hr] > 0 ? t.f[FSlot.hr].round() : null;
        return MetricDetailPanel(
          detail: detail,
          distanceM: t.distanceM,
          speedKmh: t.speedKmh,
          kcal: t.kcal,
          elapsedSec: t.elapsed.round(),
          steps: t.steps.round(),
          stepsEstimated: wc.stepsEstimated,
          elevationM: t.elevationM,
          inclinePct: t.inclinePct,
          hr: hr,
          maxHr: settings.maxHr,
          hrZone: t.hrZone,
          heightCm: settings.heightCm,
          stepGoal: settings.stepGoal,
          race: wc.race,
          onSelectStepGoal: settings.setStepGoal,
          onClose: onClose,
        );
      },
    );
  }
}

class _LiveWorkoutStats extends StatefulWidget {
  final MetricDetail? activeDetail;
  final bool rankingMinimized;
  final bool splitMetrics;
  final ValueChanged<MetricDetail?> onOpenDetail;
  final VoidCallback onToggleMinimize;

  const _LiveWorkoutStats({
    required this.activeDetail,
    required this.rankingMinimized,
    required this.splitMetrics,
    required this.onOpenDetail,
    required this.onToggleMinimize,
  });

  @override
  State<_LiveWorkoutStats> createState() => _LiveWorkoutStatsState();
}

class _LiveWorkoutStatsState extends State<_LiveWorkoutStats> {
  final ValueNotifier<bool> _showPaceHero = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _showPaceHero.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final core = NativeCore.instance;
    final t = core.telemetry;
    final wc = context.read<WorkoutController>();
    final cs = Theme.of(context).colorScheme;
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final remainingBase = wc.program != null
        ? wc.program!.totalSec
        : ((wc.goal.type == GoalType.time || wc.goal.type == GoalType.aiCoach)
              ? (wc.goal.value * 60).round()
              : null);

    return RepaintBoundary(
      child: Column(
        children: [
          // Krytyczne Hero: bezpośredni odczyt FFI, odświeżany wyłącznie przy rewizji.
          ValueListenableBuilder<int>(
            valueListenable: core.pulse,
            builder: (context, _, _) {
              final paused = (t.flags & RunFlags.paused) != 0;
              final elapsed = t.elapsed.round();
              final remainingTotal = remainingBase != null
                  ? remainingBase - elapsed
                  : null;
              final targetSpeed = t.f[FSlot.targetSpeed];
              final targetPace = targetSpeed < 0.5 ? null : 60 / targetSpeed;
              return Row(
                children: [
                  Expanded(
                    child: _Hero(
                      label: paused
                          ? tx('PAUZA', 'PAUSED')
                          : tx('CZAS', 'TIME'),
                      value: fmtDuration(elapsed),
                      sub: remainingTotal != null
                          ? tx(
                              'zostało ${fmtDuration(remainingTotal.clamp(0, 99999))}',
                              '${fmtDuration(remainingTotal.clamp(0, 99999))} left',
                            )
                          : null,
                      color: paused ? cs.tertiary : null,
                      compact: isLandscape,
                    ),
                  ),
                  Expanded(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _showPaceHero,
                      builder: (context, showPace, _) => GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _showPaceHero.value = !showPace,
                        child: _Hero(
                          label: showPace
                              ? tx('TEMPO min/km ⇄', 'PACE min/km ⇄')
                              : tx('PRĘDKOŚĆ km/h ⇄', 'SPEED km/h ⇄'),
                          value: showPace
                              ? fmtPace(t.f[FSlot.pace])
                              : t.speedKmh.toStringAsFixed(1),
                          sub: showPace
                              ? tx(
                                  'cel ${fmtPace(targetPace)}',
                                  'target ${fmtPace(targetPace)}',
                                )
                              : tx(
                                  'cel ${targetSpeed.toStringAsFixed(1)}',
                                  'target ${targetSpeed.toStringAsFixed(1)}',
                                ),
                          color: cs.primary,
                          compact: isLandscape,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          if ((t.flags & RunFlags.raceActive) != 0 &&
              widget.activeDetail != MetricDetail.ranking) ...[
            SizedBox(height: isLandscape ? 4 : 8),
            LiveRankingBar(
              race: wc.race,
              minimized: widget.rankingMinimized,
              onTap: () => widget.onOpenDetail(MetricDetail.ranking),
              onToggleMinimize: widget.onToggleMinimize,
            ),
          ],
          SizedBox(height: isLandscape ? 6 : 10),
          // Statystyki tekstowe / kafelki: adaptacyjnie 1-2 Hz.
          ValueListenableBuilder<int>(
            valueListenable: core.slowPulse,
            builder: (context, _, _) => RepaintBoundary(
              child: _LiveMetricTiles(
                secondary: false,
                firstRowOnly: widget.splitMetrics,
                compact: isLandscape,
                onOpenDetail: widget.onOpenDetail,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  final String label, value;
  final String? sub;
  final Color? color;
  final bool compact;
  const _Hero({
    required this.label,
    required this.value,
    this.sub,
    this.color,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        Text(
          label,
          style: TextStyle(
            letterSpacing: 1.5,
            fontSize: compact ? 11 : 12,
            fontWeight: FontWeight.w700,
            color: color ?? cs.onSurfaceVariant,
          ),
        ),
        FittedBox(
          child: Text(
            value,
            style: TextStyle(
              fontSize: compact ? 48 : 64,
              height: 1.05,
              fontWeight: FontWeight.w800,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        if (sub != null)
          Text(
            sub!,
            style: TextStyle(
              fontSize: compact ? 11.5 : 13,
              color: cs.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}

class _LiveMetricTiles extends StatelessWidget {
  final bool secondary;
  final bool firstRowOnly;
  final bool compact;
  final ValueChanged<MetricDetail> onOpenDetail;

  const _LiveMetricTiles({
    this.secondary = false,
    this.firstRowOnly = false,
    this.compact = false,
    required this.onOpenDetail,
  });

  @override
  Widget build(BuildContext context) {
    final wc = context.read<WorkoutController>();
    final t = NativeCore.instance.telemetry;
    final hrRaw = t.f[FSlot.hr];
    final hr = hrRaw > 0 ? hrRaw.round() : null;
    return _Metrics(
      wc: wc,
      t: t,
      hr: hr,
      zone: t.i[ISlot.hrZone],
      compact: compact,
      secondary: secondary,
      firstRowOnly: firstRowOnly,
      onOpenDetail: onOpenDetail,
    );
  }
}

class _Metrics extends StatelessWidget {
  final WorkoutController wc;
  final SharedTelemetry t;
  final int? hr;
  final int zone;
  final bool compact;
  final bool secondary;
  final bool firstRowOnly;
  final ValueChanged<MetricDetail> onOpenDetail;
  const _Metrics({
    required this.wc,
    required this.t,
    required this.hr,
    required this.zone,
    this.compact = false,
    this.secondary = false,
    this.firstRowOnly = false,
    required this.onOpenDetail,
  });

  Widget _tap(MetricDetail detail, Widget child) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => onOpenDetail(detail),
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final supportsIncline = context.select<BleDeviceManager, bool>(
      (d) => d.treadmill?.supportsIncline ?? false,
    );
    final showHeartRate = wc.settings.showHeartRate || hr != null;
    final caloriesTile = _tap(
      MetricDetail.calories,
      MetricTile(
        label: tx('Kalorie · jedz.', 'Calories · info'),
        value: t.kcal.toStringAsFixed(0),
        unit: 'kcal',
        icon: Icons.local_fire_department,
      ),
    );
    final heartRateTile = _tap(
      MetricDetail.heartRate,
      MetricTile(
        label: zone > 0
            ? tx('Tętno · ${zoneNames[zone]}', 'HR · ${zoneNames[zone]}')
            : tx('Tętno · strefy', 'HR · zones'),
        value: hr?.toString() ?? '--',
        unit: 'bpm',
        icon: Icons.favorite,
        color: zone > 0 ? zoneColors[zone] : null,
      ),
    );
    final tiles = [
      _tap(
        MetricDetail.track,
        MetricTile(
          label: tx('Dystans · tor', 'Distance · track'),
          value: (t.distanceM / 1000).toStringAsFixed(2),
          unit: 'km',
          icon: Icons.stadium_outlined,
        ),
      ),
      if (showHeartRate) heartRateTile else caloriesTile,
      _tap(
        MetricDetail.steps,
        MetricTile(
          label: tx('Kroki · cele', 'Steps · goals'),
          value: fmtSteps(t.steps.round(), estimated: wc.stepsEstimated),
          icon: Icons.directions_walk,
        ),
      ),
      _tap(
        MetricDetail.pace,
        MetricTile(
          label: tx('Tempo · prognoza', 'Pace · splits'),
          value: fmtPace(t.paceMinPerKm),
          unit: '/km',
          icon: Icons.speed,
        ),
      ),
      if (!wc.settings.manualInclineEnabled && supportsIncline)
        MetricTile(
          label: tx('Nachylenie', 'Incline'),
          value: t.inclinePct.toStringAsFixed(1),
          unit: '%',
          icon: Icons.terrain,
        ),
      if (showHeartRate) caloriesTile,
      _tap(
        MetricDetail.elevation,
        MetricTile(
          label: tx('Wznios · piętra', 'Elev. · floors'),
          value: t.elevationM.toStringAsFixed(0),
          unit: 'm',
          icon: Icons.landscape,
        ),
      ),
    ];
    final visibleTiles = <Widget>[];
    final tileCount = tiles.length;
    for (int i = 0; i < tileCount; ++i) {
      if ((firstRowOnly && i < 3) ||
          (!firstRowOnly && (!secondary || i >= 3))) {
        visibleTiles.add(tiles[i]);
      }
    }
    // Ręczna geometria zamiast GridView: brak viewportu/slivera przy każdym
    // slowPulse, ta sama szerokość/wysokość kafelków co poprzedni delegate.
    return LayoutBuilder(
      builder: (context, constraints) {
        final spacing = compact ? 6.0 : 8.0;
        final height = compact ? 64.0 : 80.0;
        final width = constraints.maxWidth;
        final columns = compact
            ? 3
            : (width / (150 + spacing)).ceil().clamp(1, 8);
        final tileWidth = (width - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final tile in visibleTiles)
              SizedBox(width: tileWidth, height: height, child: tile),
          ],
        );
      },
    );
  }
}

class _Controls extends StatelessWidget {
  final bool hideManualIncline;
  const _Controls({this.hideManualIncline = false});

  static const _speedPresets = [3.0, 5.0, 6.5, 8.0, 10.0, 12.0];
  static const _speedPresetLabels = ['3', '5', '6.5', '8', '10', '12'];
  static const _inclinePresets = [0.0, 3.0, 6.0, 9.0, 12.0];
  static const _inclinePresetLabels = ['0%', '3%', '6%', '9%', '12%'];

  @override
  Widget build(BuildContext context) {
    final wc = context.read<WorkoutController>();
    final hasProgram = context.select<WorkoutController, bool>(
      (w) => w.program != null,
    );
    final targetSpeed = context.select<WorkoutController, double>(
      (w) => w.targetSpeed,
    );
    final targetIncline = context.select<WorkoutController, double>(
      (w) => w.targetIncline,
    );
    final supportsIncline = context.select<BleDeviceManager, bool>(
      (d) => d.treadmill?.supportsIncline ?? false,
    );
    final manualEnabled = context.select<SettingsStore, bool>(
      (s) => s.manualInclineEnabled,
    );
    final manualActive = context.select<SettingsStore, bool>(
      (s) => s.manualInclineActive,
    );
    final manualPct = context.select<SettingsStore, double>(
      (s) => s.manualInclinePct,
    );
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AdjustControl(
          label: tx('Prędkość (km/h)', 'Speed (km/h)'),
          value: targetSpeed.toStringAsFixed(1),
          onMinus: () => wc.nudgeSpeed(-1),
          onPlus: () => wc.nudgeSpeed(1),
        ),
        if (!(isLandscape && hasProgram)) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: [
              for (var i = 0; i < _speedPresets.length; i++)
                ActionChip(
                  label: Text(_speedPresetLabels[i]),
                  onPressed: () => wc.setSpeed(_speedPresets[i]),
                ),
            ],
          ),
        ],
        if (manualEnabled && !hideManualIncline) ...[
          SizedBox(height: isLandscape ? 8 : 12),
          Card(
            margin: EdgeInsets.zero,
            child: SwitchListTile(
              dense: isLandscape,
              secondary: const Icon(Icons.terrain),
              title: Text(
                tx(
                  'Podkładki podwyższające (${manualPct.toStringAsFixed(1)}%)',
                  'Incline risers fitted (${manualPct.toStringAsFixed(1)}%)',
                ),
              ),
              subtitle: isLandscape
                  ? null
                  : Text(
                      tx(
                        'Kalorie i wznios są obliczane dla tego nachylenia',
                        'Calories and elevation are calculated for this incline',
                      ),
                    ),
              value: manualActive,
              onChanged: (v) =>
                  context.read<SettingsStore>().setManualIncline(active: v),
            ),
          ),
        ] else if (!manualEnabled && supportsIncline) ...[
          const SizedBox(height: 12),
          AdjustControl(
            label: tx('Nachylenie (%)', 'Incline (%)'),
            value: targetIncline.toStringAsFixed(0),
            onMinus: () => wc.nudgeIncline(-1),
            onPlus: () => wc.nudgeIncline(1),
          ),
          if (!(isLandscape && hasProgram)) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              alignment: WrapAlignment.center,
              children: [
                for (var i = 0; i < _inclinePresets.length; i++)
                  ActionChip(
                    label: Text(_inclinePresetLabels[i]),
                    onPressed: () => wc.setIncline(_inclinePresets[i]),
                  ),
              ],
            ),
          ],
        ],
      ],
    );
  }
}
