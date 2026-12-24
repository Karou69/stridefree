// Ranking biegowy i wyścig na żywo w stylu FitShow (z odświeżaniem w czasie rzeczywistym w LiveRankingDetail).
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'l10n.dart';
import 'models.dart';
import 'native_core.dart';

enum RaceDifficulty { auto, casual, moderate, fast, elite, ghostsOnly }

String raceDifficultyLabel(RaceDifficulty d) => switch (d) {
  RaceDifficulty.auto => tx('Dopasowany (Auto)', 'Auto-matched'),
  RaceDifficulty.casual => tx('Rekreacyjny (4–8 km/h)', 'Casual (4–8 km/h)'),
  RaceDifficulty.moderate => tx(
    'Średni (6,5–10,5 km/h)',
    'Moderate (6.5–10.5)',
  ),
  RaceDifficulty.fast => tx('Szybki (9–13,5 km/h)', 'Fast (9–13.5 km/h)'),
  RaceDifficulty.elite => tx('Elita (11,5–17 km/h)', 'Elite (11.5–17 km/h)'),
  RaceDifficulty.ghostsOnly => tx(
    'Tylko moje duchy (PR)',
    'My Ghosts only (PR)',
  ),
};

class RaceRunner {
  final String id;
  final String name;
  final String avatar;
  final bool isUser;
  final bool isGhost;
  final double baseSpeedKmh;
  final double _phase;
  final double _amp;
  final List<double>? _ghostSamples;

  double currentSpeedKmh;
  double distanceM;
  int place;
  int prevPlace;

  RaceRunner({
    required this.id,
    required this.name,
    required this.avatar,
    this.isUser = false,
    this.isGhost = false,
    required this.baseSpeedKmh,
    double phase = 0,
    double amp = 0,
    List<double>? ghostSamples,
    this.distanceM = 0,
    this.place = 1,
    this.prevPlace = 1,
  }) : _phase = phase,
       _amp = amp,
       _ghostSamples = ghostSamples,
       currentSpeedKmh = baseSpeedKmh;
}

double _sampleStandardNormal(math.Random random) {
  final u1 = math.max(random.nextDouble(), 1e-12);
  final u2 = random.nextDouble();
  return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
}

class LiveRaceEngine {
  static const _virtualPool = [
    ('Kamil W.', '🇵🇱'),
    ('Anna K.', '🇵🇱'),
    ('Lucas M.', '🇩🇪'),
    ('Sofia R.', '🇪🇸'),
    ('Mateusz B.', '🇵🇱'),
    ('Elena V.', '🇮🇹'),
    ('Tom H.', '🇬🇧'),
    ('Claire D.', '🇫🇷'),
    ('Kenji T.', '🇯🇵'),
    ('Maja S.', '🇵🇱'),
    ('Noah L.', '🇺🇸'),
    ('Erik N.', '🇳🇴'),
    ('Julia P.', '🇵🇱'),
    ('Marco G.', '🇮🇹'),
    ('Hanna O.', '🇸🇪'),
    ('David C.', '🇨🇦'),
    ('Piotr Z.', '🇵🇱'),
    ('Laura K.', '🇦🇹'),
    ('Samira A.', '🇳🇱'),
    ('Alex R.', '🇵🇹'),
    ('Kuba M.', '🇵🇱'),
    ('Nina W.', '🇩🇰'),
    ('Leo F.', '🇨🇭'),
    ('Sara B.', '🇫🇮'),
    ('Marcin T.', '🇵🇱'),
    ('Chloe P.', '🇧🇪'),
    ('Daniel S.', '🇨🇿'),
    ('Eva M.', '🇦🇺'),
    ('Tomek G.', '🇵🇱'),
    ('Olivia H.', '🇮🇪'),
    ('Hugo B.', '🇫🇷'),
    ('Zuzia L.', '🇵🇱'),
    ('Jonas K.', '🇩🇪'),
    ('Maya N.', '🇰🇷'),
    ('Victor D.', '🇷🇴'),
    ('Ewa J.', '🇵🇱'),
    ('Ben R.', '🇬🇧'),
    ('Carla S.', '🇪🇸'),
    ('Bartek P.', '🇵🇱'),
    ('Emma W.', '🇺🇸'),
    ('Liam O.', '🇳🇿'),
    ('Oliwia C.', '🇵🇱'),
    ('Nils V.', '🇸🇪'),
    ('Theo M.', '🇨🇭'),
    ('Iga K.', '🇵🇱'),
    ('Max L.', '🇦🇹'),
    ('Yuna S.', '🇯🇵'),
    ('Filip R.', '🇵🇱'),
    ('Mia B.', '🇳🇴'),
  ];

  final NativeCore _core = NativeCore.instance;
  bool active = false;
  List<RaceRunner> _runners = [];
  List<RaceRunner> _standings = [];
  RaceRunner? _user;
  int _nativeCount = 0;
  final List<RaceRunner?> _ghostBySlot = List<RaceRunner?>.filled(50, null);

  int lastPlaceDelta = 0;
  bool justOvertook = false;
  String? lastOvertakeName;
  int revision = 0;

  List<RaceRunner> get standings => _standings;
  int get userPlace => _user?.place ?? 1;
  int get totalRunners => _standings.length;
  RaceRunner? get userRunner => _user;

  RaceRunner? get runnerAhead =>
      (userPlace > 1 && _standings.length >= userPlace)
      ? _standings[userPlace - 2]
      : null;

  RaceRunner? get runnerBehind =>
      (userPlace < _standings.length) ? _standings[userPlace] : null;

  double get percentile => totalRunners <= 1
      ? 100
      : ((totalRunners - userPlace) / (totalRunners - 1) * 100);

  void reset() {
    active = false;
    _runners = [];
    _standings = [];
    _user = null;
    lastPlaceDelta = 0;
    justOvertook = false;
    lastOvertakeName = null;
    revision++;
  }

  void start({
    required String userName,
    required RaceDifficulty difficulty,
    required int packSize,
    required List<WorkoutSession> history,
    required double initialSpeedKmh,
    required bool includeGhosts,
    int? seed,
  }) {
    reset();
    final rnd = math.Random(seed ?? DateTime.now().millisecondsSinceEpoch);
    final runners = <RaceRunner>[];

    final user = RaceRunner(
      id: 'user',
      name: userName.trim().isEmpty ? tx('Ty', 'You') : userName.trim(),
      avatar: '🏃',
      isUser: true,
      baseSpeedKmh: initialSpeedKmh.clamp(1.0, 25.0),
    );
    _user = user;
    runners.add(user);

    final validHist = <WorkoutSession>[];
    final historyLen = history.length;
    for (int i = 0; i < historyLen; ++i) {
      final session = history[i];
      if (session.durationSec >= 120 && session.avgSpeed >= 2.0) {
        validHist.add(session);
      }
    }
    if ((includeGhosts || difficulty == RaceDifficulty.ghostsOnly) &&
        validHist.isNotEmpty) {
      WorkoutSession? pr;
      final validLen = validHist.length;
      for (int i = 0; i < validLen; ++i) {
        final session = validHist[i];
        if (pr == null || session.avgSpeed > pr.avgSpeed) pr = session;
      }
      if (pr != null) {
        runners.add(
          RaceRunner(
            id: 'ghost_pr',
            name: tx('Twój rekord tempa', 'Your Pace PR'),
            avatar: '👻',
            isGhost: true,
            baseSpeedKmh: pr.avgSpeed,
            ghostSamples: pr.speedSamples.isNotEmpty ? pr.speedSamples : null,
          ),
        );
      }
      final latest = validHist.first;
      if (latest.id != pr?.id) {
        runners.add(
          RaceRunner(
            id: 'ghost_last',
            name: tx('Ostatni bieg', 'Last Run'),
            avatar: '👻',
            isGhost: true,
            baseSpeedKmh: latest.avgSpeed,
            ghostSamples: latest.speedSamples.isNotEmpty
                ? latest.speedSamples
                : null,
          ),
        );
      }
      final avgCount = validHist.length < 10 ? validHist.length : 10;
      var avgSum = 0.0;
      for (int i = 0; i < avgCount; ++i) {
        avgSum += validHist[i].avgSpeed;
      }
      final avgAll = avgSum / avgCount;
      runners.add(
        RaceRunner(
          id: 'ghost_avg',
          name: tx('Twoja średnia', 'Your Average'),
          avatar: '⏱️',
          isGhost: true,
          baseSpeedKmh: avgAll,
        ),
      );
    }

    if (difficulty != RaceDifficulty.ghostsOnly) {
      double meanSpd, stdDev, minSpd, maxSpd;
      if (difficulty == RaceDifficulty.auto) {
        final recentCount = validHist.length < 8 ? validHist.length : 8;
        var recentSum = 0.0;
        for (int i = 0; i < recentCount; ++i) {
          recentSum += validHist[i].avgSpeed;
        }
        final anchor = recentCount > 0
            ? recentSum / recentCount
            : (initialSpeedKmh >= 3.5 ? initialSpeedKmh : 7.5);
        meanSpd = anchor.clamp(3.2, 16.0).toDouble();
        stdDev = math.max(0.75, meanSpd * 0.12).toDouble();
        minSpd = (meanSpd - 2 * stdDev).clamp(3.0, 20.0).toDouble();
        maxSpd = (meanSpd + 2 * stdDev).clamp(minSpd + 0.5, 20.0).toDouble();
      } else {
        (meanSpd, stdDev, minSpd, maxSpd) = switch (difficulty) {
          RaceDifficulty.casual => (6.0, 0.9, 4.2, 7.8),
          RaceDifficulty.moderate => (8.5, 1.0, 6.5, 10.5),
          RaceDifficulty.fast => (11.15, 1.1, 8.8, 13.5),
          RaceDifficulty.elite => (14.25, 1.375, 11.5, 17.0),
          _ => (7.5, 1.0, 5.0, 10.0),
        };
      }

      final names = List.of(_virtualPool)..shuffle(rnd);
      final targetTotal = packSize.clamp(6, 50);
      final needed = (targetTotal - runners.length).clamp(0, names.length);

      for (var i = 0; i < needed; i++) {
        final spd = (meanSpd + _sampleStandardNormal(rnd) * stdDev).clamp(
          minSpd,
          maxSpd,
        );
        final (rName, rFlag) = names[i];
        runners.add(
          RaceRunner(
            id: 'bot_$i',
            name: rName,
            avatar: rFlag,
            baseSpeedKmh: double.parse(spd.toStringAsFixed(2)),
            phase: rnd.nextDouble() * math.pi * 2,
            amp: 0.15 + rnd.nextDouble() * 0.30,
          ),
        );
      }
    }

    _runners = runners;
    _ghostBySlot.fillRange(0, _ghostBySlot.length, null);
    _nativeCount = 0;
    final f = _core.telemetry.f;
    for (var i = 1; i < runners.length && _nativeCount < 50; i++) {
      final r = runners[i];
      final slot = _nativeCount++;
      _core.raceSetRunner(slot, r.baseSpeedKmh, r._phase, r._amp, r.isGhost);
      if (r._ghostSamples case final samples? when samples.isNotEmpty) {
        _ghostBySlot[slot] = r;
      }
      f[FSlot.runnerDist + slot] = r.distanceM;
      f[FSlot.runnerSpeed + slot] = r.baseSpeedKmh;
    }
    _sortStandings(initial: true);
    active = true;
    revision++;
  }

  void tick(
    double dt, {
    required double userDistanceM,
    required double userSpeedKmh,
    required int elapsedSec,
  }) {
    if (!active || _user == null || dt <= 0) return;

    _user!.distanceM = userDistanceM;
    _user!.currentSpeedKmh = userSpeedKmh;

    // Duchy z zapisanymi próbkami: nadpisujemy slot przed krokiem NEON,
    // by ranking SIMD uwzględniał ich rzeczywistą prędkość.
    final f = _core.telemetry.f;
    for (var slot = 0; slot < _nativeCount; slot++) {
      final ghost = _ghostBySlot[slot];
      if (ghost == null) continue;
      final samples = ghost._ghostSamples;
      final idx = elapsedSec ~/ 5;
      final raw = samples != null && idx < samples.length
          ? samples[idx]
          : ghost.baseSpeedKmh;
      final spd = raw > 0.5 ? raw : ghost.baseSpeedKmh;
      f[FSlot.runnerSpeed + slot] = spd;
      f[FSlot.runnerDist + slot] += spd / 3.6 * dt;
    }

    _core.raceStep(dt, elapsedSec, _nativeCount, userDistanceM, userSpeedKmh);

    for (var i = 1; i < _runners.length && i - 1 < _nativeCount; i++) {
      final slot = i - 1;
      final r = _runners[i];
      r.currentSpeedKmh = f[FSlot.runnerSpeed + slot];
      r.distanceM = f[FSlot.runnerDist + slot];
    }

    _sortStandings(elapsedSec: elapsedSec);
    revision++;
  }

  void _sortStandings({bool initial = false, int elapsedSec = 0}) {
    for (final r in _runners) {
      r.prevPlace = r.place;
    }
    _standings.clear();
    _standings.addAll(_runners);
    _standings.sort((a, b) {
      final cmp = b.distanceM.compareTo(a.distanceM);
      if (cmp != 0) return cmp;
      final speedCmp = b.currentSpeedKmh.compareTo(a.currentSpeedKmh);
      if (speedCmp != 0) return speedCmp;
      final baseSpeedCmp = b.baseSpeedKmh.compareTo(a.baseSpeedKmh);
      if (baseSpeedCmp != 0) return baseSpeedCmp;
      return a.id.compareTo(b.id);
    });
    for (var i = 0; i < _standings.length; i++) {
      _standings[i].place = i + 1;
      if (initial) _standings[i].prevPlace = i + 1;
    }

    if (initial || _user == null) {
      lastPlaceDelta = 0;
      justOvertook = false;
      return;
    }

    lastPlaceDelta = _user!.prevPlace - _user!.place;
    justOvertook = lastPlaceDelta > 0 && elapsedSec >= 5;
    if (justOvertook && _user!.place < _standings.length) {
      lastOvertakeName = _standings[_user!.place].name;
    }
  }
}

// ---------------------------------------------------------------------------
// Rekordy dystansowe & Liga tygodniowa
// ---------------------------------------------------------------------------

class DistancePr {
  final double targetKm;
  final int bestSec;
  final double paceMinPerKm;
  final DateTime date;
  final String sessionTitle;

  const DistancePr({
    required this.targetKm,
    required this.bestSec,
    required this.paceMinPerKm,
    required this.date,
    required this.sessionTitle,
  });
}

List<DistancePr> computeDistancePrs(List<WorkoutSession> sessions) {
  const distances = [1.0, 3.0, 5.0, 10.0];
  final out = <DistancePr>[];

  for (final targetKm in distances) {
    final targetM = targetKm * 1000.0;
    DistancePr? best;

    for (final s in sessions) {
      if (s.distanceKm + 0.01 < targetKm || s.durationSec <= 0) continue;

      int? splitSec;
      if (s.speedSamples.length >= 4) {
        final sampleCount = s.speedSamples.length;
        final rawMeters = List<double>.filled(sampleCount, 0.0);
        var rawTotal = 0.0;
        for (int i = 0; i < sampleCount; ++i) {
          final speed = s.speedSamples[i];
          final meters = speed > 0 ? speed / 3.6 * 5.0 : 0.0;
          rawMeters[i] = meters;
          rawTotal += meters;
        }
        final scale = rawTotal > 10 ? (s.distanceKm * 1000.0 / rawTotal) : 1.0;

        var left = 0;
        var winDist = 0.0;
        var minSamples = 1 << 30;
        for (var right = 0; right < rawMeters.length; right++) {
          winDist += rawMeters[right] * scale;
          while (winDist - rawMeters[left] * scale >= targetM && left < right) {
            winDist -= rawMeters[left] * scale;
            left++;
          }
          if (winDist >= targetM) {
            final samples = right - left + 1;
            if (samples < minSamples) minSamples = samples;
          }
        }
        if (minSamples < (1 << 29)) {
          splitSec = (minSamples * 5).clamp(30, s.durationSec);
        }
      }

      splitSec ??= (s.durationSec * (targetKm / s.distanceKm)).round();
      if (splitSec <= 0) continue;

      if (best == null || splitSec < best.bestSec) {
        best = DistancePr(
          targetKm: targetKm,
          bestSec: splitSec,
          paceMinPerKm: (splitSec / 60.0) / targetKm,
          date: s.start,
          sessionTitle: s.title,
        );
      }
    }

    if (best != null) out.add(best);
  }
  return out;
}

class LeagueEntry {
  final String name;
  final String avatar;
  final double weeklyKm;
  final bool isUser;
  final int rank;

  const LeagueEntry({
    required this.name,
    required this.avatar,
    required this.weeklyKm,
    required this.isUser,
    required this.rank,
  });
}

class LeagueInfo {
  final String tierName;
  final String tierBadge;
  final Color tierColor;
  final double weeklyKm;
  final double monthlyKm;
  final String? nextTierName;
  final double? nextTierKm;
  final int rankInLeague;
  final int leagueSize;
  final List<LeagueEntry> table;

  const LeagueInfo({
    required this.tierName,
    required this.tierBadge,
    required this.tierColor,
    required this.weeklyKm,
    required this.monthlyKm,
    this.nextTierName,
    this.nextTierKm,
    required this.rankInLeague,
    required this.leagueSize,
    required this.table,
  });
}

LeagueInfo computeLeagueInfo(
  List<WorkoutSession> sessions, {
  required String userName,
}) {
  final now = DateTime.now();
  final monday = DateTime(
    now.year,
    now.month,
    now.day,
  ).subtract(Duration(days: now.weekday - 1));
  final d30 = now.subtract(const Duration(days: 30));

  var weeklyKm = 0.0;
  var monthlyKm = 0.0;
  for (final s in sessions) {
    if (!s.start.isBefore(monday)) weeklyKm += s.distanceKm;
    if (!s.start.isBefore(d30)) monthlyKm += s.distanceKm;
  }

  final scoreKm = math.max(weeklyKm, monthlyKm / 3.5);
  final (
    tierName,
    tierBadge,
    tierColor,
    lowKm,
    highKm,
    nextName,
    nextKm,
  ) = switch (scoreKm) {
    < 10 => (
      tx('Liga Brązowa', 'Bronze League'),
      '🥉',
      const Color(0xFFCD7F32),
      2.0,
      14.0,
      tx('Srebrna', 'Silver'),
      10.0,
    ),
    < 25 => (
      tx('Liga Srebrna', 'Silver League'),
      '🥈',
      const Color(0xFFB0BEC5),
      8.0,
      28.0,
      tx('Złota', 'Gold'),
      25.0,
    ),
    < 45 => (
      tx('Liga Złota', 'Gold League'),
      '🥇',
      const Color(0xFFFFD54F),
      18.0,
      50.0,
      tx('Platynowa', 'Platinum'),
      45.0,
    ),
    < 75 => (
      tx('Liga Platynowa', 'Platinum League'),
      '💎',
      const Color(0xFF4DD0E1),
      35.0,
      82.0,
      tx('Diamentowa', 'Diamond'),
      75.0,
    ),
    _ => (
      tx('Liga Diamentowa', 'Diamond League'),
      '👑',
      const Color(0xFFB388FF),
      55.0,
      120.0,
      null,
      null,
    ),
  };

  final weekSeed = monday.year * 100 + monday.month * 31 + monday.day;
  final rnd = math.Random(weekSeed);
  final names = List.of(LiveRaceEngine._virtualPool)..shuffle(rnd);
  final dayFactor = (now.weekday / 7.0).clamp(0.2, 1.0);

  final rawEntries = <({String name, String avatar, double km, bool isUser})>[
    (
      name: userName.trim().isEmpty ? tx('Ty', 'You') : userName.trim(),
      avatar: '🏃',
      km: weeklyKm,
      isUser: true,
    ),
  ];

  for (var i = 0; i < 24; i++) {
    final (n, flag) = names[i % names.length];
    final targetWeek = lowKm + (highKm - lowKm) * (i / 23.0);
    final km = double.parse(
      (targetWeek * dayFactor * (0.85 + rnd.nextDouble() * 0.3))
          .toStringAsFixed(1),
    );
    rawEntries.add((name: n, avatar: flag, km: km, isUser: false));
  }

  rawEntries.sort((a, b) {
    final cmp = b.km.compareTo(a.km);
    if (cmp != 0) return cmp;
    return a.isUser ? -1 : 1;
  });

  var userRank = 1;
  final table = <LeagueEntry>[];
  for (var i = 0; i < rawEntries.length; i++) {
    final e = rawEntries[i];
    if (e.isUser) userRank = i + 1;
    table.add(
      LeagueEntry(
        name: e.name,
        avatar: e.avatar,
        weeklyKm: e.km,
        isUser: e.isUser,
        rank: i + 1,
      ),
    );
  }

  return LeagueInfo(
    tierName: tierName,
    tierBadge: tierBadge,
    tierColor: tierColor,
    weeklyKm: weeklyKm,
    monthlyKm: monthlyKm,
    nextTierName: nextName,
    nextTierKm: nextKm,
    rankInLeague: userRank,
    leagueSize: table.length,
    table: table,
  );
}

// ---------------------------------------------------------------------------
// Komponenty interfejsu rankingu (na żywo w trakcie biegu + ekran Ligi)
// ---------------------------------------------------------------------------

class LiveRankingBar extends StatelessWidget {
  final LiveRaceEngine race;
  final bool minimized;
  final VoidCallback onTap;
  final VoidCallback? onToggleMinimize;

  const LiveRankingBar({
    super.key,
    required this.race,
    this.minimized = false,
    required this.onTap,
    this.onToggleMinimize,
  });

  @override
  Widget build(BuildContext context) {
    if (!race.active || race.totalRunners == 0) return const SizedBox();
    final cs = Theme.of(context).colorScheme;
    final user = race.userRunner;
    final ahead = race.runnerAhead;
    final behind = race.runnerBehind;
    final delta = race.lastPlaceDelta;

    final aheadGapM = (ahead != null && user != null)
        ? (ahead.distanceM - user.distanceM).round()
        : null;
    final behindGapM = (behind != null && user != null)
        ? (user.distanceM - behind.distanceM).round()
        : null;

    if (minimized) {
      return Align(
        alignment: Alignment.center,
        child: InkWell(
          onTap: onToggleMinimize ?? onTap,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.emoji_events, size: 13, color: cs.primary),
                const SizedBox(width: 4),
                Text(
                  '#${race.userPlace}/${race.totalRunners}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: cs.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (delta != 0) ...[
                  const SizedBox(width: 4),
                  Text(
                    delta > 0 ? '▲+$delta' : '▼$delta',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: delta > 0 ? Colors.greenAccent : cs.error,
                    ),
                  ),
                ],
                const SizedBox(width: 4),
                Icon(Icons.unfold_more, size: 14, color: cs.primary),
              ],
            ),
          ),
        ),
      );
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: cs.primaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.emoji_events,
                    size: 14,
                    color: cs.onPrimaryContainer,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '#${race.userPlace}/${race.totalRunners}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: cs.onPrimaryContainer,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            if (delta != 0) ...[
              const SizedBox(width: 6),
              Text(
                delta > 0 ? '▲+$delta' : '▼$delta',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: delta > 0 ? Colors.greenAccent : cs.error,
                ),
              ),
            ],
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                ahead != null
                    ? '↑ ${ahead.name} (+$aheadGapM m)'
                    : (behind != null
                          ? tx(
                              'Prowadzisz! ↓ +$behindGapM m',
                              'Leading! ↓ +$behindGapM m',
                            )
                          : tx('Wyścig aktywny', 'Race active')),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
            if (onToggleMinimize != null)
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                tooltip: tx('Zmniejsz', 'Minimize'),
                icon: Icon(
                  Icons.unfold_less,
                  size: 18,
                  color: cs.onSurfaceVariant,
                ),
                onPressed: onToggleMinimize,
              ),
            Icon(Icons.chevron_right, size: 18, color: cs.primary),
          ],
        ),
      ),
    );
  }
}

class LiveRankingDetail extends StatelessWidget {
  final LiveRaceEngine race;
  final bool compact;
  const LiveRankingDetail({
    super.key,
    required this.race,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ValueListenableBuilder<int>(
        valueListenable: NativeCore.instance.pulse,
        builder: (context, _, _) => _buildDetail(context),
      ),
    );
  }

  Widget _buildDetail(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final list = race.standings;
    if (list.isEmpty) {
      return Text(
        tx('Ranking na żywo nie jest aktywny.', 'Live ranking is not active.'),
        style: TextStyle(color: cs.onSurfaceVariant),
      );
    }

    final userIdx = (race.userPlace - 1).clamp(0, list.length - 1);
    final userDist = list[userIdx].distanceM;
    final leaderDist = list.first.distanceM;
    final spanM = (leaderDist - list.last.distanceM).clamp(20.0, 50000.0);

    final radius = compact ? 1 : 2;
    final shownIndices = <int>{0};
    for (var i = userIdx - radius; i <= userIdx + radius; i++) {
      if (i >= 0 && i < list.length) shownIndices.add(i);
    }
    if (compact && shownIndices.length < 4 && list.length >= 4) {
      if (userIdx == list.length - 1 && userIdx - 2 >= 0) {
        shownIndices.add(userIdx - 2);
      } else if (userIdx == 0 && 2 < list.length) {
        shownIndices.add(2);
      }
    }
    final sortedIndices = <int>[];
    for (final index in shownIndices) {
      sortedIndices.add(index);
    }
    sortedIndices.sort();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              tx(
                'Miejsce ${race.userPlace} z ${race.totalRunners}',
                'Place ${race.userPlace} of ${race.totalRunners}',
              ),
              style: TextStyle(
                fontSize: compact ? 15 : 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              'Top ${(100 - race.percentile).round().clamp(1, 100)}%',
              style: TextStyle(
                fontSize: compact ? 12 : 13,
                fontWeight: FontWeight.w700,
                color: cs.primary,
              ),
            ),
          ],
        ),
        SizedBox(height: compact ? 4 : 8),
        SizedBox(
          height: compact ? 16 : 22,
          child: LayoutBuilder(
            builder: (context, c) {
              final w = c.maxWidth - 14;
              return Stack(
                alignment: Alignment.centerLeft,
                children: [
                  Container(
                    height: 5,
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  for (final r in list)
                    if (!r.isUser)
                      Positioned(
                        left:
                            ((r.distanceM - list.last.distanceM) / spanM).clamp(
                              0.0,
                              1.0,
                            ) *
                            w,
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: r.isGhost
                                ? Colors.amberAccent
                                : cs.onSurfaceVariant.withValues(alpha: 0.6),
                          ),
                        ),
                      ),
                  Positioned(
                    left:
                        ((userDist - list.last.distanceM) / spanM).clamp(
                          0.0,
                          1.0,
                        ) *
                        w,
                    child: Container(
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: cs.primary,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        SizedBox(height: compact ? 4 : 8),
        for (var k = 0; k < sortedIndices.length; k++) ...[
          if (k > 0 && sortedIndices[k] - sortedIndices[k - 1] > 1)
            Text(
              '• • •',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 9,
                height: 1.1,
                color: cs.onSurfaceVariant,
              ),
            ),
          _RunnerRow(
            runner: list[sortedIndices[k]],
            userDistM: userDist,
            cs: cs,
            compact: compact,
          ),
        ],
      ],
    );
  }
}

class _RunnerRow extends StatelessWidget {
  final RaceRunner runner;
  final double userDistM;
  final ColorScheme cs;
  final bool compact;
  const _RunnerRow({
    required this.runner,
    required this.userDistM,
    required this.cs,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final gap = (runner.distanceM - userDistM).round();
    final gapStr = runner.isUser
        ? '${(runner.distanceM / 1000).toStringAsFixed(2)} km'
        : (gap >= 0 ? '+$gap m' : '$gap m');

    return Container(
      margin: EdgeInsets.symmetric(vertical: compact ? 1.5 : 2),
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: compact ? 3.5 : 5),
      decoration: BoxDecoration(
        color: runner.isUser
            ? cs.primaryContainer.withValues(alpha: 0.75)
            : cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: runner.isUser
            ? Border.all(color: cs.primary, width: 1.5)
            : null,
      ),
      child: Row(
        children: [
          SizedBox(
            width: 26,
            child: Text(
              '#${runner.place}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: runner.isUser ? cs.onPrimaryContainer : cs.primary,
              ),
            ),
          ),
          Text(runner.avatar, style: TextStyle(fontSize: compact ? 12 : 13)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              runner.name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 12 : 12.5,
                fontWeight: runner.isUser ? FontWeight.w800 : FontWeight.w600,
                color: runner.isUser ? cs.onPrimaryContainer : cs.onSurface,
              ),
            ),
          ),
          Text(
            '${runner.currentSpeedKmh.toStringAsFixed(1)} km/h',
            style: TextStyle(
              fontSize: 11,
              color: runner.isUser
                  ? cs.onPrimaryContainer.withValues(alpha: 0.85)
                  : cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 58,
            child: Text(
              gapStr,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: runner.isUser
                    ? cs.onPrimaryContainer
                    : (gap > 0 ? Colors.orangeAccent : Colors.greenAccent),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class LeaderboardScreen extends StatelessWidget {
  final List<WorkoutSession> sessions;
  final String userName;

  const LeaderboardScreen({
    super.key,
    required this.sessions,
    required this.userName,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final league = computeLeagueInfo(sessions, userName: userName);
    final prs = computeDistancePrs(sessions);
    final raced = <WorkoutSession>[];
    final sessionCount = sessions.length;
    for (int i = 0; i < sessionCount && raced.length < 5; ++i) {
      final session = sessions[i];
      if (session.rankPlace != null && session.rankTotal != null) {
        raced.add(session);
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(tx('Ranking i Liga', 'Ranking & League'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            league.tierBadge,
                            style: const TextStyle(fontSize: 34),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  league.tierName,
                                  style: Theme.of(context).textTheme.titleLarge
                                      ?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        color: league.tierColor,
                                      ),
                                ),
                                Text(
                                  tx(
                                    'Miejsce w lidze tygodnia: #${league.rankInLeague} / ${league.leagueSize}',
                                    'Weekly league rank: #${league.rankInLeague} / ${league.leagueSize}',
                                  ),
                                  style: TextStyle(color: cs.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                '${league.weeklyKm.toStringAsFixed(1)} km',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                tx('ten tydzień', 'this week'),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      if (league.nextTierName != null &&
                          league.nextTierKm != null) ...[
                        const SizedBox(height: 12),
                        LinearProgressIndicator(
                          value: (league.weeklyKm / league.nextTierKm!).clamp(
                            0.0,
                            1.0,
                          ),
                          minHeight: 7,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          tx(
                            'Do ligi ${league.nextTierName}: jeszcze ${(league.nextTierKm! - league.weeklyKm).clamp(0, 999).toStringAsFixed(1)} km w tym tygodniu',
                            'To ${league.nextTierName} League: ${(league.nextTierKm! - league.weeklyKm).clamp(0, 999).toStringAsFixed(1)} km left this week',
                          ),
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                tx('Rekordy dystansowe (PR)', 'Distance Personal Records'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              if (prs.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      tx(
                        'Przebiegnij minimum 1 km, aby odblokować pierwsze rekordy czasowe.',
                        'Run at least 1 km to unlock your first distance records.',
                      ),
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ),
                )
              else
                GridView(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 200,
                    mainAxisExtent: 92,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                  ),
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    for (final pr in prs)
                      Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.timer,
                                    size: 14,
                                    color: cs.primary,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    '${pr.targetKm.toStringAsFixed(0)} km PR',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                fmtDuration(pr.bestSec),
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              Text(
                                '${fmtPace(pr.paceMinPerKm)} /km',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: cs.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              if (raced.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  tx('Ostatnie wyścigi w stawce', 'Recent Live Race Results'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Card(
                  child: Column(
                    children: [
                      for (final s in raced)
                        ListTile(
                          dense: true,
                          leading: CircleAvatar(
                            radius: 16,
                            backgroundColor: cs.primaryContainer,
                            child: Text(
                              '#${s.rankPlace}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: cs.onPrimaryContainer,
                              ),
                            ),
                          ),
                          title: Text(
                            '${s.distanceKm.toStringAsFixed(2)} km · ${fmtDuration(s.durationSec)}',
                          ),
                          subtitle: Text(s.title),
                          trailing: Text(
                            '${s.rankPlace}/${s.rankTotal}',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: cs.primary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Text(
                tx('Tabela ligi tygodnia', 'Weekly League Standings'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Card(
                child: Column(
                  children: [
                    for (final e in league.table)
                      Container(
                        color: e.isUser
                            ? cs.primaryContainer.withValues(alpha: 0.45)
                            : null,
                        child: ListTile(
                          dense: true,
                          leading: SizedBox(
                            width: 34,
                            child: Text(
                              e.rank == 1
                                  ? '🥇'
                                  : e.rank == 2
                                  ? '🥈'
                                  : e.rank == 3
                                  ? '🥉'
                                  : '#${e.rank}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: e.rank <= 3 ? 17 : 13,
                                color: e.isUser
                                    ? cs.primary
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          title: Row(
                            children: [
                              Text(e.avatar),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  e.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: e.isUser
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          trailing: Text(
                            '${e.weeklyKm.toStringAsFixed(1)} km',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: e.isUser ? cs.primary : cs.onSurface,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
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
}
