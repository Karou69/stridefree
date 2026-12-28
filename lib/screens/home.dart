// Ekran główny: połączenie z urządzeniami, cel biegu, trening pod nadzorem AI oraz opcjonalna Liga.
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n.dart';
import '../device_manager.dart';
import '../devices.dart';
import '../models.dart';
import '../native_core.dart';
import '../ranking.dart';
import '../state.dart';
import 'scan.dart';
import 'workout.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  GoalType goalType = GoalType.none;
  final Map<GoalType, double> goalValues = {
    GoalType.time: 30,
    GoalType.distance: 5,
    GoalType.calories: 300,
  };
  RangeValues hrRange = const RangeValues(125, 145);

  // Ustawienia treningu pod nadzorem AI
  AiCoachPreset aiPreset = AiCoachPreset.endurance;
  double aiDurationMin = 30;
  bool aiUseHrLimit = true;
  double aiHrCeiling = 160;
  final _aiPromptCtrl = TextEditingController();
  final ValueNotifier<int> _goalRevision = ValueNotifier<int>(0);

  @override
  void dispose() {
    _aiPromptCtrl.dispose();
    _goalRevision.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final connected = context.select<BleDeviceManager, bool>(
      (d) => d.connected,
    );
    final workoutActive = context.select<WorkoutController, bool>(
      (w) => w.active,
    );
    final workoutSummaryPending = context.select<WorkoutController, bool>(
      (w) => w.workoutSummaryPending,
    );
    final error = context.select<BleDeviceManager, String?>((d) => d.error);
    final maxHr = context.select<SettingsStore, int>((s) => s.maxHr);
    final hasAiKey = context.select<SettingsStore, bool>(
      (s) => s.aiApiKey.trim().isNotEmpty,
    );
    final rankingEnabled = context.select<SettingsStore, bool>(
      (s) => s.rankingEnabled,
    );
    final raceDifficulty = context.select<SettingsStore, RaceDifficulty>(
      (s) => s.raceDifficulty,
    );
    final racePackSize = context.select<SettingsStore, int>(
      (s) => s.racePackSize,
    );
    final runnerName = context.select<SettingsStore, String>(
      (s) => s.runnerName,
    );
    final league = rankingEnabled
        ? context.select<HistoryStore, LeagueInfo>(
            (h) => h.leagueInfo(runnerName),
          )
        : null;
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      body: SafeArea(
        child: ValueListenableBuilder<int>(
          valueListenable: _goalRevision,
          builder: (context, _, _) => ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      'Stride',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      tx('DARMOWE', 'FREE'),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: cs.onPrimaryContainer,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (league != null)
                    Flexible(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: ActionChip(
                          visualDensity: VisualDensity.compact,
                          avatar: Text(
                            league.tierBadge,
                            style: const TextStyle(fontSize: 14),
                          ),
                          label: Text(
                            '#${league.rankInLeague}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => LeaderboardScreen(
                                sessions: context.read<HistoryStore>().sessions,
                                userName: runnerName,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              const _WeeklyGoalCard(),
              const SizedBox(height: 12),
              const _DeviceCard(),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(error, style: TextStyle(color: cs.error)),
                ),
              const SizedBox(height: 20),
              Text(
                tx('Szybki start', 'Quick start'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (type, label, icon) in [
                    (GoalType.none, tx('Wolny', 'Free'), Icons.directions_run),
                    (GoalType.time, tx('Czas', 'Time'), Icons.timer_outlined),
                    (
                      GoalType.distance,
                      tx('Dystans', 'Distance'),
                      Icons.straighten,
                    ),
                    (
                      GoalType.calories,
                      'Kcal',
                      Icons.local_fire_department_outlined,
                    ),
                    (
                      GoalType.hrZone,
                      tx('Okno tętna', 'HR Zone'),
                      Icons.favorite_border,
                    ),
                    (
                      GoalType.aiCoach,
                      tx('Trener AI', 'AI Coach'),
                      Icons.auto_awesome,
                    ),
                  ])
                    ChoiceChip(
                      avatar: Icon(icon, size: 16),
                      label: Text(label),
                      selected: goalType == type,
                      onSelected: (_) {
                        goalType = type;
                        _goalRevision.value++;
                      },
                    ),
                ],
              ),
              if (goalType == GoalType.hrZone) ...[
                const SizedBox(height: 12),
                _HrZonePicker(
                  range: hrRange,
                  maxHr: maxHr,
                  onChanged: (r) {
                    hrRange = r;
                    _goalRevision.value++;
                  },
                ),
              ] else if (goalType == GoalType.aiCoach) ...[
                const SizedBox(height: 12),
                _AiCoachSetupCard(
                  preset: aiPreset,
                  durationMin: aiDurationMin,
                  useHrLimit: aiUseHrLimit,
                  hrCeiling: aiHrCeiling,
                  maxHr: maxHr,
                  hasApiKey: hasAiKey,
                  promptCtrl: _aiPromptCtrl,
                  onPresetChanged: (p) {
                    aiPreset = p;
                    _goalRevision.value++;
                  },
                  onDurationChanged: (d) {
                    aiDurationMin = d;
                    _goalRevision.value++;
                  },
                  onUseHrChanged: (v) {
                    aiUseHrLimit = v;
                    _goalRevision.value++;
                  },
                  onHrCeilingChanged: (v) {
                    aiHrCeiling = v;
                    _goalRevision.value++;
                  },
                ),
              ] else if (goalType != GoalType.none) ...[
                const SizedBox(height: 12),
                _GoalSlider(
                  type: goalType,
                  value: goalValues[goalType]!,
                  onChanged: (v) {
                    goalValues[goalType] = v;
                    _goalRevision.value++;
                  },
                ),
              ],
              if (rankingEnabled) ...[
                const SizedBox(height: 12),
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _pickDifficulty(context, raceDifficulty),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: cs.surfaceContainerHighest),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.emoji_events, size: 16, color: cs.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tx(
                              'Wyścig na żywo: $racePackSize biegaczy · ${raceDifficultyLabel(raceDifficulty)}',
                              'Live race: $racePackSize runners · ${raceDifficultyLabel(raceDifficulty)}',
                            ),
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                        Text(
                          tx('Zmień', 'Change'),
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
              const SizedBox(height: 16),
              if (workoutSummaryPending) ...[
                SizedBox(
                  height: 56,
                  child: FilledButton.tonalIcon(
                    icon: const Icon(Icons.summarize_rounded),
                    label: Text(
                      tx(
                        'Zobacz podsumowanie treningu',
                        'View workout summary',
                      ),
                    ),
                    onPressed: () => openPendingWorkoutSummary(context),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              SizedBox(
                height: 64,
                child: FilledButton.icon(
                  icon: Icon(
                    workoutActive
                        ? Icons.keyboard_arrow_up_rounded
                        : goalType == GoalType.aiCoach
                        ? Icons.auto_awesome
                        : Icons.play_arrow_rounded,
                    size: 30,
                  ),
                  label: Text(
                    workoutActive
                        ? tx('Wróć do treningu', 'Back to workout')
                        : connected
                        ? (goalType == GoalType.aiCoach
                              ? tx('Start z Trenerem AI', 'Start with AI Coach')
                              : tx('Start', 'Start'))
                        : tx(
                            'Najpierw połącz bieżnię',
                            'Connect a treadmill first',
                          ),
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onPressed: workoutActive
                      ? () => openWorkoutScreen(context)
                      : connected
                      ? () {
                          final safeCeiling = aiHrCeiling
                              .clamp(110.0, maxHr.toDouble())
                              .roundToDouble();
                          startWorkout(
                            context,
                            goal: switch (goalType) {
                              GoalType.none => Goal.none,
                              GoalType.hrZone => Goal(
                                GoalType.hrZone,
                                hrRange.start,
                                value2: hrRange.end,
                              ),
                              GoalType.aiCoach => Goal(
                                GoalType.aiCoach,
                                aiDurationMin,
                                value2: aiUseHrLimit ? safeCeiling : null,
                                aiPreset: aiPreset,
                                aiPrompt: aiPreset == AiCoachPreset.custom
                                    ? _aiPromptCtrl.text.trim()
                                    : null,
                              ),
                              _ => Goal(goalType, goalValues[goalType]!),
                            },
                          );
                        }
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickDifficulty(
    BuildContext context,
    RaceDifficulty current,
  ) async {
    final chosen = await showModalBottomSheet<RaceDifficulty>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                tx('Poziom stawki w wyścigu na żywo', 'Live race pack level'),
                style: Theme.of(c).textTheme.titleMedium,
              ),
            ),
            for (final d in RaceDifficulty.values)
              ListTile(
                leading: Icon(
                  d == current
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: d == current ? Theme.of(c).colorScheme.primary : null,
                ),
                title: Text(raceDifficultyLabel(d)),
                onTap: () => Navigator.pop(c, d),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (chosen != null && context.mounted) {
      context.read<SettingsStore>().setRanking(difficulty: chosen);
    }
  }
}

class _AiCoachSetupCard extends StatelessWidget {
  final AiCoachPreset preset;
  final double durationMin;
  final bool useHrLimit;
  final double hrCeiling;
  final int maxHr;
  final bool hasApiKey;
  final TextEditingController promptCtrl;
  final ValueChanged<AiCoachPreset> onPresetChanged;
  final ValueChanged<double> onDurationChanged;
  final ValueChanged<bool> onUseHrChanged;
  final ValueChanged<double> onHrCeilingChanged;

  const _AiCoachSetupCard({
    required this.preset,
    required this.durationMin,
    required this.useHrLimit,
    required this.hrCeiling,
    required this.maxHr,
    required this.hasApiKey,
    required this.promptCtrl,
    required this.onPresetChanged,
    required this.onDurationChanged,
    required this.onUseHrChanged,
    required this.onHrCeilingChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ceilMax = maxHr.toDouble().clamp(140.0, 210.0);
    final safeCeil = hrCeiling.clamp(110.0, ceilMax);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome, size: 17, color: cs.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    tx(
                      'Nadzór trenera AI na żywo',
                      'Live AI Coach Supervision',
                    ),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: hasApiKey
                        ? cs.primaryContainer
                        : cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    hasApiKey
                        ? 'API + Guard'
                        : tx('Asystent offline', 'Offline coach'),
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: hasApiKey
                          ? cs.onPrimaryContainer
                          : cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final p in AiCoachPreset.values)
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(aiCoachPresetLabel(p)),
                    selected: preset == p,
                    onSelected: (_) => onPresetChanged(p),
                  ),
              ],
            ),
            if (preset == AiCoachPreset.custom) ...[
              const SizedBox(height: 8),
              TextField(
                controller: promptCtrl,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: tx('Twój cel dla trenera AI', 'Custom AI goal'),
                  hintText: tx(
                    'np. buduj tempo pod 5 km, utrzymuj kadencję',
                    'e.g. build 5K pace, steady cadence',
                  ),
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
            const SizedBox(height: 8),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(tx('Bez limitu czasu', 'No time limit')),
              value: durationMin <= 0,
              onChanged: (unlimited) => onDurationChanged(unlimited ? 0 : 30),
            ),
            if (durationMin > 0)
              Row(
                children: [
                  Text(
                    tx('Czas:', 'Duration:'),
                    style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                  ),
                  Expanded(
                    child: Slider(
                      min: 15,
                      max: 90,
                      divisions: 15,
                      value: durationMin.clamp(15, 90),
                      onChanged: onDurationChanged,
                    ),
                  ),
                  Text(
                    '${durationMin.round()} min',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                tx(
                  'Limit tętna bezpieczeństwa (${safeCeil.round()} bpm)',
                  'Safety HR ceiling (${safeCeil.round()} bpm)',
                ),
              ),
              value: useHrLimit,
              onChanged: onUseHrChanged,
            ),
            if (useHrLimit)
              Slider(
                min: 110,
                max: ceilMax,
                divisions: ((ceilMax - 110) / 5).round().clamp(1, 30),
                value: safeCeil,
                onChanged: onHrCeilingChanged,
              ),
            Text(
              hasApiKey
                  ? tx(
                      'Trener AI na żywo dobiera tempo i nachylenie co ~3 min na podstawie Twojego tętna i historii (~100 tokenów/ocena) + lokalny strażnik co 15 s.',
                      'Live AI adjusts speed & incline every ~3 min from your HR & history (~100 tokens/check) + 15s local safety guard.',
                    )
                  : tx(
                      'Brak klucza API — działa wbudowany adaptacyjny asystent (darmowy, offline). Klucz Gemini możesz dodać w Profil → Generator AI.',
                      'No API key set — built-in adaptive offline coach active. Add a Gemini key in Profile → AI Generator for cloud AI coaching.',
                    ),
              style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _HrZonePicker extends StatelessWidget {
  final RangeValues range;
  final int maxHr;
  final ValueChanged<RangeValues> onChanged;
  const _HrZonePicker({
    required this.range,
    required this.maxHr,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const minBpm = 80.0;
    final maxBpm = maxHr.toDouble().clamp(140.0, 210.0);
    final cur = RangeValues(
      range.start.clamp(minBpm, maxBpm - 10),
      range.end.clamp(minBpm + 10, maxBpm),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tx(
            'Okno tętna (auto-tempo): ${cur.start.round()}–${cur.end.round()} bpm',
            'HR window (auto-pace): ${cur.start.round()}–${cur.end.round()} bpm',
          ),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        RangeSlider(
          min: minBpm,
          max: maxBpm,
          divisions: ((maxBpm - minBpm) / 5).round(),
          values: cur,
          onChanged: onChanged,
        ),
        Wrap(
          spacing: 6,
          children: [
            for (final (label, f1, f2) in [
              (tx('Spalanie (Z2)', 'Fat burn (Z2)'), 0.60, 0.70),
              (tx('Aerobik (Z3)', 'Aerobic (Z3)'), 0.70, 0.80),
              (tx('Mocno (Z4)', 'Tempo (Z4)'), 0.80, 0.90),
            ])
              ActionChip(
                visualDensity: VisualDensity.compact,
                label: Text(label),
                onPressed: () => onChanged(
                  RangeValues(
                    (maxHr * f1).roundToDouble(),
                    (maxHr * f2).roundToDouble(),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          tx(
            'Aplikacja automatycznie dopasowuje prędkość bieżni, żeby utrzymać Twoje tętno w wybranym oknie.',
            'The app automatically adjusts speed to keep your heart rate inside the target window.',
          ),
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _WeeklyGoalCard extends StatelessWidget {
  const _WeeklyGoalCard();

  @override
  Widget build(BuildContext context) {
    final weekKm = context.select<HistoryStore, double>((history) {
      final values = history.thisWeekKm();
      var total = 0.0;
      final len = values.length;
      for (int i = 0; i < len; ++i) {
        total += values[i];
      }
      return total;
    });
    final streakDays = context.select<HistoryStore, int>(
      (history) => history.streakDays,
    );
    final weeklyGoalKm = context.select<SettingsStore, double>(
      (s) => s.weeklyGoalKm,
    );
    final cs = Theme.of(context).colorScheme;
    final pct = (weekKm / weeklyGoalKm * 100).clamp(0, 999).round();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            SizedBox(
              width: 72,
              height: 72,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CircularProgressIndicator(
                    value: (weekKm / weeklyGoalKm).clamp(0, 1),
                    strokeWidth: 8,
                    backgroundColor: cs.surfaceContainerHighest,
                    strokeCap: StrokeCap.round,
                  ),
                  Center(
                    child: Text(
                      '$pct%',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tx('Ten tydzień', 'This week'),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${weekKm.toStringAsFixed(1)} / ${weeklyGoalKm.toStringAsFixed(0)} km',
                      maxLines: 1,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        Icons.local_fire_department,
                        size: 16,
                        color: streakDays > 0
                            ? Colors.orangeAccent
                            : cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          isEn
                              ? '$streakDays-day streak'
                              : '$streakDays ${plPlural(streakDays, 'dzień', 'dni', 'dni')} serii',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GoalSlider extends StatelessWidget {
  final GoalType type;
  final double value;
  final ValueChanged<double> onChanged;
  const _GoalSlider({
    required this.type,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final (min, max, div, unit) = switch (type) {
      GoalType.time => (5.0, 120.0, 23, 'min'),
      GoalType.distance => (0.5, 42.0, 83, 'km'),
      GoalType.calories => (50.0, 1500.0, 29, 'kcal'),
      _ => (0.0, 1.0, 1, ''),
    };
    return Row(
      children: [
        Expanded(
          child: Slider(
            min: min,
            max: max,
            divisions: div,
            value: value.clamp(min, max),
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 84,
          child: Text(
            '${type == GoalType.distance ? value.toStringAsFixed(1) : value.toStringAsFixed(0)} $unit',
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

class _DeviceCard extends StatelessWidget {
  const _DeviceCard();

  @override
  Widget build(BuildContext context) {
    final dev = context.read<BleDeviceManager>();
    final t = context.select<BleDeviceManager, Treadmill?>((d) => d.treadmill);
    final busy = context.select<BleDeviceManager, bool>((d) => d.busy);
    final hrm = context.select<BleDeviceManager, HeartRateMonitor?>(
      (d) => d.hrm,
    );
    final strapHr = context.select<BleDeviceManager, int?>((d) => d.strapHr);
    final hrmBattery = context.select<BleDeviceManager, int?>(
      (d) => d.hrmBattery,
    );
    final showHr = context.select<SettingsStore, bool>((s) => s.showHeartRate);
    final workoutActive = context.select<WorkoutController, bool>(
      (w) => w.active,
    );
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: CircleAvatar(
              backgroundColor: t != null
                  ? cs.primary
                  : cs.surfaceContainerHighest,
              child: Icon(
                Icons.directions_run,
                color: t != null ? cs.onPrimary : cs.onSurfaceVariant,
              ),
            ),
            title: Text(
              t?.name ??
                  tx('Nie połączono z bieżnią', 'No treadmill connected'),
            ),
            subtitle: t == null
                ? Text(
                    tx(
                      'Obsługiwane są bieżnie z modułami FTMS lub FitShow',
                      'Treadmills with FTMS or FitShow modules are supported',
                    ),
                  )
                : ValueListenableBuilder<int>(
                    valueListenable: NativeCore.instance.slowPulse,
                    builder: (context, _, _) {
                      final speed = NativeCore.instance.telemetry.speedKmh;
                      return Text(
                        tx(
                          '${speed.toStringAsFixed(1)} km/h · '
                              'maks. ${t.maxSpeed.toStringAsFixed(0)} km/h'
                              '${t.supportsIncline ? ' · nachylenie ${t.maxIncline.toStringAsFixed(0)}%' : ''}',
                          '${speed.toStringAsFixed(1)} km/h · '
                              'max ${t.maxSpeed.toStringAsFixed(0)} km/h'
                              '${t.supportsIncline ? ' · incline ${t.maxIncline.toStringAsFixed(0)}%' : ''}',
                        ),
                      );
                    },
                  ),
            trailing: busy
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : t != null
                ? TextButton(
                    onPressed: workoutActive ? null : dev.disconnectTreadmill,
                    child: Text(tx('Rozłącz', 'Disconnect')),
                  )
                : null,
          ),
          if (t == null && !busy)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      icon: const Icon(Icons.bluetooth_searching),
                      label: Text(tx('Połącz', 'Connect')),
                      onPressed: () async {
                        final d = await showScanSheet(
                          context,
                          ScanKind.treadmill,
                        );
                        if (d != null && context.mounted) {
                          await dev.connectTreadmill(
                            d,
                            context.read<SettingsStore>(),
                          );
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.science_outlined),
                    label: const Text('Demo'),
                    onPressed: dev.connectDemo,
                  ),
                ],
              ),
            ),
          if (showHr) ...[
            const Divider(height: 1),
            ListTile(
              dense: true,
              leading: Icon(
                Icons.favorite,
                color: hrm != null ? Colors.redAccent : cs.onSurfaceVariant,
              ),
              title: Text(
                hrm?.name ??
                    tx(
                      'Czujnik tętna (opcjonalnie)',
                      'Heart-rate strap (optional)',
                    ),
              ),
              subtitle: hrm != null
                  ? Text(
                      '${strapHr ?? '--'} bpm'
                      '${hrmBattery != null ? ' · 🔋 $hrmBattery%' : ''}',
                    )
                  : null,
              trailing: hrm != null
                  ? TextButton(
                      onPressed: workoutActive ? null : dev.disconnectHrm,
                      child: Text(tx('Rozłącz', 'Disconnect')),
                    )
                  : TextButton(
                      onPressed: () async {
                        final d = await showScanSheet(
                          context,
                          ScanKind.heartRate,
                        );
                        if (d != null && context.mounted) {
                          await dev.connectHrm(d);
                        }
                      },
                      child: Text(tx('Połącz', 'Connect')),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}
