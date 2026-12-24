// Historia, statystyki, porady trenera AI dla okresów (30 dni / rok / wybrany okres), ranking i szczegóły sesji.
import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../ai_generator.dart';
import '../hr_processor.dart';
import '../l10n.dart';
import '../models.dart';
import '../ranking.dart';
import '../state.dart';
import '../stats.dart';
import '../track_view.dart';
import '../widgets.dart';
import 'import.dart';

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
  Metric.count =>
    isEn
        ? '${v.round()} ${v.round() == 1 ? 'workout' : 'workouts'}'
        : '${v.round()} ${plPlural(v.round(), 'trening', 'treningi', 'treningów')}',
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
  int? _lastRevision;
  bool? _lastIsEn;
  PeriodStats? _cachedSt;
  PeriodStats? _cachedPrev;
  final ValueNotifier<int> _uiRevision = ValueNotifier<int>(0);

  bool _aiBusy = false;
  String? _aiError;
  String _aiAdvice = '';
  String _aiAdviceLabel = '';

  @override
  void initState() {
    super.initState();
    _aiAdvice = prefs.getString('aiPeriodText') ?? '';
    _aiAdviceLabel = prefs.getString('aiPeriodLabel') ?? '';
  }

  @override
  void dispose() {
    _uiRevision.dispose();
    super.dispose();
  }

  void _ensureStats(List<WorkoutSession> sessions, int revision) {
    if (_cachedSt != null &&
        _lastPeriod == period &&
        _lastOffset == offset &&
        _lastRevision == revision &&
        _lastIsEn == isEn) {
      return;
    }
    _lastPeriod = period;
    _lastOffset = offset;
    _lastRevision = revision;
    _lastIsEn = isEn;
    _cachedSt = computePeriod(sessions, period, offset);
    _cachedPrev = period == Period.all
        ? null
        : computePeriod(sessions, period, offset - 1);
  }

  Future<void> _analyzePeriod({
    required bool last30Days,
    required PeriodStats st,
    required String? deltaText,
  }) async {
    final settings = context.read<SettingsStore>();
    final h = context.read<HistoryStore>();
    _aiBusy = true;
    _aiError = null;
    _uiRevision.value++;

    try {
      final ctx = buildCompactAiContext(
        h.sessions,
        weightKg: settings.weightKg,
        heightCm: settings.heightCm,
        age: settings.age,
        speedLimit: settings.speedLimit,
        manualInclineEnabled: settings.manualInclineEnabled,
        manualInclinePct: settings.manualInclinePct,
        streakDays: h.streakDays,
      );

      late final String label;
      late final int count;
      late final double km;
      late final int sec;
      late final double kcal;
      late final int activeDays;
      late final double? avgPace;
      late final double? bestKm;
      late final String? trend;

      if (last30Days) {
        final d30 = DateTime.now().subtract(const Duration(days: 30));
        var sKm = 0.0, sKcal = 0.0;
        var sSec = 0;
        var matchedCount = 0;
        double? topKm;
        final days = <int>{};
        final len = h.sessions.length;
        for (int i = 0; i < len; ++i) {
          final item = h.sessions[i];
          if (item.start.isBefore(d30)) continue;
          matchedCount++;
          sKm += item.distanceKm;
          sKcal += item.kcal;
          sSec += item.durationSec;
          if (topKm == null || item.distanceKm > topKm) topKm = item.distanceKm;
          days.add(
            (item.start.year << 9) | (item.start.month << 5) | item.start.day,
          );
        }
        label = tx('Ostatnie 30 dni', 'Last 30 days');
        count = matchedCount;
        km = sKm;
        sec = sSec;
        kcal = sKcal;
        activeDays = days.length;
        avgPace = sKm >= 0.01 ? (sSec / 60.0) / sKm : null;
        bestKm = topKm;
        trend = null;
      } else {
        label = st.title;
        count = st.count;
        km = st.km();
        sec = st.sec();
        kcal = st.kcal();
        activeDays = st.activeDays;
        avgPace = st.avgPace;
        bestKm = st.best?.distanceKm;
        trend = deltaText;
      }

      final advice = await analyzePeriodWithAi(
        provider: settings.aiProvider,
        apiKey: settings.aiApiKey,
        model: settings.aiModel,
        baseUrl: settings.aiBaseUrl,
        periodLabel: label,
        workoutsCount: count,
        totalKm: km,
        totalSec: sec,
        totalKcal: kcal,
        activeDays: activeDays,
        avgPaceMinPerKm: avgPace,
        bestRunKm: bestKm,
        deltaText: trend,
        compactHistoryContext: ctx,
      );

      if (!mounted) return;
      prefs.setString('aiPeriodText', advice);
      prefs.setString('aiPeriodLabel', label);
      _aiAdvice = advice;
      _aiAdviceLabel = label;
      _aiBusy = false;
      _uiRevision.value++;
    } catch (e) {
      if (!mounted) return;
      _aiError = e.toString().replaceFirst('Exception: ', '');
      _aiBusy = false;
      _uiRevision.value++;
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: _uiRevision,
    builder: (context, _, _) => _buildHistory(context),
  );

  Widget _buildHistory(BuildContext context) {
    final revision = context.select<HistoryStore, int>((h) => h.revision);
    final h = context.read<HistoryStore>();
    final rankingEnabled = context.select<SettingsStore, bool>(
      (s) => s.rankingEnabled,
    );
    final runnerName = context.select<SettingsStore, String>(
      (s) => s.runnerName,
    );
    final cs = Theme.of(context).colorScheme;
    _ensureStats(h.sessions, revision);
    final st = _cachedSt!;
    final prev = _cachedPrev;
    var hasEarlierSession = false;
    final sessionCount = h.sessions.length;
    for (int i = 0; i < sessionCount; ++i) {
      if (h.sessions[i].start.isBefore(st.start)) {
        hasEarlierSession = true;
        break;
      }
    }
    final canGoBack = period != Period.all && hasEarlierSession;
    final best = h.longestRun;
    final league = rankingEnabled ? h.leagueInfo(runnerName) : null;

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

    String? deltaStr;
    if (prev != null && before > 0) {
      final pct = ((st.total(metric) - before) / before * 100).round();
      deltaStr = '${pct >= 0 ? '+' : ''}$pct%';
    }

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
        actions: [
          if (rankingEnabled)
            TextButton.icon(
              icon: const Icon(Icons.emoji_events_outlined),
              label: Text(tx('Liga', 'League')),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => LeaderboardScreen(
                    sessions: h.sessions,
                    userName: runnerName,
                  ),
                ),
              ),
            ),
        ],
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
                    onSelectionChanged: (v) {
                      period = v.first;
                      offset = 0;
                      _uiRevision.value++;
                    },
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
                                    ? () {
                                        offset--;
                                        _uiRevision.value++;
                                      }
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
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                          ),
                                    ),
                                    delta(st.total(metric)),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.chevron_right),
                                onPressed: offset < 0
                                    ? () {
                                        offset++;
                                        _uiRevision.value++;
                                      }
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
                                    onSelected: (_) {
                                      metric = m;
                                      _uiRevision.value++;
                                    },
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
                            : plPlural(st.activeDays, 'dzień', 'dni', 'dni'),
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
                                  : '${h.streakDays} ${plPlural(h.streakDays, 'dzień', 'dni', 'dni')}',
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
                  const SizedBox(height: 8),
                  // Karta porady trenera AI dla całego okresu / 30 dni / roku
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.auto_awesome,
                                size: 18,
                                color: cs.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _aiAdviceLabel.isNotEmpty
                                      ? tx(
                                          'Porada AI · $_aiAdviceLabel',
                                          'AI Coach · $_aiAdviceLabel',
                                        )
                                      : tx(
                                          'Porada trenera AI (okres)',
                                          'AI Period Coach',
                                        ),
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                              ),
                              if (_aiBusy)
                                const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          if (_aiAdvice.isNotEmpty) ...[
                            FormattedAiText(_aiAdvice),
                            const SizedBox(height: 10),
                          ] else ...[
                            Text(
                              tx(
                                'Uproszczona analiza postępów, obciążenia i plan na kolejny tydzień na podstawie ostatnich 30 dni, roku lub wybranego okresu (~180 tokenów).',
                                'Concise progress & load review plus next steps for the last 30 days, year, or selected period (~180 tokens).',
                              ),
                              style: TextStyle(
                                fontSize: 12.5,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 10),
                          ],
                          if (_aiError != null) ...[
                            Text(
                              _aiError!,
                              style: TextStyle(fontSize: 12, color: cs.error),
                            ),
                            const SizedBox(height: 8),
                          ],
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.tonalIcon(
                                  icon: const Icon(Icons.insights, size: 18),
                                  label: Text(
                                    tx(
                                      'Analizuj: ${st.title}',
                                      'Analyze: ${st.title}',
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onPressed: _aiBusy || h.sessions.isEmpty
                                      ? null
                                      : () => _analyzePeriod(
                                          last30Days: false,
                                          st: st,
                                          deltaText: deltaStr,
                                        ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton(
                                onPressed: _aiBusy || h.sessions.isEmpty
                                    ? null
                                    : () => _analyzePeriod(
                                        last30Days: true,
                                        st: st,
                                        deltaText: null,
                                      ),
                                child: Text(tx('30 dni', '30 days')),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (league != null) ...[
                    const SizedBox(height: 8),
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: Text(
                          league.tierBadge,
                          style: const TextStyle(fontSize: 26),
                        ),
                        title: Text(
                          '${league.tierName} · #${league.rankInLeague}/${league.leagueSize}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          tx(
                            'Zobacz tabelę ligi tygodnia i rekordy 1–10 km',
                            'View weekly league standings & 1–10 km PRs',
                          ),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => LeaderboardScreen(
                              sessions: h.sessions,
                              userName: runnerName,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    isEn
                        ? '${st.title} · ${st.count} ${st.count == 1 ? 'workout' : 'workouts'}'
                        : '${st.title} · ${st.count} ${plPlural(st.count, 'trening', 'treningi', 'treningów')}',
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
                itemBuilder: (_, i) => _SessionTile(
                  s: st.sessions[i],
                  h: h,
                  showRank: rankingEnabled,
                ),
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
  final bool showRank;
  const _SessionTile({
    required this.s,
    required this.h,
    required this.showRank,
  });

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
          child: Icon(
            s.aiCoached ? Icons.auto_awesome : Icons.directions_run,
            color: cs.onPrimaryContainer,
          ),
        ),
        title: Text(
          '${s.distanceKm.toStringAsFixed(2)} km · ${fmtDuration(s.durationSec)}',
        ),
        subtitle: Text('${s.title} · ${fmtDate(s.start)}'),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('${s.kcal.toStringAsFixed(0)} kcal'),
            if (showRank && s.rankPlace != null && s.rankTotal != null)
              Text(
                '🏆 #${s.rankPlace}/${s.rankTotal}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: cs.primary,
                ),
              ),
          ],
        ),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => SessionDetailScreen(session: s)),
        ),
      ),
    );
  }
}

class SessionDetailScreen extends StatefulWidget {
  final WorkoutSession session;
  final bool isSummary;
  const SessionDetailScreen({
    super.key,
    required this.session,
    this.isSummary = false,
  });

  @override
  State<SessionDetailScreen> createState() => _SessionDetailScreenState();
}

class _SessionDetailScreenState extends State<SessionDetailScreen> {
  late WorkoutSession _session;
  MetricDetail? _activeDetail;
  late bool _applyLagShift;
  bool _aiBusy = false;
  String? _aiError;
  final ValueNotifier<int> _detailRevision = ValueNotifier<int>(0);
  late List<double> _hrVals;
  late bool _hasHr;
  late List<({double speedKmh, double avgHr})> _speedVsHr;

  @override
  void initState() {
    super.initState();
    _session = widget.session;
    _applyLagShift = widget.session.hrFromExternalBand;
    _recomputeHrCharts();
  }

  @override
  void dispose() {
    _detailRevision.dispose();
    super.dispose();
  }

  void _recomputeHrCharts() {
    final shiftedHrs = _applyLagShift
        ? alignOpticalHrSamples(_session.hrSamples, shiftSamples: 1)
        : _session.hrSamples;
    final len = shiftedHrs.length;
    _hrVals = List<double>.filled(len, 0.0, growable: false);
    var hasHr = false;
    for (int i = 0; i < len; ++i) {
      final value = shiftedHrs[i];
      _hrVals[i] = value.toDouble();
      if (value > 0) hasHr = true;
    }
    _hasHr = hasHr;
    _speedVsHr = _hasHr
        ? computeSpeedVsHr(
            _session.speedSamples,
            _session.hrSamples,
            shiftSamples: _applyLagShift ? 1 : 0,
          )
        : const [];
  }

  Future<void> _analyzeWithAi() async {
    final settings = context.read<SettingsStore>();
    final history = context.read<HistoryStore>();
    _aiBusy = true;
    _aiError = null;
    _detailRevision.value++;
    try {
      final ctx = buildCompactAiContext(
        history.sessions,
        weightKg: settings.weightKg,
        heightCm: settings.heightCm,
        age: settings.age,
        speedLimit: settings.speedLimit,
        manualInclineEnabled: settings.manualInclineEnabled,
        manualInclinePct: settings.manualInclinePct,
        streakDays: history.streakDays,
      );
      final text = await analyzeWorkoutWithAi(
        provider: settings.aiProvider,
        apiKey: settings.aiApiKey,
        model: settings.aiModel,
        baseUrl: settings.aiBaseUrl,
        s: _session,
        compactHistoryContext: ctx,
      );
      if (!mounted) return;
      final updated = _session.copyWith(aiSummary: text);
      history.updateSession(updated);
      _session = updated;
      _aiBusy = false;
      _detailRevision.value++;
    } catch (e) {
      if (!mounted) return;
      _aiError = e.toString().replaceFirst('Exception: ', '');
      _aiBusy = false;
      _detailRevision.value++;
    }
  }

  Widget _tap(MetricDetail d, Widget child) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () {
      _activeDetail = d;
      _detailRevision.value++;
    },
    child: child,
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: _detailRevision,
    builder: (context, _, _) => _buildDetail(context),
  );

  Widget _buildDetail(BuildContext context) {
    final s = _session;
    context.select<SettingsStore, int>((settings) => settings.revision);
    final settings = context.read<SettingsStore>();
    final cs = Theme.of(context).colorScheme;
    final avgIncline = s.distanceKm >= 0.01
        ? s.elevationM / (s.distanceKm * 10)
        : 0.0;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.isSummary ? tx('Dobra robota!', 'Nice work!') : s.title,
        ),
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
              if (widget.isSummary)
                Text(s.title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              if (_activeDetail != null) ...[
                MetricDetailPanel(
                  detail: _activeDetail!,
                  distanceM: s.distanceKm * 1000,
                  speedKmh: s.avgSpeed,
                  kcal: s.kcal,
                  elapsedSec: s.durationSec,
                  steps: s.steps ?? 0,
                  stepsEstimated: s.stepsEstimated,
                  elevationM: s.elevationM,
                  inclinePct: avgIncline,
                  hr: s.avgHr,
                  maxHr: settings.maxHr,
                  hrZone: settings.hrZone(s.avgHr),
                  heightCm: settings.heightCm,
                  stepGoal: settings.stepGoal,
                  onSelectStepGoal: settings.setStepGoal,
                  onClose: () {
                    _activeDetail = null;
                    _detailRevision.value++;
                  },
                ),
                const SizedBox(height: 12),
              ] else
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
                    _tap(
                      MetricDetail.track,
                      MetricTile(
                        label: tx('Dystans · tor', 'Distance · track'),
                        value: s.distanceKm.toStringAsFixed(2),
                        unit: 'km',
                        icon: Icons.stadium_outlined,
                      ),
                    ),
                    MetricTile(
                      label: tx('Czas', 'Time'),
                      value: fmtDuration(s.durationSec),
                      icon: Icons.timer,
                    ),
                    _tap(
                      MetricDetail.calories,
                      MetricTile(
                        label: tx('Kalorie · jedz.', 'Calories · info'),
                        value: s.kcal.toStringAsFixed(0),
                        unit: 'kcal',
                        icon: Icons.local_fire_department,
                      ),
                    ),
                    _tap(
                      MetricDetail.steps,
                      MetricTile(
                        label: tx('Kroki · cele', 'Steps · goals'),
                        value: s.steps == null
                            ? '--'
                            : fmtSteps(s.steps!, estimated: s.stepsEstimated),
                        icon: Icons.directions_walk,
                      ),
                    ),
                    MetricTile(
                      label: tx('Śr. prędkość', 'Avg speed'),
                      value: s.avgSpeed.toStringAsFixed(1),
                      unit: 'km/h',
                      icon: Icons.speed,
                    ),
                    _tap(
                      MetricDetail.pace,
                      MetricTile(
                        label: tx('Śr. tempo · prog.', 'Avg pace · splits'),
                        value: fmtPace(s.paceMinPerKm),
                        unit: '/km',
                        icon: Icons.av_timer,
                      ),
                    ),
                    MetricTile(
                      label: tx('Maks. prędkość', 'Max speed'),
                      value: s.maxSpeed.toStringAsFixed(1),
                      unit: 'km/h',
                      icon: Icons.bolt,
                    ),
                    _tap(
                      MetricDetail.heartRate,
                      MetricTile(
                        label: tx('Śr. tętno · strefy', 'Avg HR · zones'),
                        value: s.avgHr?.toString() ?? '--',
                        unit: 'bpm',
                        icon: Icons.favorite,
                      ),
                    ),
                    MetricTile(
                      label: tx('Maks. tętno', 'Max HR'),
                      value: s.maxHr?.toString() ?? '--',
                      unit: 'bpm',
                      icon: Icons.monitor_heart,
                    ),
                    _tap(
                      MetricDetail.elevation,
                      MetricTile(
                        label: tx('Wznios · piętra', 'Elev. · floors'),
                        value: s.elevationM.toStringAsFixed(0),
                        unit: 'm',
                        icon: Icons.landscape,
                      ),
                    ),
                    MetricTile(
                      label: tx('Śr. nachylenie', 'Avg incline'),
                      value: avgIncline.toStringAsFixed(1),
                      unit: '%',
                      icon: Icons.terrain,
                    ),
                    if (settings.rankingEnabled &&
                        s.rankPlace != null &&
                        s.rankTotal != null)
                      MetricTile(
                        label: tx('Miejsce w stawce', 'Race rank'),
                        value: '#${s.rankPlace}',
                        unit: '/ ${s.rankTotal}',
                        icon: Icons.emoji_events,
                        color: cs.primary,
                      ),
                  ],
                ),

              // ------- Karta analizy trenera AI -------
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.auto_awesome, size: 18, color: cs.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              tx('Wskazówki trenera AI', 'AI Coach Feedback'),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          if (s.aiSummary != null && !_aiBusy)
                            IconButton(
                              tooltip: tx('Odśwież analizę', 'Regenerate'),
                              icon: const Icon(Icons.refresh, size: 18),
                              onPressed: _analyzeWithAi,
                            ),
                        ],
                      ),
                      if (s.aiSummary != null) ...[
                        const SizedBox(height: 6),
                        FormattedAiText(s.aiSummary!),
                      ] else ...[
                        const SizedBox(height: 6),
                        Text(
                          tx(
                            'Krótka ocena treningu, regeneracji i propozycja kolejnego biegu na podstawie Twojej historii (ok. 250 tokenów).',
                            'Concise workout & recovery analysis based on your history (~250 tokens).',
                          ),
                          style: TextStyle(
                            fontSize: 12.5,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 10),
                        FilledButton.tonalIcon(
                          icon: _aiBusy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.psychology),
                          label: Text(
                            _aiBusy
                                ? tx('Analizowanie…', 'Analyzing…')
                                : tx(
                                    'Analizuj trening (AI)',
                                    'Analyze with AI',
                                  ),
                          ),
                          onPressed: _aiBusy ? null : _analyzeWithAi,
                        ),
                      ],
                      if (_aiError != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          _aiError!,
                          style: TextStyle(fontSize: 12, color: cs.error),
                        ),
                      ],
                    ],
                  ),
                ),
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
              if (_hasHr) ...[
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tx('Tętno (bpm)', 'Heart rate (bpm)'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    FilterChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        tx('Korekta opaski (-5 s)', 'Lag shift (-5s)'),
                      ),
                      selected: _applyLagShift,
                      onSelected: (value) {
                        _applyLagShift = value;
                        _recomputeHrCharts();
                        _detailRevision.value++;
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SampleLineChart(
                  values: _hrVals,
                  color: Colors.redAccent,
                  unit: 'bpm',
                ),
                if (_speedVsHr.length >= 2) ...[
                  const SizedBox(height: 20),
                  Text(
                    tx('Prędkość a tętno', 'Speed vs Heart Rate'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  _SpeedVsHrChart(points: _speedVsHr),
                ],
              ],
              if (widget.isSummary) ...[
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

class _SpeedVsHrChart extends StatelessWidget {
  final List<({double speedKmh, double avgHr})> points;
  const _SpeedVsHrChart({required this.points});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    var minX = points.first.speedKmh;
    var maxX = points.last.speedKmh;
    if (maxX <= minX) {
      minX -= 0.5;
      maxX += 0.5;
    }
    var minY = points[0].avgHr;
    var maxY = minY;
    final pointCount = points.length;
    for (int i = 1; i < pointCount; ++i) {
      final value = points[i].avgHr;
      if (value < minY) minY = value;
      if (value > maxY) maxY = value;
    }
    minY -= 8;
    maxY += 8;
    if (maxY - minY < 10) {
      minY -= 5;
      maxY += 5;
    }
    return RepaintBoundary(
      child: SizedBox(
        height: 170,
        child: LineChart(
          LineChartData(
            minX: minX,
            maxX: maxX,
            minY: minY.clamp(40, 220),
            maxY: maxY.clamp(60, 230),
            gridData: FlGridData(
              drawVerticalLine: false,
              getDrawingHorizontalLine: (_) => FlLine(
                color: cs.outlineVariant.withValues(alpha: 0.35),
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
                  getTitlesWidget: (v, _) => Text(
                    v.toStringAsFixed(0),
                    style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
                  ),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 22,
                  getTitlesWidget: (v, _) => Text(
                    v.toStringAsFixed(1),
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
                        '${spot.x.toStringAsFixed(1)} km/h → ${spot.y.round()} bpm',
                        TextStyle(
                          color: cs.primary,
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
                spots: [for (final p in points) FlSpot(p.speedKmh, p.avgHr)],
                isCurved: true,
                preventCurveOverShooting: true,
                color: Colors.orangeAccent,
                barWidth: 2.5,
                dotData: const FlDotData(show: true),
                belowBarData: BarAreaData(
                  show: true,
                  color: Colors.orangeAccent.withValues(alpha: 0.14),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
