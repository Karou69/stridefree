// Ekran główny: połączenie z urządzeniami, cel tygodniowy, szybki start.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n.dart';
import '../models.dart';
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

  @override
  Widget build(BuildContext context) {
    final connected = context.select<DeviceManager, bool>((d) => d.connected);
    final error = context.select<DeviceManager, String?>((d) => d.error);
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            Row(
              children: [
                Text(
                  'Stride',
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w800,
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
                    tx('WSZYSTKIE FUNKCJE DARMOWE', 'ALL FEATURES FREE'),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: cs.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // ------- Cel tygodniowy -------
            const _WeeklyGoalCard(),
            const SizedBox(height: 12),

            // ------- Urządzenia -------
            const _DeviceCard(),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(error, style: TextStyle(color: cs.error)),
              ),
            const SizedBox(height: 20),

            // ------- Szybki start -------
            Text(
              tx('Szybki start', 'Quick start'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            SegmentedButton<GoalType>(
              segments: [
                ButtonSegment(
                  value: GoalType.none,
                  label: Text(tx('Swobodny', 'Free')),
                ),
                ButtonSegment(
                  value: GoalType.time,
                  label: Text(tx('Czas', 'Time')),
                ),
                ButtonSegment(
                  value: GoalType.distance,
                  label: Text(tx('Dystans', 'Distance')),
                ),
                ButtonSegment(
                  value: GoalType.calories,
                  label: Text(tx('Kalorie', 'Calories')),
                ),
              ],
              showSelectedIcon: false,
              selected: {goalType},
              onSelectionChanged: (s) => setState(() => goalType = s.first),
            ),
            if (goalType != GoalType.none) ...[
              const SizedBox(height: 12),
              _GoalSlider(
                type: goalType,
                value: goalValues[goalType]!,
                onChanged: (v) => setState(() => goalValues[goalType] = v),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              height: 64,
              child: FilledButton.icon(
                icon: const Icon(Icons.play_arrow_rounded, size: 32),
                label: Text(
                  connected
                      ? tx('Start', 'Start')
                      : tx(
                          'Najpierw połącz bieżnię',
                          'Connect a treadmill first',
                        ),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: connected
                    ? () => startWorkout(
                        context,
                        goal: goalType == GoalType.none
                            ? Goal.none
                            : Goal(goalType, goalValues[goalType]!),
                      )
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WeeklyGoalCard extends StatelessWidget {
  const _WeeklyGoalCard();

  @override
  Widget build(BuildContext context) {
    final hist = context.watch<HistoryStore>();
    final weeklyGoalKm = context.select<SettingsStore, double>(
      (s) => s.weeklyGoalKm,
    );
    final cs = Theme.of(context).colorScheme;
    final weekKm = hist.thisWeekKm().fold(0.0, (a, b) => a + b);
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
                  Text(
                    '${weekKm.toStringAsFixed(1)} / ${weeklyGoalKm.toStringAsFixed(0)} km',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        Icons.local_fire_department,
                        size: 16,
                        color: hist.streakDays > 0
                            ? Colors.orangeAccent
                            : cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        isEn
                            ? '${hist.streakDays}-day streak'
                            : '${hist.streakDays} ${hist.streakDays == 1 ? 'dzień' : 'dni'} serii',
                        style: TextStyle(color: cs.onSurfaceVariant),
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
      GoalType.none => (0.0, 1.0, 1, ''),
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
    final dev = context.watch<DeviceManager>();
    final showHr = context.select<SettingsStore, bool>((s) => s.showHeartRate);
    final cs = Theme.of(context).colorScheme;
    final t = dev.treadmill;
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
              t?.name ?? tx('Nie połączono z bieżnią', 'No treadmill connected'),
            ),
            subtitle: Text(
              t == null
                  ? tx(
                      'Obsługiwane są bieżnie z modułami FTMS lub FitShow',
                      'Treadmills with FTMS or FitShow modules are supported',
                    )
                  : tx(
                      '${(dev.last.speedKmh ?? 0).toStringAsFixed(1)} km/h · '
                          'maks. ${t.maxSpeed.toStringAsFixed(0)} km/h'
                          '${t.supportsIncline ? ' · nachylenie ${t.maxIncline.toStringAsFixed(0)}%' : ''}',
                      '${(dev.last.speedKmh ?? 0).toStringAsFixed(1)} km/h · '
                          'max ${t.maxSpeed.toStringAsFixed(0)} km/h'
                          '${t.supportsIncline ? ' · incline ${t.maxIncline.toStringAsFixed(0)}%' : ''}',
                    ),
            ),
            trailing: dev.busy
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : t != null
                ? TextButton(
                    onPressed: dev.disconnectTreadmill,
                    child: Text(tx('Rozłącz', 'Disconnect')),
                  )
                : null,
          ),
          if (t == null && !dev.busy)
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
                color: dev.hrm != null ? Colors.redAccent : cs.onSurfaceVariant,
              ),
              title: Text(
                dev.hrm?.name ??
                    tx(
                      'Czujnik tętna (opcjonalnie)',
                      'Heart-rate strap (optional)',
                    ),
              ),
              subtitle: dev.hrm != null
                  ? Text('${dev.strapHr ?? '--'} bpm')
                  : null,
              trailing: dev.hrm != null
                  ? TextButton(
                      onPressed: dev.disconnectHrm,
                      child: Text(tx('Rozłącz', 'Disconnect')),
                    )
                  : TextButton(
                      onPressed: () async {
                        final d = await showScanSheet(
                          context,
                          ScanKind.heartRate,
                        );
                        if (d != null) await dev.connectHrm(d);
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
