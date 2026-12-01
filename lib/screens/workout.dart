// Ekran aktywnego treningu: odliczanie, metryki na żywo, ranking po prawej w poziomie, nadzór trenera AI z czatem i sterowanie.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../ai_generator.dart';
import '../l10n.dart';
import '../models.dart';
import '../ranking.dart';
import '../state.dart';
import '../track_view.dart';
import '../widgets.dart';
import 'history.dart';

Future<void> startWorkout(
  BuildContext context, {
  WorkoutProgram? program,
  Goal goal = Goal.none,
}) async {
  final wc = context.read<WorkoutController>();
  if (!context.read<DeviceManager>().connected) {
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
  await wc.begin(program: program, goal: goal);
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => const WorkoutScreen(),
    ),
  );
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

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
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
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(wc.title, style: Theme.of(context).textTheme.titleLarge),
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
      );
    }

    final paused = state == RunState.paused;
    final btnHeight = isLandscape ? 44.0 : 56.0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmStop(context);
      },
      child: Scaffold(
        appBar: isLandscape
            ? null
            : AppBar(
                title: Text(wc.title),
                leading: IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => _confirmStop(context),
                ),
              ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, c) {
              final wide = c.maxWidth > 680;
              final liveStats = _LiveWorkoutStats(
                activeDetail: activeDetail,
                rankingMinimized: rankingMinimized,
                onOpenDetail: (d) => setState(() => activeDetail = d),
                onToggleMinimize: () =>
                    setState(() => rankingMinimized = !rankingMinimized),
              );

              Widget rightSidePanel = const _Controls();
              if (activeDetail != null) {
                rightSidePanel = _LiveMetricDetailPanel(
                  detail: activeDetail!,
                  onClose: () => setState(() => activeDetail = null),
                );
              }

              return ListView(
                padding: EdgeInsets.fromLTRB(16, isLandscape ? 8 : 0, 16, 12),
                children: [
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
                    if (activeDetail != null) rightSidePanel else liveStats,
                    const SizedBox(height: 14),
                    if (activeDetail == null) const _Controls(),
                  ],
                ],
              );
            },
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tx(
                'Bieżnia nie jest połączona. Możesz wznowić po ponownym połączeniu.',
                'Treadmill not connected. You can resume once it reconnects.',
              ),
            ),
          ),
        );
      }
    },
  );
}

class _WorkoutHeader extends StatelessWidget {
  final bool compact;
  const _WorkoutHeader({this.compact = false});

  @override
  Widget build(BuildContext context) {
    final wc = context.watch<WorkoutController>();
    final dev = context.watch<DeviceManager>();
    final cs = Theme.of(context).colorScheme;
    final seg = wc.currentSegment;
    final next = wc.nextSegment;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wc.program != null) ...[
          ProgramChart(
            program: wc.program!,
            elapsedSec: wc.elapsed,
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

  Future<void> _promptAi(BuildContext context) async {
    final ctrl = TextEditingController();
    final String? req;
    try {
      req = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tx('Powiedz coś Trenerowi AI', 'Tell AI Coach')),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: InputDecoration(
              hintText: tx(
                'np. zwolnij trochę, ciężko mi / zrób mocniejszy interwał',
                'e.g. slow down a bit, hard effort / push harder',
              ),
              border: const OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(tx('Anuluj', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, ctrl.text.trim()),
              child: Text(tx('Wyślij', 'Send')),
            ),
          ],
        ),
      );
    } finally {
      ctrl.dispose();
    }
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
                const SizedBox(width: 6),
                InkWell(
                  onTap: wc.aiCoachBusy ? null : () => _promptAi(context),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: cs.primary.withValues(alpha: 0.5),
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      tx('Napisz do AI', 'Talk to AI'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: cs.primary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _LiveMetricDetailPanel extends StatelessWidget {
  final MetricDetail detail;
  final VoidCallback onClose;

  const _LiveMetricDetailPanel({
    required this.detail,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final wc = context.watch<WorkoutController>();
    final settings = context.watch<SettingsStore>();
    return MetricDetailPanel(
      detail: detail,
      distanceM: wc.distanceM,
      speedKmh: wc.speed,
      kcal: wc.kcal,
      elapsedSec: wc.elapsed,
      steps: wc.steps.round(),
      stepsEstimated: wc.stepsEstimated,
      elevationM: wc.elevationM,
      inclinePct: wc.incline,
      hr: wc.hr,
      maxHr: settings.maxHr,
      hrZone: settings.hrZone(wc.hr),
      heightCm: settings.heightCm,
      stepGoal: settings.stepGoal,
      race: wc.race,
      onSelectStepGoal: settings.setStepGoal,
      onClose: onClose,
    );
  }
}

class _LiveWorkoutStats extends StatefulWidget {
  final MetricDetail? activeDetail;
  final bool rankingMinimized;
  final ValueChanged<MetricDetail?> onOpenDetail;
  final VoidCallback onToggleMinimize;

  const _LiveWorkoutStats({
    required this.activeDetail,
    required this.rankingMinimized,
    required this.onOpenDetail,
    required this.onToggleMinimize,
  });

  @override
  State<_LiveWorkoutStats> createState() => _LiveWorkoutStatsState();
}

class _LiveWorkoutStatsState extends State<_LiveWorkoutStats> {
  bool _showPaceHero = false;

  @override
  Widget build(BuildContext context) {
    final wc = context.watch<WorkoutController>();
    final settings = context.watch<SettingsStore>();
    final cs = Theme.of(context).colorScheme;
    final hr = wc.hr;
    final zone = settings.hrZone(hr);
    final paused = wc.state == RunState.paused;
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final remainingTotal = wc.program != null
        ? wc.program!.totalSec - wc.elapsed
        : ((wc.goal.type == GoalType.time || wc.goal.type == GoalType.aiCoach)
              ? (wc.goal.value * 60).round() - wc.elapsed
              : null);

    final targetPace = wc.targetSpeed < 0.5 ? null : 60 / wc.targetSpeed;

    return RepaintBoundary(
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _Hero(
                  label: paused ? tx('PAUZA', 'PAUSED') : tx('CZAS', 'TIME'),
                  value: fmtDuration(wc.elapsed),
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
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _showPaceHero = !_showPaceHero),
                  child: _Hero(
                    label: _showPaceHero
                        ? tx('TEMPO min/km ⇄', 'PACE min/km ⇄')
                        : tx('PRĘDKOŚĆ km/h ⇄', 'SPEED km/h ⇄'),
                    value: _showPaceHero
                        ? fmtPace(wc.paceMinPerKm)
                        : wc.speed.toStringAsFixed(1),
                    sub: _showPaceHero
                        ? tx(
                            'cel ${fmtPace(targetPace)}',
                            'target ${fmtPace(targetPace)}',
                          )
                        : tx(
                            'cel ${wc.targetSpeed.toStringAsFixed(1)}',
                            'target ${wc.targetSpeed.toStringAsFixed(1)}',
                          ),
                    color: cs.primary,
                    compact: isLandscape,
                  ),
                ),
              ),
            ],
          ),
          if (wc.race.active &&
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
          _Metrics(
            wc: wc,
            hr: hr,
            zone: zone,
            compact: isLandscape,
            onOpenDetail: widget.onOpenDetail,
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

class _Metrics extends StatelessWidget {
  final WorkoutController wc;
  final int? hr;
  final int zone;
  final bool compact;
  final ValueChanged<MetricDetail> onOpenDetail;
  const _Metrics({
    required this.wc,
    required this.hr,
    required this.zone,
    this.compact = false,
    required this.onOpenDetail,
  });

  Widget _tap(MetricDetail detail, Widget child) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => onOpenDetail(detail),
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final supportsIncline = context.select<DeviceManager, bool>(
      (d) => d.treadmill?.supportsIncline ?? false,
    );
    final tiles = [
      _tap(
        MetricDetail.track,
        MetricTile(
          label: tx('Dystans · tor', 'Distance · track'),
          value: (wc.distanceM / 1000).toStringAsFixed(2),
          unit: 'km',
          icon: Icons.stadium_outlined,
        ),
      ),
      _tap(
        MetricDetail.calories,
        MetricTile(
          label: tx('Kalorie · jedz.', 'Calories · info'),
          value: wc.kcal.toStringAsFixed(0),
          unit: 'kcal',
          icon: Icons.local_fire_department,
        ),
      ),
      _tap(
        MetricDetail.steps,
        MetricTile(
          label: tx('Kroki · cele', 'Steps · goals'),
          value: fmtSteps(wc.steps.round(), estimated: wc.stepsEstimated),
          icon: Icons.directions_walk,
        ),
      ),
      _tap(
        MetricDetail.pace,
        MetricTile(
          label: tx('Tempo · prognoza', 'Pace · splits'),
          value: fmtPace(wc.paceMinPerKm),
          unit: '/km',
          icon: Icons.speed,
        ),
      ),
      if (!wc.settings.manualInclineEnabled && supportsIncline)
        MetricTile(
          label: tx('Nachylenie', 'Incline'),
          value: wc.incline.toStringAsFixed(1),
          unit: '%',
          icon: Icons.terrain,
        ),
      if (wc.settings.showHeartRate || hr != null)
        _tap(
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
        ),
      _tap(
        MetricDetail.elevation,
        MetricTile(
          label: tx('Wznios · piętra', 'Elev. · floors'),
          value: wc.elevationM.toStringAsFixed(0),
          unit: 'm',
          icon: Icons.landscape,
        ),
      ),
    ];
    return GridView(
      gridDelegate: compact
          ? const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisExtent: 64,
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
            )
          : const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 150,
              mainAxisExtent: 80,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
            ),
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      children: tiles,
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls();

  static const _speedPresets = [3.0, 5.0, 6.5, 8.0, 10.0, 12.0];
  static const _inclinePresets = [0.0, 3.0, 6.0, 9.0, 12.0];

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
    final supportsIncline = context.select<DeviceManager, bool>(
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
              for (final sp in _speedPresets)
                ActionChip(
                  label: Text(sp.toStringAsFixed(sp % 1 == 0 ? 0 : 1)),
                  onPressed: () => wc.setSpeed(sp),
                ),
            ],
          ),
        ],
        if (manualEnabled) ...[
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
        ] else if (supportsIncline) ...[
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
                for (final inc in _inclinePresets)
                  ActionChip(
                    label: Text('${inc.toStringAsFixed(0)}%'),
                    onPressed: () => wc.setIncline(inc),
                  ),
              ],
            ),
          ],
        ],
      ],
    );
  }
}