// Historia i statystyki treningów.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n.dart';
import '../models.dart';
import '../state.dart';
import '../stats.dart';
import '../widgets.dart';
import 'import.dart';

String _plWorkoutsCount(int n) {
  if (n == 1) return '1 trening';
  final mod10 = n % 10;
  final mod100 = n % 100;
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
    return '$n treningi';
  }
  return '$n treningów';
}

String _plDaysCount(int n) => n == 1 ? '1 dzień' : '$n dni';

String fmtDate(DateTime d) {
  final month = monthShort[d.month - 1];
  return '${d.day} $month ${d.year} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String _fmtMetric(Metric m, double v) => switch (m) {
  Metric.distance => '${v.toStringAsFixed(v >= 100 ? 0 : 1)} km',
  Metric.time =>
    v >= 120
        ? '${(v / 60).toStringAsFixed(1)} ${tx('godz.', 'h')}'
        : '${v.round()} min',
  Metric.calories => '${v.round()} kcal',
  Metric.count => isEn
      ? '${v.round()} ${v.round() == 1 ? 'workout' : 'workouts'}'
      : _plWorkoutsCount(v.round()),
};

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  Period period = Period.week;
  Metric metric = Metric.distance;
  int offset = 0;

  Period? _lastPeriod;
  int? _lastOffset;
  int? _lastSessionCount;
  String? _lastFirstId;
  bool? _lastIsEn;
  PeriodStats? _cachedSt;
  PeriodStats? _cachedPrev;

  void _ensureStats(List<WorkoutSession> sessions) {
    final count = sessions.length;
    final firstId = count > 0 ? sessions.first.id : null;
    if (_cachedSt != null &&
        _lastPeriod == period &&
        _lastOffset == offset &&
        _lastSessionCount == count &&
        _lastFirstId == firstId &&
        _lastIsEn == isEn) {
      return;
    }
    _lastPeriod = period;
    _lastOffset = offset;
    _lastSessionCount = count;
    _lastFirstId = firstId;
    _lastIsEn = isEn;
    _cachedSt = computePeriod(sessions, period, offset);
    _cachedPrev = period == Period.all
        ? null
        : computePeriod(sessions, period, offset - 1);
  }

  @override
  Widget build(BuildContext context) {
    final h = context.watch<HistoryStore>();
    final cs = Theme.of(context).colorScheme;
    _ensureStats(h.sessions);
    final st = _cachedSt!;
    final prev = _cachedPrev;
    final canGoBack =
        period != Period.all &&
        h.sessions.any((s) => s.start.isBefore(st.start));
    final best = h.longestRun;

    final ongoing = offset == 0 && period != Period.all;
    final span = DateTime.now().difference(st.start);
    final before = prev == null
        ? 0.0
        : ongoing
        ? prev.totalWithin(metric, span)
        : prev.total(metric);
    final prevName = switch (period) {
      Period.week =>
        ongoing
            ? tx('tego momentu w zeszłym tygodniu', 'this point last week')
            : tx('poprzedniego tygodnia', 'the previous week'),
      Period.month =>
        ongoing
            ? tx('tego momentu w zeszłym miesiącu', 'this point last month')
            : tx('poprzedniego miesiąca', 'the previous month'),
      Period.year =>
        ongoing
            ? tx('tego momentu w zeszłym roku', 'this point last year')
            : tx('poprzedniego roku', 'the previous year'),
      Period.all => '',
    };

    Widget delta(double now) {
      if (prev == null || before <= 0) return const SizedBox();
      final pct = ((now - before) / before * 100).round();
      final up = pct >= 0;
      return Text(
        tx(
          '${up ? '▲' : '▼'} ${pct.abs()}% wzgl. $prevName',
          '${up ? '▲' : '▼'} ${pct.abs()}% vs $prevName',
        ),
        style: TextStyle(fontSize: 12, color: up ? cs.primary : cs.error),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(tx('Historia i statystyki', 'History & Statistics')),
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<Period>(
                    segments: [
                      ButtonSegment(
                        value: Period.week,
                        label: Text(tx('Tydzień', 'Week')),
                      ),
                      ButtonSegment(
                        value: Period.month,
                        label: Text(tx('Miesiąc', 'Month')),
                      ),
                      ButtonSegment(
                        value: Period.year,
                        label: Text(tx('Rok', 'Year')),
                      ),
                      ButtonSegment(
                        value: Period.all,
                        label: Text(tx('Wszystko', 'All')),
                      ),
                    ],
                    showSelectedIcon: false,
                    selected: {period},
                    onSelectionChanged: (v) => setState(() {
                      period = v.first;
                      offset = 0;
                    }),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              IconButton(
                                icon: const Icon(Icons.chevron_left),
                                onPressed: canGoBack
                                    ? () => setState(() => offset--)
                                    : null,
                              ),
                              Expanded(
                                child: Column(
                                  children: [
                                    Text(
                                      st.title,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleMedium,
                                    ),
                                    Text(
                                      _fmtMetric(metric, st.total(metric)),
                                      style: Theme.of(context)
                                          .textTheme
                                          .headlineSmall
                                          ?.copyWith(fontWeight: FontWeight.w800),
                                    ),
                                    delta(st.total(metric)),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.chevron_right),
                                onPressed: offset < 0
                                    ? () => setState(() => offset++)
                                    : null,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: PeriodBarChart(
                              values: st.values(metric),
                              labels: st.labels,
                              highlight: st.todayIndex,
                              format: (v) => _fmtMetric(metric, v),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Center(
                            child: Wrap(
                              spacing: 6,
                              children: [
                                for (final m in Metric.values)
                                  ChoiceChip(
                                    label: Text(switch (m) {
                                      Metric.distance => tx(
                                        'Dystans',
                                        'Distance',
                                      ),
                                      Metric.time => tx('Czas', 'Time'),
                                      Metric.calories => tx(
                                        'Kalorie',
                                        'Calories',
                                      ),
                                      Metric.count => tx('Liczba', 'Count'),
                                    }),
                                    selected: metric == m,
                                    onSelected: (_) =>
                                        setState(() => metric = m),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  GridView(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 150,
                          mainAxisExtent: 80,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                        ),
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    children: [
                      MetricTile(
                        label: tx('Dystans', 'Distance'),
                        value: st.km().toStringAsFixed(1),
                        unit: 'km',
                        icon: Icons.straighten,
                      ),
                      MetricTile(
                        label: tx('Czas', 'Time'),
                        value: (st.sec() / 3600).toStringAsFixed(1),
                        unit: tx('godz.', 'h'),
                        icon: Icons.timer,
                      ),
                      MetricTile(
                        label: tx('Kalorie', 'Calories'),
                        value: st.kcal().toStringAsFixed(0),
                        unit: 'kcal',
                        icon: Icons.local_fire_department,
                      ),
                      MetricTile(
                        label: tx('Treningi', 'Workouts'),
                        value: '${st.count}',
                        icon: Icons.fitness_center,
                      ),
                      MetricTile(
                        label: tx('Aktywne dni', 'Active days'),
                        value: '${st.activeDays}',
                        unit: isEn
                            ? 'days'
                            : (st.activeDays == 1 ? 'dzień' : 'dni'),
                        icon: Icons.event_available,
                      ),
                      MetricTile(
                        label: tx('Śr. tempo', 'Avg pace'),
                        value: fmtPace(st.avgPace),
                        unit: '/km',
                        icon: Icons.speed,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: _Record(
                              icon: Icons.whatshot,
                              label: tx('Seria', 'Streak'),
                              value: isEn
                                  ? '${h.streakDays} ${h.streakDays == 1 ? 'day' : 'days'}'
                                  : _plDaysCount(h.streakDays),
                            ),
                          ),
                          Expanded(
                            child: _Record(
                              icon: Icons.emoji_events,
                              label: tx('Najdłuższy bieg', 'Longest run'),
                              value: best == null
                                  ? '--'
                                  : '${best.distanceKm.toStringAsFixed(2)} km',
                            ),
                          ),
                          Expanded(
                            child: _Record(
                              icon: Icons.all_inclusive,
                              label: tx('Łącznie', 'Total'),
                              value: '${h.totalKm.toStringAsFixed(0)} km',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    isEn
                        ? '${st.title} · ${st.count} ${st.count == 1 ? 'workout' : 'workouts'}'
                        : '${st.title} · ${_plWorkoutsCount(st.count)}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  if (st.sessions.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Center(
                        child: Text(
                          h.sessions.isEmpty
                              ? tx(
                                  'Brak zapisanych treningów. Ruszaj na pierwszy bieg!',
                                  'No workouts yet. Go for your first run!',
                                )
                              : tx(
                                  'Brak treningów w tym okresie.',
                                  'No workouts in this period.',
                                ),
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (st.sessions.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverList.builder(
                itemCount: st.sessions.length,
                itemBuilder: (_, i) => _SessionTile(s: st.sessions[i], h: h),
              ),
            ),
        ],
      ),
    );
  }
}

class _Record extends StatelessWidget {
  final IconData icon;
  final String label, value;
  const _Record({required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        Icon(icon, size: 20, color: cs.primary),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
        Text(label, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
      ],
    );
  }
}

class _SessionTile extends StatelessWidget {
  final WorkoutSession s;
  final HistoryStore h;
  const _SessionTile({required this.s, required this.h});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Dismissible(
      key: ValueKey(s.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        color: cs.errorContainer,
        child: Icon(Icons.delete, color: cs.onErrorContainer),
      ),
      confirmDismiss: (_) async =>
          await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: Text(tx('Usunąć trening?', 'Delete workout?')),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: Text(tx('Anuluj', 'Cancel')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: Text(tx('Usuń', 'Delete')),
                ),
              ],
            ),
          ) ??
          false,
      onDismissed: (_) => h.remove(s.id),
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: CircleAvatar(
          backgroundColor: cs.primaryContainer,
          child: Icon(Icons.directions_run, color: cs.onPrimaryContainer),
        ),
        title: Text(
          '${s.distanceKm.toStringAsFixed(2)} km · ${fmtDuration(s.durationSec)}',
        ),
        subtitle: Text('${s.title} · ${fmtDate(s.start)}'),
        trailing: Text('${s.kcal.toStringAsFixed(0)} kcal'),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => SessionDetailScreen(session: s)),
        ),
      ),
    );
  }
}

class SessionDetailScreen extends StatelessWidget {
  final WorkoutSession session;
  final bool isSummary;
  const SessionDetailScreen({
    super.key,
    required this.session,
    this.isSummary = false,
  });

  @override
  Widget build(BuildContext context) {
    final s = session;
    final cs = Theme.of(context).colorScheme;
    final hrVals = s.hrSamples.map((e) => e.toDouble()).toList();
    final hasHr = hrVals.any((v) => v > 0);
    return Scaffold(
      appBar: AppBar(
        title: Text(isSummary ? tx('Dobra robota!', 'Nice work!') : s.title),
        actions: [
          IconButton(
            tooltip: tx(
              'Zapisz jako TCX (Strava / Garmin)',
              'Save as TCX (Strava / Garmin)',
            ),
            icon: const Icon(Icons.ios_share),
            onPressed: () => exportSessionTcx(context, s),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              Text(
                fmtDate(s.start),
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
              if (isSummary)
                Text(s.title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              GridView(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 150,
                  mainAxisExtent: 80,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                ),
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  MetricTile(
                    label: tx('Dystans', 'Distance'),
                    value: s.distanceKm.toStringAsFixed(2),
                    unit: 'km',
                    icon: Icons.straighten,
                  ),
                  MetricTile(
                    label: tx('Czas', 'Time'),
                    value: fmtDuration(s.durationSec),
                    icon: Icons.timer,
                  ),
                  MetricTile(
                    label: tx('Kalorie', 'Calories'),
                    value: s.kcal.toStringAsFixed(0),
                    unit: 'kcal',
                    icon: Icons.local_fire_department,
                  ),
                  MetricTile(
                    label: tx('Kroki', 'Steps'),
                    value: s.steps == null
                        ? '--'
                        : fmtSteps(s.steps!, estimated: s.stepsEstimated),
                    icon: Icons.directions_walk,
                  ),
                  MetricTile(
                    label: tx('Śr. prędkość', 'Avg speed'),
                    value: s.avgSpeed.toStringAsFixed(1),
                    unit: 'km/h',
                    icon: Icons.speed,
                  ),
                  MetricTile(
                    label: tx('Śr. tempo', 'Avg pace'),
                    value: fmtPace(s.paceMinPerKm),
                    unit: '/km',
                    icon: Icons.av_timer,
                  ),
                  MetricTile(
                    label: tx('Maks. prędkość', 'Max speed'),
                    value: s.maxSpeed.toStringAsFixed(1),
                    unit: 'km/h',
                    icon: Icons.bolt,
                  ),
                  MetricTile(
                    label: tx('Śr. tętno', 'Avg HR'),
                    value: s.avgHr?.toString() ?? '--',
                    unit: 'bpm',
                    icon: Icons.favorite,
                  ),
                  MetricTile(
                    label: tx('Maks. tętno', 'Max HR'),
                    value: s.maxHr?.toString() ?? '--',
                    unit: 'bpm',
                    icon: Icons.monitor_heart,
                  ),
                  MetricTile(
                    label: tx('Wznios', 'Elevation'),
                    value: s.elevationM.toStringAsFixed(0),
                    unit: 'm',
                    icon: Icons.landscape,
                  ),
                  MetricTile(
                    label: tx('Śr. nachylenie', 'Avg incline'),
                    value: s.distanceKm >= 0.01
                        ? (s.elevationM / (s.distanceKm * 10)).toStringAsFixed(1)
                        : '0.0',
                    unit: '%',
                    icon: Icons.terrain,
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Text(
                tx('Prędkość (km/h)', 'Speed (km/h)'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              SampleLineChart(
                values: s.speedSamples,
                color: cs.primary,
                unit: 'km/h',
              ),
              if (hasHr) ...[
                const SizedBox(height: 20),
                Text(
                  tx('Tętno (bpm)', 'Heart rate (bpm)'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                SampleLineChart(
                  values: hrVals,
                  color: Colors.redAccent,
                  unit: 'bpm',
                ),
              ],
              if (isSummary) ...[
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(tx('Gotowe', 'Done')),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
