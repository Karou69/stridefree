// Stan aplikacji: ustawienia (z sekretami w kopii .json), programy, historia, chmura, urządzenia, ranking i trening.
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'ai_generator.dart';
import 'background.dart';
import 'ble_trace.dart';
import 'tflite_coach.dart';
import 'device_manager.dart';
import 'devices.dart';
import 'github_sync.dart';
import 'l10n.dart';
import 'models.dart';
import 'native_core.dart';
import 'ranking.dart';
import 'ui_scale.dart';

late SharedPreferences prefs;

@pragma('vm:align-loops')
String _encodeHistoryJson(List<WorkoutSession> list) {
  final len = list.length;
  final serialized = List<Map<String, dynamic>>.filled(
    len,
    const <String, dynamic>{},
    growable: false,
  );
  for (int i = 0; i < len; ++i) {
    serialized[i] = list[i].toJson();
  }
  return jsonEncode(serialized);
}

Future<String> _encodeHistoryInIsolate(List<WorkoutSession> snapshot) =>
    Isolate.run(() => _encodeHistoryJson(snapshot));

// ---------------------------------------------------------------------------
class SettingsStore extends ChangeNotifier {
  int _revision = 0;
  int get revision => _revision;

  @override
  void notifyListeners() {
    _revision++;
    super.notifyListeners();
  }

  double weightKg = prefs.getDouble('weight') ?? 75;
  double heightCm = prefs.getDouble('height') ?? 170;
  int age = prefs.getInt('age') ?? 30;
  double speedLimit = prefs.getDouble('speedLimit') ?? 16;
  double speedStep = prefs.getDouble('speedStep') ?? 0.5;
  double weeklyGoalKm = prefs.getDouble('weeklyGoal') ?? 20;
  int stepGoal = prefs.getInt('stepGoal') ?? 10000;
  bool fitshowMiles = prefs.getBool('fsMiles') ?? false;
  bool preferFitShow = prefs.getBool('fsPrefer') ?? false;
  bool showHeartRate = prefs.getBool('showHr') ?? true;
  bool smoothSpeedRamp = prefs.getBool('smoothRamp') ?? true;
  double speedCalibration =
      (prefs.getDouble('speedCal') ?? defaultTreadmillSpeedCalibration).clamp(
        0.80,
        1.20,
      );

  // Ranking / Wyścig na żywo
  String runnerName = prefs.getString('runnerName') ?? '';
  bool rankingEnabled = prefs.getBool('rankEnabled') ?? true;
  RaceDifficulty raceDifficulty =
      RaceDifficulty.values[(prefs.getInt('rankDiff') ?? 0).clamp(
        0,
        RaceDifficulty.values.length - 1,
      )];
  int racePackSize = (prefs.getInt('rankPack') ?? 20).clamp(6, 50);
  bool rankingIncludeGhosts = prefs.getBool('rankGhosts') ?? true;

  String aiProvider = prefs.getString('aiProv') ?? 'gemini';
  String aiApiKey = prefs.getString('aiKey') ?? '';
  String aiModel = prefs.getString('aiModel') ?? '';
  String aiBaseUrl = prefs.getString('aiUrl') ?? '';

  bool useTfLiteCoach = prefs.getBool('tfliteCoach') ?? false;
  bool allowOverMaxSpeed = prefs.getBool('allowOverMaxSpeed') ?? false;

  /// 0 = Auto (tablet większy, telefon 100%), inaczej ręczne 80–200%.
  /// Celowo poza backupem/sync: DPI jest właściwością urządzenia.
  int uiScalePercent = UiScale.normalizePercent(
    prefs.getInt('uiScalePct') ?? 0,
  );

  void setUiScalePercent(int percent) {
    final next = UiScale.normalizePercent(percent);
    if (next == uiScalePercent) return;
    prefs.setInt('uiScalePct', uiScalePercent = next);
    notifyListeners();
  }

  void setAllowOverMaxSpeed(bool v) {
    allowOverMaxSpeed = v;
    prefs.setBool('allowOverMaxSpeed', v);
    notifyListeners();
  }

  void setTfLiteCoach(bool v) {
    useTfLiteCoach = v;
    prefs.setBool('tfliteCoach', v);
    notifyListeners();
  }

  String ghRepo = prefs.getString('ghRepo') ?? '';
  String ghToken = prefs.getString('ghToken') ?? '';
  bool ghAutoSync = prefs.getBool('ghAuto') ?? false;
  String ghLastSync = prefs.getString('ghLast') ?? '';

  void setRanking({
    String? name,
    bool? enabled,
    RaceDifficulty? difficulty,
    int? packSize,
    bool? includeGhosts,
  }) {
    var changed = false;
    if (name != null && name != runnerName) {
      prefs.setString('runnerName', runnerName = name);
      changed = true;
    }
    if (enabled != null && enabled != rankingEnabled) {
      prefs.setBool('rankEnabled', rankingEnabled = enabled);
      changed = true;
    }
    if (difficulty != null && difficulty != raceDifficulty) {
      raceDifficulty = difficulty;
      prefs.setInt('rankDiff', difficulty.index);
      changed = true;
    }
    if (packSize != null) {
      final clamped = packSize.clamp(6, 50);
      if (clamped != racePackSize) {
        racePackSize = clamped;
        prefs.setInt('rankPack', racePackSize);
        changed = true;
      }
    }
    if (includeGhosts != null && includeGhosts != rankingIncludeGhosts) {
      prefs.setBool('rankGhosts', rankingIncludeGhosts = includeGhosts);
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void setAi({
    String? provider,
    String? apiKey,
    String? model,
    String? baseUrl,
  }) {
    var changed = false;
    if (provider != null && provider != aiProvider) {
      prefs.setString('aiProv', aiProvider = provider);
      changed = true;
    }
    if (apiKey != null && apiKey != aiApiKey) {
      prefs.setString('aiKey', aiApiKey = apiKey);
      changed = true;
    }
    if (model != null && model != aiModel) {
      prefs.setString('aiModel', aiModel = model);
      changed = true;
    }
    if (baseUrl != null && baseUrl != aiBaseUrl) {
      prefs.setString('aiUrl', aiBaseUrl = baseUrl);
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void setGitHub({
    String? repo,
    String? token,
    bool? autoSync,
    String? lastSync,
  }) {
    var changed = false;
    if (repo != null && repo != ghRepo) {
      prefs.setString('ghRepo', ghRepo = repo);
      changed = true;
    }
    if (token != null && token != ghToken) {
      prefs.setString('ghToken', ghToken = token);
      changed = true;
    }
    if (autoSync != null && autoSync != ghAutoSync) {
      prefs.setBool('ghAuto', ghAutoSync = autoSync);
      changed = true;
    }
    if (lastSync != null && lastSync != ghLastSync) {
      prefs.setString('ghLast', ghLastSync = lastSync);
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void setStepGoal(int v) {
    final clamped = v.clamp(1000, 50000);
    if (clamped == stepGoal) return;
    prefs.setInt('stepGoal', stepGoal = clamped);
    notifyListeners();
  }

  void setShowHeartRate(bool v) {
    if (v == showHeartRate) return;
    prefs.setBool('showHr', showHeartRate = v);
    notifyListeners();
  }

  void setSmoothSpeedRamp(bool v) {
    if (v == smoothSpeedRamp) return;
    prefs.setBool('smoothRamp', smoothSpeedRamp = v);
    notifyListeners();
  }

  void setSpeedCalibration(double v) {
    final clamped = v.clamp(0.80, 1.20);
    if ((clamped - speedCalibration).abs() < 0.0001) return;
    prefs.setDouble('speedCal', speedCalibration = clamped);
    notifyListeners();
  }

  String language = switch (prefs.getString('lang')) {
    'tr' || 'pl' => 'pl',
    'en' => 'en',
    _ => 'system',
  };

  void applyLanguage() {
    langOverride = switch (language) {
      'pl' => AppLang.pl,
      'en' => AppLang.en,
      _ => null,
    };
  }

  void setLanguage(String v) {
    if (v == language) return;
    prefs.setString('lang', language = v);
    applyLanguage();
    notifyListeners();
  }

  bool manualInclineEnabled = prefs.getBool('manIncEnabled') ?? false;
  bool manualInclineActive = prefs.getBool('manIncActive') ?? true;
  double manualInclinePct = prefs.getDouble('manIncPct') ?? 5;

  double? get manualIncline =>
      manualInclineEnabled && manualInclineActive ? manualInclinePct : null;

  void setFitShow({bool? miles, bool? prefer}) {
    var changed = false;
    if (miles != null && miles != fitshowMiles) {
      prefs.setBool('fsMiles', fitshowMiles = miles);
      changed = true;
    }
    if (prefer != null && prefer != preferFitShow) {
      prefs.setBool('fsPrefer', preferFitShow = prefer);
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void setManualIncline({bool? enabled, bool? active, double? pct}) {
    var changed = false;
    if (enabled != null && enabled != manualInclineEnabled) {
      prefs.setBool('manIncEnabled', manualInclineEnabled = enabled);
      changed = true;
    }
    if (active != null && active != manualInclineActive) {
      prefs.setBool('manIncActive', manualInclineActive = active);
      changed = true;
    }
    if (pct != null && pct != manualInclinePct) {
      prefs.setDouble('manIncPct', manualInclinePct = pct);
      changed = true;
    }
    if (changed) notifyListeners();
  }

  int get maxHr => (220 - age).clamp(110, 220);

  Map<String, dynamic> toJson({bool includeSecrets = true}) => {
    'weight': weightKg,
    'height': heightCm,
    'age': age,
    'speedLimit': speedLimit,
    'speedStep': speedStep,
    'weeklyGoal': weeklyGoalKm,
    'stepGoal': stepGoal,
    'manIncEnabled': manualInclineEnabled,
    'manIncPct': manualInclinePct,
    'smoothRamp': smoothSpeedRamp,
    'speedCal': speedCalibration,
    'runnerName': runnerName,
    'rankEnabled': rankingEnabled,
    'rankDiff': raceDifficulty.index,
    'rankPack': racePackSize,
    'rankGhosts': rankingIncludeGhosts,
    if (includeSecrets) ...{
      'aiProv': aiProvider,
      'aiKey': aiApiKey,
      'aiModel': aiModel,
      'aiUrl': aiBaseUrl,
      'ghRepo': ghRepo,
      'ghToken': ghToken,
      'ghAuto': ghAutoSync,
    },
  };

  void restore(Map<String, dynamic> j) {
    double? d(String k) => (j[k] as num?)?.toDouble();
    if (j['manIncEnabled'] is bool) {
      prefs.setBool(
        'manIncEnabled',
        manualInclineEnabled = j['manIncEnabled'] as bool,
      );
    }
    final incPct = d('manIncPct');
    if (incPct != null) prefs.setDouble('manIncPct', manualInclinePct = incPct);
    if (j['smoothRamp'] is bool) {
      prefs.setBool('smoothRamp', smoothSpeedRamp = j['smoothRamp'] as bool);
    }
    final cal = d('speedCal');
    if (cal != null) {
      prefs.setDouble('speedCal', speedCalibration = cal.clamp(0.80, 1.20));
    }
    if (j['stepGoal'] is num) {
      prefs.setInt(
        'stepGoal',
        stepGoal = (j['stepGoal'] as num).toInt().clamp(1000, 50000),
      );
    }
    if (j['runnerName'] is String) {
      prefs.setString('runnerName', runnerName = j['runnerName'] as String);
    }
    if (j['rankEnabled'] is bool) {
      prefs.setBool('rankEnabled', rankingEnabled = j['rankEnabled'] as bool);
    }
    if (j['rankDiff'] is num) {
      raceDifficulty =
          RaceDifficulty.values[(j['rankDiff'] as num).toInt().clamp(
            0,
            RaceDifficulty.values.length - 1,
          )];
      prefs.setInt('rankDiff', raceDifficulty.index);
    }
    if (j['rankPack'] is num) {
      prefs.setInt(
        'rankPack',
        racePackSize = (j['rankPack'] as num).toInt().clamp(6, 50),
      );
    }
    if (j['rankGhosts'] is bool) {
      prefs.setBool(
        'rankGhosts',
        rankingIncludeGhosts = j['rankGhosts'] as bool,
      );
    }
    if (j['aiProv'] is String) {
      prefs.setString('aiProv', aiProvider = j['aiProv'] as String);
    }
    if (j['aiKey'] is String) {
      prefs.setString('aiKey', aiApiKey = j['aiKey'] as String);
    }
    if (j['aiModel'] is String) {
      prefs.setString('aiModel', aiModel = j['aiModel'] as String);
    }
    if (j['aiUrl'] is String) {
      prefs.setString('aiUrl', aiBaseUrl = j['aiUrl'] as String);
    }
    if (j['ghRepo'] is String) {
      prefs.setString('ghRepo', ghRepo = j['ghRepo'] as String);
    }
    if (j['ghToken'] is String) {
      prefs.setString('ghToken', ghToken = j['ghToken'] as String);
    }
    if (j['ghAuto'] is bool) {
      prefs.setBool('ghAuto', ghAutoSync = j['ghAuto'] as bool);
    }
    final w = d('weight');
    if (w != null) prefs.setDouble('weight', weightKg = w);
    final h = d('height');
    if (h != null) prefs.setDouble('height', heightCm = h);
    if (j['age'] is num) {
      prefs.setInt('age', age = (j['age'] as num).toInt());
    }
    final lim = d('speedLimit');
    if (lim != null) prefs.setDouble('speedLimit', speedLimit = lim);
    final st = d('speedStep');
    if (st != null) prefs.setDouble('speedStep', speedStep = st);
    final wk = d('weeklyGoal');
    if (wk != null) prefs.setDouble('weeklyGoal', weeklyGoalKm = wk);
    notifyListeners();
  }

  void update({
    double? weight,
    double? height,
    int? age,
    double? limit,
    double? step,
    double? weekly,
  }) {
    var changed = false;
    if (weight != null && weight != weightKg) {
      prefs.setDouble('weight', weightKg = weight);
      changed = true;
    }
    if (height != null && height != heightCm) {
      prefs.setDouble('height', heightCm = height);
      changed = true;
    }
    if (age != null && age != this.age) {
      prefs.setInt('age', this.age = age);
      changed = true;
    }
    if (limit != null && limit != speedLimit) {
      prefs.setDouble('speedLimit', speedLimit = limit);
      changed = true;
    }
    if (step != null && step != speedStep) {
      prefs.setDouble('speedStep', speedStep = step);
      changed = true;
    }
    if (weekly != null && weekly != weeklyGoalKm) {
      prefs.setDouble('weeklyGoal', weeklyGoalKm = weekly);
      changed = true;
    }
    if (changed) notifyListeners();
  }

  int hrZone(int? hr) {
    if (hr == null || hr <= 0) return 0;
    final p = hr / maxHr;
    if (p < 0.6) return 1;
    if (p < 0.7) return 2;
    if (p < 0.8) return 3;
    if (p < 0.9) return 4;
    return 5;
  }
}

// ---------------------------------------------------------------------------
class ProgramStore extends ChangeNotifier {
  int _revision = 0;
  int get revision => _revision;

  @override
  void notifyListeners() {
    _revision++;
    super.notifyListeners();
  }

  final List<WorkoutProgram> custom = [];

  ProgramStore() {
    final raw = prefs.getString('programs');
    if (raw != null) {
      final decoded = jsonDecode(raw) as List;
      final len = decoded.length;
      for (int i = 0; i < len; ++i) {
        final entry = decoded[i];
        custom.add(
          WorkoutProgram.fromJson(Map<String, dynamic>.from(entry as Map)),
        );
      }
    }
  }

  List<WorkoutProgram> get all => [...builtInPrograms, ...custom];

  void _save() {
    final len = custom.length;
    final serialized = List<Map<String, dynamic>>.filled(
      len,
      const <String, dynamic>{},
      growable: false,
    );
    for (int i = 0; i < len; ++i) {
      serialized[i] = custom[i].toJson();
    }
    prefs.setString('programs', jsonEncode(serialized));
    notifyListeners();
  }

  void upsert(WorkoutProgram p) {
    final i = custom.indexWhere((e) => e.id == p.id);
    i >= 0 ? custom[i] = p : custom.add(p);
    _save();
  }

  void remove(String id) {
    custom.removeWhere((p) => p.id == id);
    _save();
  }

  int importMany(Iterable<WorkoutProgram> incoming) {
    final existingIds = {for (final p in custom) p.id};
    var added = 0;
    for (final p in incoming) {
      if (existingIds.add(p.id)) {
        custom.add(p);
        added++;
      }
    }
    if (added > 0) _save();
    return added;
  }
}

// ---------------------------------------------------------------------------
class HistoryStore extends ChangeNotifier {
  final List<WorkoutSession> sessions = [];

  int _revision = 0;
  int get revision => _revision;

  bool _aggDirty = true;
  double _totalKm = 0;
  double _totalKcal = 0;
  int _totalSec = 0;
  int _streakDays = 0;
  WorkoutSession? _longestRun;
  List<double>? _weekKmCache;
  DateTime? _weekMondayCache;
  LeagueInfo? _leagueCache;
  int _leagueRev = -1;
  String _leagueName = '';
  int _leagueDayKey = -1;

  bool _persisting = false;
  bool _saveQueued = false;

  HistoryStore() {
    final raw = prefs.getString('history');
    if (raw != null) {
      final decoded = jsonDecode(raw) as List;
      final len = decoded.length;
      for (int i = 0; i < len; ++i) {
        final entry = decoded[i];
        sessions.add(
          WorkoutSession.fromJson(Map<String, dynamic>.from(entry as Map)),
        );
      }
      sessions.sort((a, b) => b.start.compareTo(a.start));
    }
  }

  void _invalidate() {
    _revision++;
    _aggDirty = true;
    _weekKmCache = null;
    _leagueCache = null;
  }

  void _save() {
    _invalidate();
    notifyListeners();
    unawaited(_persist());
  }

  Future<void> _persist() async {
    if (_persisting) {
      _saveQueued = true;
      return;
    }
    _persisting = true;
    try {
      do {
        _saveQueued = false;
        final snapshot = List<WorkoutSession>.of(sessions);
        final encoded = (!kIsWeb && snapshot.length >= 20)
            ? await _encodeHistoryInIsolate(snapshot)
            : _encodeHistoryJson(snapshot);
        await prefs.setString('history', encoded);
      } while (_saveQueued);
    } finally {
      _persisting = false;
    }
  }

  void add(WorkoutSession s) {
    if (sessions.isEmpty || !s.start.isBefore(sessions.first.start)) {
      sessions.insert(0, s);
    } else {
      final idx = sessions.indexWhere((e) => !e.start.isAfter(s.start));
      sessions.insert(idx == -1 ? sessions.length : idx, s);
    }
    _save();
  }

  void updateSession(WorkoutSession updated) {
    final idx = sessions.indexWhere((s) => s.id == updated.id);
    if (idx < 0) return;
    sessions[idx] = updated;
    _save();
  }

  void remove(String id) {
    sessions.removeWhere((s) => s.id == id);
    _save();
  }

  static int _dayBucket(DateTime t) =>
      DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch ~/ 86400000;

  static ({List<WorkoutSession> merged, int added, bool enriched})
  mergeSessions(List<WorkoutSession> base, Iterable<WorkoutSession> incoming) {
    final out = List<WorkoutSession>.of(base);
    final byDay = <int, List<int>>{};
    for (var i = 0; i < out.length; i++) {
      (byDay[_dayBucket(out[i].start)] ??= []).add(i);
    }

    var added = 0;
    var enriched = false;
    for (final s in incoming) {
      final b = _dayBucket(s.start);
      int? dupIdx;
      for (var d = b - 1; d <= b + 1 && dupIdx == null; d++) {
        final indices = byDay[d];
        if (indices == null) continue;
        for (final idx in indices) {
          final e = out[idx];
          if (e.start.difference(s.start).inSeconds.abs() < 120 &&
              (e.durationSec - s.durationSec).abs() < 120) {
            dupIdx = idx;
            break;
          }
        }
      }
      if (dupIdx != null) {
        final cur = out[dupIdx];
        if ((cur.aiSummary == null && s.aiSummary != null) ||
            (cur.rankPlace == null && s.rankPlace != null) ||
            (!cur.aiCoached && s.aiCoached)) {
          out[dupIdx] = cur.copyWith(
            aiSummary: cur.aiSummary ?? s.aiSummary,
            rankPlace: cur.rankPlace ?? s.rankPlace,
            rankTotal: cur.rankTotal ?? s.rankTotal,
            aiCoached: cur.aiCoached || s.aiCoached,
          );
          enriched = true;
        }
        continue;
      }
      out.add(s);
      (byDay[b] ??= []).add(out.length - 1);
      added++;
    }
    if (added > 0) {
      out.sort((a, b) => b.start.compareTo(a.start));
    }
    return (merged: out, added: added, enriched: enriched);
  }

  int importMany(Iterable<WorkoutSession> incoming) {
    final res = mergeSessions(sessions, incoming);
    if (res.added > 0 || res.enriched) {
      sessions
        ..clear()
        ..addAll(res.merged);
      _save();
    }
    return res.added;
  }

  void _ensureAggregates() {
    if (!_aggDirty) return;
    _aggDirty = false;
    var km = 0.0;
    var kcal = 0.0;
    var sec = 0;
    WorkoutSession? best;
    final activeDays = <int>{};

    for (final s in sessions) {
      km += s.distanceKm;
      kcal += s.kcal;
      sec += s.durationSec;
      if (best == null || s.distanceKm > best.distanceKm) best = s;
      activeDays.add((s.start.year << 9) | (s.start.month << 5) | s.start.day);
    }

    _totalKm = km;
    _totalKcal = kcal;
    _totalSec = sec;
    _longestRun = best;

    if (activeDays.isEmpty) {
      _streakDays = 0;
    } else {
      var day = DateTime.now();
      day = DateTime(day.year, day.month, day.day);
      int key(DateTime d) => (d.year << 9) | (d.month << 5) | d.day;
      if (!activeDays.contains(key(day))) {
        day = day.subtract(const Duration(days: 1));
      }
      var streak = 0;
      while (activeDays.contains(key(day))) {
        streak++;
        day = day.subtract(const Duration(days: 1));
      }
      _streakDays = streak;
    }
  }

  List<double> thisWeekKm() {
    final now = DateTime.now();
    final monday = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(Duration(days: now.weekday - 1));
    if (_weekKmCache != null && _weekMondayCache == monday) {
      return _weekKmCache!;
    }
    final end = DateTime(monday.year, monday.month, monday.day + 7);
    final out = List<double>.filled(7, 0);
    for (final s in sessions) {
      if (s.start.isBefore(monday)) break;
      if (s.start.isBefore(end)) {
        out[s.start.weekday - 1] += s.distanceKm;
      }
    }
    _weekMondayCache = monday;
    return _weekKmCache = out;
  }

  LeagueInfo leagueInfo(String userName) {
    final now = DateTime.now();
    final dk = (now.year << 9) | (now.month << 5) | now.day;
    if (_leagueCache != null &&
        _leagueRev == _revision &&
        _leagueName == userName &&
        _leagueDayKey == dk) {
      return _leagueCache!;
    }
    _leagueRev = _revision;
    _leagueName = userName;
    _leagueDayKey = dk;
    return _leagueCache = computeLeagueInfo(sessions, userName: userName);
  }

  double get totalKm {
    _ensureAggregates();
    return _totalKm;
  }

  double get totalKcal {
    _ensureAggregates();
    return _totalKcal;
  }

  int get totalSec {
    _ensureAggregates();
    return _totalSec;
  }

  int get streakDays {
    _ensureAggregates();
    return _streakDays;
  }

  WorkoutSession? get longestRun {
    _ensureAggregates();
    return _longestRun;
  }
}

Future<GitHubSyncResult> runCloudSync(
  SettingsStore settings,
  HistoryStore history,
  ProgramStore programs, {
  bool push = true,
}) async {
  final res = await syncWithGitHub(
    repo: settings.ghRepo,
    token: settings.ghToken,
    localSessions: history.sessions,
    localPrograms: programs.custom,
    localSettings: settings.toJson(includeSecrets: false),
    onMergeSessions: history.importMany,
    onMergePrograms: programs.importMany,
    push: push,
  );
  final now = DateTime.now();
  final stamp =
      '${now.day}.${now.month.toString().padLeft(2, '0')} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  settings.setGitHub(lastSync: stamp);
  return res;
}

// ---------------------------------------------------------------------------
enum RunState { idle, countdown, running, paused }

const _kActiveWorkout = 'activeWorkout';
final bool _isAndroid = defaultTargetPlatform == TargetPlatform.android;

class WorkoutController extends ChangeNotifier {
  final BleDeviceManager dev;
  final SettingsStore settings;
  final HistoryStore history;
  final ProgramStore? programs;
  late final AppLifecycleListener _lifecycle;

  final LiveRaceEngine race = LiveRaceEngine();

  bool _screenVisible = true;

  void _onLifecycleShown() {
    if (_screenVisible) return;
    _screenVisible = true;
    if (active) WakelockPlus.enable().catchError((_) {});
    _publishNotification(force: true);
  }

  void _onLifecycleHidden() {
    if (!_screenVisible) return;
    _screenVisible = false;
    // Ekran nie musi świecić, gdy aplikacja jest w tle; foreground
    // service nadal trzyma proces/BLE, a powiadomienie pokazuje stan.
    WakelockPlus.disable().catchError((_) {});
    _autosave();
    _publishNotification(force: true);
  }

  WorkoutController(this.dev, this.settings, this.history, {this.programs}) {
    _lifecycle = AppLifecycleListener(
      onShow: () {
        BleTrace.marker(
          'app_lifecycle_onShow',
          detail: 'state=$state active=$active',
        );
        _onLifecycleShown();
      },
      onResume: () {
        BleTrace.marker(
          'app_lifecycle_onResume',
          detail: 'state=$state active=$active',
        );
        _onLifecycleShown();
      },
      onHide: () {
        BleTrace.marker(
          'app_lifecycle_onHide',
          detail: 'state=$state active=$active',
        );
        _onLifecycleHidden();
      },
      onPause: () {
        BleTrace.marker(
          'app_lifecycle_onPause',
          detail: 'state=$state active=$active',
        );
        _onLifecycleHidden();
      },
      onDetach: () {
        BleTrace.marker(
          'app_lifecycle_onDetach',
          detail: 'state=$state active=$active',
        );
        _autosave();
        BleTrace.instance.flush();
      },
    );
  }

  RunState state = RunState.idle;
  int countdown = 0;
  int _runSeq = 0;
  WorkoutProgram? program;
  Goal goal = Goal.none;
  List<int> _segmentEnds = const [];

  int elapsed = 0;
  double distanceM = 0;
  double kcal = 0;
  double elevationM = 0;
  double steps = 0;
  double maxSpeed = 0;
  double targetSpeed = 0;
  double targetIncline = 0;
  int segmentIndex = -1;
  final List<double> speedSamples = [];
  final List<int> hrSamples = [];
  double _hrSum = 0, _hrWeight = 0;
  int _maxHr = 0;

  double _commandedSpeed = 0;
  double _lastSentSpeed = -1;
  double _lastSentIncline = double.nan;
  bool _waitingResumeRamp = false;
  bool _hardwareControlSuspended = false;
  int _resumeWaitUntilMs = -1;
  bool _disposed = false;
  bool _appActionInFlight = false;
  Timer? _stopRetryTimer;

  int _nextHrAdjustAt = 45;
  int _manualSpeedHoldUntil = 0;
  bool _usedExternalBand = false;
  final HardwareResumeDetector _hardwareResumeDetector =
      HardwareResumeDetector();

  bool pausedByDisconnect = false;
  bool pausedByHardware = false;
  bool pausedBySafetyKey = false;
  int _zeroSpeedSec = 0;

  // Nadzór AI na żywo
  String aiCoachMessage = '';
  String aiCoachMode = 'warmup';
  bool aiCoachAuto = true;
  bool aiCoachBusy = false;
  bool aiCoachOffline = false;
  final List<String> aiCoachLog = [];
  TfLiteCoach? _tfliteCoach;
  int _nextAiCheckAt = 0;
  bool _aiCheckInFlight = false;
  String? _userManualNote;
  String? _userAiRequest;
  String? _cachedAiContext;
  int _lastSafetyHrTriggerAt = -99;
  int? _hrSamplePrev;
  int _hrTrendAt = 0;
  int _hrTrendBpmPerMin = 0;

  Timer? _timer;
  StreamSubscription? _dataSub;
  int? _lastDeviceDist;
  bool _usingDeviceDist = false;
  int? _lastDeviceElapsed;
  int _lastDataAtMs = -1;

  static const _gapThreshold = 15.0;
  double _pendingGap = 0;
  double _lastV = 0, _lastInc = 0;
  int? _lastDeviceSteps;
  bool _usingDeviceSteps = false;
  DateTime? _startTime;

  double _accumSec = 0;
  static final Stopwatch _clock = Stopwatch()..start();
  int _runningSinceMs = -1;
  int _lastTickMs = -1;
  int _lastNotificationKey = -1;
  String? _activeTitle;
  int _nextSampleAt = 5;
  int _lastSavedAt = 0;

  WorkoutSession? lastFinished;

  /// Whether the full-screen workout route is currently on top. The session
  /// itself lives in this controller, so hiding that route only minimizes
  /// the UI and never pauses or resets the workout.
  bool workoutScreenVisible = false;

  /// Set when a workout finishes while minimized, so Home can offer the
  /// summary instead of silently dropping the user back into the app.
  bool workoutSummaryPending = false;

  bool get workoutMinimized => active && !workoutScreenVisible;

  void setWorkoutScreenVisible(bool visible) {
    BleTrace.marker(
      visible ? 'workout_screen_shown' : 'workout_minimized',
      detail: 'state=$state active=$active elapsed=$elapsed',
    );
    if (workoutScreenVisible == visible) return;
    workoutScreenVisible = visible;
    notifyListeners();
  }

  void clearWorkoutSummaryPending() {
    if (!workoutSummaryPending) return;
    workoutSummaryPending = false;
    notifyListeners();
  }

  final NativeCore _core = NativeCore.instance;
  SharedTelemetry get telemetry => _core.telemetry;

  /// Zapisuje stan w jednym wyrównanym bloku FFI i sygnalizuje tylko rewizję.
  void _publishTelemetry({
    required double v,
    required int? h,
    required double inclineNow,
    int flags = 0,
  }) {
    final f = _core.telemetry.f;
    f[FSlot.elapsed] = elapsed.toDouble();
    f[FSlot.distance] = distanceM;
    f[FSlot.speed] = v;
    f[FSlot.incline] = inclineNow;
    f[FSlot.elevation] = elevationM;
    f[FSlot.steps] = steps;
    f[FSlot.maxSpeed] = maxSpeed;
    f[FSlot.targetSpeed] = targetSpeed;
    f[FSlot.targetIncline] = targetIncline;
    f[FSlot.avgHr] = _hrWeight > 0 ? _hrSum / _hrWeight : 0;
    f[FSlot.hrTrend] = _hrTrendBpmPerMin.toDouble();
    f[FSlot.progress] = progress ?? 0;
    if (h != null && h > 0) f[FSlot.hr] = h.toDouble();
    _core.commit(
      flags:
          flags |
          (state == RunState.running
              ? RunFlags.running
              : state == RunState.paused
              ? RunFlags.paused
              : state == RunState.countdown
              ? RunFlags.countdown
              : 0) |
          (pausedBySafetyKey ? RunFlags.safetyStop : 0) |
          (pausedByDisconnect ? RunFlags.disconnect : 0) |
          (race.active ? RunFlags.raceActive : 0),
      state: state.index,
      slow: true,
    );
  }

  double get speed => (dev.last.speedKmh ?? 0) * settings.speedCalibration;
  double get incline =>
      settings.manualIncline ?? dev.last.inclinePct ?? targetIncline;
  int? get hr => dev.heartRate;
  bool get active => state != RunState.idle;
  bool get isAiSupervised => goal.type == GoalType.aiCoach;
  int get aiNextCheckInSec =>
      isAiSupervised ? (_nextAiCheckAt - elapsed).clamp(0, 600) : 0;

  double? get paceMinPerKm => speed < 0.5 ? null : 60 / speed;

  @pragma('vm:prefer-inline')
  int _elapsedNow() {
    final runMs = _runningSinceMs < 0
        ? 0
        : _clock.elapsedMilliseconds - _runningSinceMs;
    return (_accumSec + runMs / 1000).floor();
  }

  @pragma('vm:prefer-inline')
  static double _tenths(double v) => (v * 10).round() / 10;

  Segment? get currentSegment =>
      (program != null &&
          segmentIndex >= 0 &&
          segmentIndex < program!.segments.length)
      ? program!.segments[segmentIndex]
      : null;

  Segment? get nextSegment =>
      (program != null && segmentIndex + 1 < program!.segments.length)
      ? program!.segments[segmentIndex + 1]
      : null;

  int get segmentRemaining {
    if (segmentIndex < 0 || segmentIndex >= _segmentEnds.length) return 0;
    return _segmentEnds[segmentIndex] - elapsed;
  }

  double? get progress {
    if (program != null && _segmentEnds.isNotEmpty) {
      return (elapsed / _segmentEnds.last).clamp(0, 1);
    }
    return switch (goal.type) {
      GoalType.none || GoalType.hrZone => null,
      GoalType.time => (elapsed / (goal.value * 60)).clamp(0, 1),
      GoalType.aiCoach =>
        goal.value > 0 ? (elapsed / (goal.value * 60)).clamp(0, 1) : null,
      GoalType.distance => (distanceM / 1000 / goal.value).clamp(0, 1),
      GoalType.calories => (kcal / goal.value).clamp(0, 1),
    };
  }

  String get title =>
      _activeTitle ??
      program?.name ??
      (goal.type == GoalType.none
          ? tx('Swobodny bieg', 'Free Run')
          : goal.type == GoalType.hrZone
          ? '${tx('Strefa tętna', 'HR Zone')}: ${goal.label}'
          : goal.type == GoalType.aiCoach
          ? goal.label
          : '${tx('Cel', 'Goal')}: ${goal.label}');

  void _notify() {
    if (!_disposed) {
      _publishTelemetry(v: speed, h: hr, inclineNow: incline);
      notifyListeners();
    }
  }

  @pragma('vm:prefer-inline')
  void _publishNotification({bool force = false}) {
    if (!_isAndroid || !active || _disposed) return;
    final flags =
        (state == RunState.countdown
            ? WorkoutNotificationFlags.countdown
            : state == RunState.running
            ? WorkoutNotificationFlags.running
            : WorkoutNotificationFlags.paused) |
        (pausedBySafetyKey ? WorkoutNotificationFlags.safetyStop : 0) |
        (pausedByDisconnect ? WorkoutNotificationFlags.disconnected : 0) |
        (pausedByHardware ? WorkoutNotificationFlags.hardwarePaused : 0);
    final isDemo = dev.treadmill?.isDemo ?? false;
    final key = ((elapsed ~/ 5) << 10) | flags | (isDemo ? 1 << 9 : 0);
    if (!force && key == _lastNotificationKey) return;
    _lastNotificationKey = key;
    WorkoutBackground.publish(
      WorkoutNotificationSnapshot(
        title: title,
        elapsedSec: elapsed,
        distanceM: distanceM.round(),
        speedTenths: (speed * 10).round(),
        hr: hr ?? 0,
        kcal: kcal.round(),
        flags: flags,
        isDemo: isDemo,
      ),
      force: force,
    );
  }

  Future<bool> begin({WorkoutProgram? program, Goal goal = Goal.none}) =>
      startFromApp(program: program, goal: goal);

  Future<bool> startFromApp({
    WorkoutProgram? program,
    Goal goal = Goal.none,
  }) async {
    BleTrace.marker(
      'workout_start_requested',
      detail:
          'program=${program?.name} goal=$goal treadmill=${dev.treadmill?.name} active=$active state=$state',
    );
    final t = dev.treadmill;
    if (t == null || active || _disposed || _appActionInFlight) return false;
    _stopRetryTimer?.cancel();
    _stopRetryTimer = null;
    _timer?.cancel();
    _runSeq++;
    final seq = _runSeq;
    _appActionInFlight = true;
    try {
      await t.startFromApp();
    } catch (e, st) {
      BleTrace.event(
        'APP',
        'workout_start_error',
        detail: 'error=$e stack=$st',
      );
      debugPrint('Treadmill start from app error: $e');
      return false;
    } finally {
      if (seq == _runSeq) _appActionInFlight = false;
    }
    if (_disposed || seq != _runSeq || dev.treadmill != t) return false;

    this.program = program;
    this.goal = goal;
    if (program != null) {
      var acc = 0;
      _segmentEnds = [for (final s in program.segments) acc += s.durationSec];
    } else {
      _segmentEnds = const [];
    }
    _reset();
    workoutScreenVisible = false;
    workoutSummaryPending = false;
    lastFinished = null;
    WakelockPlus.enable().catchError((_) {});
    _activeTitle = title;
    state = RunState.countdown;
    countdown = 3;
    BleTrace.marker('workout_countdown_started', detail: 'title=$_activeTitle');
    _publishNotification(force: true);
    _notify();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (seq != _runSeq || state != RunState.countdown || _disposed) return;
      countdown--;
      HapticFeedback.mediumImpact();
      if (countdown <= 0) {
        _timer?.cancel();
        await _startRunning(seq);
      }
      _notify();
    });
    return true;
  }

  void _reset() {
    elapsed = 0;
    distanceM = 0;
    kcal = 0;
    elevationM = 0;
    steps = 0;
    maxSpeed = 0;
    targetSpeed = 0;
    targetIncline = 0;
    _commandedSpeed = 0;
    _lastSentSpeed = -1;
    _lastSentIncline = double.nan;
    _waitingResumeRamp = false;
    _hardwareControlSuspended = false;
    _resumeWaitUntilMs = -1;
    _nextHrAdjustAt = 45;
    _manualSpeedHoldUntil = 0;
    _usedExternalBand = dev.hrm != null;
    segmentIndex = -1;
    speedSamples.clear();
    hrSamples.clear();
    _hrSum = _hrWeight = 0;
    _maxHr = 0;
    _lastDeviceDist = null;
    _usingDeviceDist = false;
    _lastDeviceElapsed = null;
    _lastDataAtMs = -1;
    _pendingGap = 0;
    _lastV = _lastInc = 0;
    _lastDeviceSteps = null;
    _usingDeviceSteps = false;
    _accumSec = 0;
    _runningSinceMs = -1;
    _lastTickMs = -1;
    _lastNotificationKey = -1;
    _activeTitle = null;
    _nextSampleAt = 5;
    _lastSavedAt = 0;
    pausedByDisconnect = false;
    pausedByHardware = false;
    pausedBySafetyKey = false;
    _hardwareResumeDetector.reset();
    _zeroSpeedSec = 0;

    aiCoachMessage = '';
    aiCoachMode = 'warmup';
    aiCoachAuto = true;
    aiCoachBusy = false;
    aiCoachOffline = false;
    aiCoachLog.clear();
    _nextAiCheckAt = 0;
    _aiCheckInFlight = false;
    _userManualNote = null;
    _userAiRequest = null;
    _cachedAiContext = null;
    _lastSafetyHrTriggerAt = -99;
    _hrSamplePrev = null;
    _hrTrendAt = 0;
    _hrTrendBpmPerMin = 0;

    race.reset();
  }

  Future<void> _startRunning(int seq) async {
    final t = dev.treadmill;
    if (t == null || seq != _runSeq || state != RunState.countdown) {
      if (t == null) finish();
      return;
    }
    _startTime = DateTime.now();
    final nowMs = _clock.elapsedMilliseconds;
    _runningSinceMs = nowMs;
    _lastTickMs = nowMs;
    _lastDataAtMs = nowMs;
    state = RunState.running;
    BleTrace.marker(
      'workout_running_started',
      detail: 'title=$title goal=$goal',
    );
    dev.keepAlive = true;
    dev.setTrainingState(true);

    final minS = t.minSpeed;
    final effectiveMax = settings.allowOverMaxSpeed
        ? settings.speedLimit
        : t.maxSpeed;
    _commandedSpeed = speed.clamp(minS, effectiveMax);
    _lastSentSpeed = -1;

    _publishNotification(force: true);
    if (program != null) {
      _applySegment(0);
    } else if (goal.type == GoalType.hrZone) {
      await setSpeed(4.5, fromAutoCtrl: true);
    } else if (goal.type == GoalType.aiCoach) {
      await setSpeed(4.2, fromAutoCtrl: true);
      aiCoachMode = 'warmup';
      aiCoachMessage = tx(
        'Trener AI gotowy — spokojna rozgrzewka, pierwsza ocena za kilka sekund.',
        'AI Coach ready — easy warm-up, first check-in shortly.',
      );
      aiCoachLog.add('00:00 · $aiCoachMessage');
      _nextAiCheckAt = 12;
    } else {
      await setSpeed(3.0, fromAutoCtrl: true);
    }
    if (seq != _runSeq || state != RunState.running) return;

    if (settings.rankingEnabled) {
      race.start(
        userName: settings.runnerName,
        difficulty: settings.raceDifficulty,
        packSize: settings.racePackSize,
        history: history.sessions,
        initialSpeedKmh: targetSpeed > 0 ? targetSpeed : 6.0,
        includeGhosts: settings.rankingIncludeGhosts,
      );
    }

    if (settings.smoothSpeedRamp) {
      _stepSpeed(1.0);
    }
    _startProgressUpdates(seq);
    _notify();
  }

  void _onData(TreadmillData d) {
    BleTrace.event(
      'APP',
      'treadmill_data_to_workout',
      detail: 'state=$state elapsed=$elapsed data=$d',
    );
    _onTreadmillHardwareStatusChanged(d);
    if (state != RunState.running) return;

    final nowMs = _clock.elapsedMilliseconds;
    final sinceData = _lastDataAtMs < 0 ? 0.0 : (nowMs - _lastDataAtMs) / 1000;
    _lastDataAtMs = nowMs;

    if (sinceData > _gapThreshold) {
      final e = d.elapsedS;
      final last = _lastDeviceElapsed;
      final double ran;
      if (e != null && last != null && e >= last) {
        ran = (e - last).toDouble().clamp(0.0, sinceData);
      } else {
        ran = (d.speedKmh ?? 0) >= 0.5 ? sinceData : 0;
      }
      _creditGap(ran);
    }
    if (d.elapsedS != null) _lastDeviceElapsed = d.elapsedS;

    final dist = d.totalDistanceM;
    if (dist != null) {
      if (_lastDeviceDist != null) {
        final delta = dist - _lastDeviceDist!;
        final maxDelta = 7 * (sinceData < 1 ? 1 : sinceData) + 100;
        if (delta >= 0 && delta <= maxDelta) {
          final calDelta = delta * settings.speedCalibration;
          distanceM += calDelta;
          if (incline > 0) elevationM += calDelta * (incline / 100);
          _usingDeviceDist = true;
        }
      }
      _lastDeviceDist = dist;
    }
    final st = d.steps;
    if (st != null) {
      if (_lastDeviceSteps != null) {
        final delta = st - _lastDeviceSteps!;
        if (delta >= 0 && delta < 1000) {
          steps += delta;
          _usingDeviceSteps = true;
        }
      }
      _lastDeviceSteps = st;
    }
  }

  void _onTreadmillHardwareStatusChanged(TreadmillData d) {
    if (_appActionInFlight && d.safetyStop != true) return;

    // HS-950WP wysyła 0x04 również przy 0.0 km/h po zatrzymaniu; samo
    // hardwarePaused == false nie oznacza jeszcze pracy taśmy.
    final treadmillIsRunning =
        (d.hardwarePaused == false && d.speedKmh == null) ||
        (d.speedKmh ?? 0) >= 0.8;
    if (state == RunState.paused &&
        pausedBySafetyKey &&
        d.safetyStop != true &&
        treadmillIsRunning) {
      pausedBySafetyKey = false;
      pausedByHardware = true;
      _resumeFromHardware(d.speedKmh);
      return;
    }
    if (state == RunState.paused &&
        !pausedBySafetyKey &&
        _hardwareResumeDetector.add(d)) {
      _resumeFromHardware(d.speedKmh);
    }
    if (d.safetyStop == true) {
      if (state == RunState.running) {
        if (elapsed >= 3 && !_waitingResumeRamp) {
          _pauseFromHardware(safety: true, reportedSpeedKmh: d.speedKmh);
          return;
        }
      } else if (state == RunState.paused) {
        pausedByHardware = true;
        pausedBySafetyKey = true;
        _hardwareResumeDetector.reset(baselineSpeedKmh: d.speedKmh);
        _notify();
        return;
      }
    }
    if (state != RunState.running) return;

    if (d.hardwarePaused == true && !_waitingResumeRamp) {
      _pauseFromHardware(safety: false, reportedSpeedKmh: d.speedKmh);
    }
  }

  void _pauseFromHardware({bool safety = false, double? reportedSpeedKmh}) {
    BleTrace.marker(
      safety ? 'safety_key_pause_detected' : 'hardware_pause_detected',
      detail:
          'state=$state reportedSpeedKmh=$reportedSpeedKmh elapsed=$elapsed',
    );
    if (state != RunState.running) return;
    _waitingResumeRamp = false;
    _resumeWaitUntilMs = -1;
    _pauseClock();
    state = RunState.paused;
    _stopProgressTimer();
    pausedByDisconnect = false;
    pausedByHardware = true;
    pausedBySafetyKey = safety;
    _hardwareResumeDetector.reset(baselineSpeedKmh: reportedSpeedKmh ?? speed);
    _zeroSpeedSec = 0;
    _lastDeviceDist = null;
    _lastDeviceSteps = null;
    _autosave();
    HapticFeedback.heavyImpact();
    _publishNotification(force: true);
    notifyListeners();
  }

  void _resumeFromHardware(double? reportedSpeedKmh) {
    BleTrace.marker(
      'hardware_resume_detected',
      detail:
          'state=$state pausedBySafetyKey=$pausedBySafetyKey reportedSpeedKmh=$reportedSpeedKmh elapsed=$elapsed',
    );
    if (state != RunState.paused || pausedBySafetyKey) return;

    pausedByDisconnect = false;
    pausedByHardware = false;
    pausedBySafetyKey = false;
    _hardwareResumeDetector.reset();
    _pendingGap = 0;
    _lastDeviceDist = null;
    _lastDeviceSteps = null;
    _lastDataAtMs = _clock.elapsedMilliseconds;
    _lastDeviceElapsed = null;
    _zeroSpeedSec = 0;
    _resumeClock();
    state = RunState.running;
    _waitingResumeRamp = false;
    _resumeWaitUntilMs = -1;
    _hardwareControlSuspended = true;
    final (minS, maxS) = _speedBounds(dev.treadmill);
    _commandedSpeed =
        ((reportedSpeedKmh ?? (dev.last.speedKmh ?? minS)) *
                settings.speedCalibration)
            .clamp(minS, maxS);
    _lastSentSpeed = -1;
    _lastSentIncline = double.nan;
    _startProgressTimer(_runSeq);
    _publishNotification(force: true);
    _notify();
  }

  bool get stepsEstimated => !_usingDeviceSteps;

  void _tick(int seq) {
    if (seq != _runSeq || _disposed) return;

    // Automatyczne wznowienie po ponownym połączeniu z bieżnią
    if (state == RunState.paused &&
        pausedByDisconnect &&
        dev.treadmill != null &&
        !dev.reconnecting) {
      unawaited(resumeFromApp());
      return;
    }

    if (state != RunState.running) return;

    // Jeśli bieżnia chwilowo niedostępna, ale trwa reconnect – nie pauzuj od razu
    if (dev.treadmill == null) {
      if (dev.reconnecting) {
        return;
      }
      if (_pendingGap > 0) _creditGap(_pendingGap.clamp(0, 3600).toDouble());
      BleTrace.marker('disconnect_pause_detected', detail: 'elapsed=$elapsed');
      _pauseClock();
      state = RunState.paused;
      _stopProgressTimer();
      pausedByDisconnect = true;
      pausedByHardware = false;
      pausedBySafetyKey = false;
      _autosave();
      HapticFeedback.heavyImpact();
      _publishNotification(force: true);
      notifyListeners();
      return;
    }

    final nowMs = _clock.elapsedMilliseconds;
    var dt = _lastTickMs < 0 ? 0.0 : (nowMs - _lastTickMs) / 1000;
    _lastTickMs = nowMs;
    elapsed = _elapsedNow();
    if (dt > _gapThreshold) {
      final dataAlreadyBack =
          _lastDataAtMs >= 0 && (nowMs - _lastDataAtMs) / 1000 < dt;
      if (!dataAlreadyBack) _pendingGap = dt;
      dt = 0;
    }

    final staleDataSec = _lastDataAtMs < 0
        ? 0.0
        : (nowMs - _lastDataAtMs) / 1000;

    if (!_waitingResumeRamp &&
        elapsed >= 6 &&
        targetSpeed >= 1.0 &&
        dt <= 2.5 &&
        staleDataSec >= 4.0) {
      _pauseFromHardware(safety: false);
      return;
    }

    final v = (staleDataSec >= 3.0 && dt <= 2.5) ? 0.0 : speed;

    if (!_waitingResumeRamp && elapsed >= 6 && targetSpeed >= 1.0) {
      if (v < 0.25) {
        _zeroSpeedSec++;
        if (_zeroSpeedSec >= 3) {
          _pauseFromHardware(safety: false);
          return;
        }
      } else {
        _zeroSpeedSec = 0;
      }
    } else {
      _zeroSpeedSec = 0;
    }

    if (dt > 0) {
      _lastV = v;
      _lastInc = incline;
    }
    if (!_usingDeviceDist) {
      distanceM += v / 3.6 * dt;
      if (incline > 0) elevationM += v / 3.6 * dt * (incline / 100);
    }
    if (!_usingDeviceSteps && v >= 0.5) {
      steps += v / 3.6 * dt / _core.strideLength(settings.heightCm, v, incline);
    }
    if (v > maxSpeed) maxSpeed = v;
    final h = hr;
    // Filtr HR NEON + pełny krok fizyki/MLP w jednym wywołaniu FFI.
    if (h != null && h > 0) _core.hrFilter(h);
    _core.telemetry.setF(FSlot.kcal, kcal);
    _core.tick(
      dt,
      settings.weightKg,
      settings.heightCm,
      settings.maxHr.toDouble(),
      settings.speedCalibration,
    );
    kcal = _core.telemetry.f[FSlot.kcal];
    if (dev.hrm != null) _usedExternalBand = true;
    if (h != null && h > 0) {
      _hrSum += h * dt;
      _hrWeight += dt;
      if (!isAiSupervised &&
          _tfliteCoach != null &&
          elapsed > 0 &&
          elapsed % 30 == 0 &&
          v >= 0.5) {
        _tfliteCoach!.learn(
          currentSpeed: v,
          defaultCruise: 8.5,
          hr: h,
          hrTrendBpmPerMin: 0,
          maxHr: settings.maxHr,
          targetHrCeiling: (settings.maxHr * 0.85).round(),
          elapsedSec: elapsed,
          targetDurationSec: 1800,
          presetIndex: 0,
          supportsIncline: dev.treadmill?.supportsIncline ?? false,
          manualIncline: settings.manualInclineEnabled,
          targetSpeedDelta: (v - 8.5).clamp(-2.0, 2.0),
        );
      }
      if (h > _maxHr) _maxHr = h;
      if (elapsed - _hrTrendAt >= 30) {
        if (_hrSamplePrev != null) {
          _hrTrendBpmPerMin =
              ((h - _hrSamplePrev!) * 60 / (elapsed - _hrTrendAt)).round();
        }
        _hrSamplePrev = h;
        _hrTrendAt = elapsed;
      }
    }

    if (race.active && dt > 0) {
      race.tick(
        dt,
        userDistanceM: distanceM,
        userSpeedKmh: v,
        elapsedSec: elapsed,
      );
      if (race.justOvertook) {
        HapticFeedback.selectionClick();
      }
    }

    while (elapsed >= _nextSampleAt) {
      speedSamples.add(v);
      hrSamples.add(h ?? 0);
      _nextSampleAt += 5;
    }
    _publishNotification();
    if (elapsed - _lastSavedAt >= 20) {
      _lastSavedAt = elapsed;
      _autosave();
    }

    if (_segmentEnds.isNotEmpty) {
      var idx = segmentIndex < 0 ? 0 : segmentIndex;
      while (idx < _segmentEnds.length && elapsed >= _segmentEnds[idx]) {
        idx++;
      }
      if (idx >= _segmentEnds.length) {
        finish();
        return;
      }
      if (idx != segmentIndex) {
        _applySegment(idx);
      } else {
        final seg = program!.segments[idx];
        if (seg.endSpeed != null &&
            seg.endSpeed != seg.speed &&
            seg.durationSec > 0) {
          final segStart = idx == 0 ? 0 : _segmentEnds[idx - 1];
          final frac = ((elapsed - segStart) / seg.durationSec).clamp(0.0, 1.0);
          final (minS, maxS) = _speedBounds(dev.treadmill);
          final f = _core.telemetry.f;
          f[FSlot.param0] = seg.speed;
          f[FSlot.param1] = seg.endSpeed!;
          f[FSlot.param2] = frac;
          f[FSlot.param3] = maxS;
          _core.runBytecode(TrainingBytecode.segmentRamp);
          final desired = f[FSlot.bytecodeSpeed].clamp(minS, maxS);
          targetSpeed = _tenths(desired);
        }
      }
    } else if (goal.type == GoalType.hrZone) {
      _stepHrAutoPace(h);
    } else if (goal.type == GoalType.aiCoach) {
      if (goal.value > 0 && elapsed >= goal.value * 60) {
        finish();
        return;
      }
      _tickAiSupervision(seq, h);
    } else {
      final done = switch (goal.type) {
        GoalType.none || GoalType.hrZone || GoalType.aiCoach => false,
        GoalType.time => elapsed >= goal.value * 60,
        GoalType.distance => distanceM >= goal.value * 1000,
        GoalType.calories => kcal >= goal.value,
      };
      if (done) {
        finish();
        return;
      }
    }

    if (_waitingResumeRamp) {
      final timedOut = _resumeWaitUntilMs >= 0 && nowMs > _resumeWaitUntilMs;
      if (v >= 0.3 || timedOut) {
        _waitingResumeRamp = false;
        _resumeWaitUntilMs = -1;
        final minS = dev.treadmill?.minSpeed ?? 1.0;
        _commandedSpeed = v >= 0.3 ? v : minS;
        _lastSentSpeed = -1;
        if (!settings.manualInclineEnabled &&
            (dev.treadmill?.supportsIncline ?? false)) {
          _lastSentIncline = targetIncline;
          unawaited(dev.treadmill!.setIncline(targetIncline));
        }
        _stepSpeed(dt > 0 ? dt : 1.0);
      }
    } else {
      _stepSpeed(dt > 0 ? dt : 1.0);
    }
    _publishTelemetry(v: v, h: h, inclineNow: incline);
    notifyListeners();
  }

  void _tickAiSupervision(int seq, int? currentHr) {
    final ceiling = goal.value2?.round() ?? (settings.maxHr * 0.90).round();
    if (aiCoachAuto &&
        currentHr != null &&
        currentHr > ceiling + 2 &&
        elapsed - _lastSafetyHrTriggerAt >= 15) {
      _lastSafetyHrTriggerAt = elapsed;
      aiCoachMode = 'recover';
      final (minS, _) = _speedBounds(dev.treadmill);
      final safeSpd = (targetSpeed - 0.5).clamp(minS, settings.speedLimit);
      aiCoachMessage = tx(
        'Strażnik tętna ($currentHr bpm): zwalniam do ${safeSpd.toStringAsFixed(1)} km/h.',
        'HR guard ($currentHr bpm): easing to ${safeSpd.toStringAsFixed(1)} km/h.',
      );
      unawaited(setSpeed(safeSpd, fromAutoCtrl: true));
      HapticFeedback.mediumImpact();
    }

    if (elapsed >= _nextAiCheckAt && !_aiCheckInFlight) {
      unawaited(_runAiSupervisionCheck(seq));
    }
  }

  Future<void> triggerAiCheckNow() {
    if (!isAiSupervised || state != RunState.running) return Future.value();
    return _runAiSupervisionCheck(_runSeq);
  }

  Future<void> sendAiCoachMessage(String text) async {
    if (!isAiSupervised || text.trim().isEmpty) return;
    _userAiRequest = text.trim();
    aiCoachLog.add('${fmtDuration(elapsed)} · Ty: $_userAiRequest');
    if (aiCoachLog.length > 15) aiCoachLog.removeAt(0);
    notifyListeners();
    await _runAiSupervisionCheck(_runSeq);
  }

  void toggleAiCoachAuto() {
    aiCoachAuto = !aiCoachAuto;
    notifyListeners();
  }

  Future<void> _runAiSupervisionCheck(int seq) async {
    if (_aiCheckInFlight ||
        seq != _runSeq ||
        state != RunState.running ||
        !isAiSupervised) {
      return;
    }
    _aiCheckInFlight = true;
    aiCoachBusy = true;
    _nextAiCheckAt = elapsed + minAiSupervisionCheckSec;
    notifyListeners();

    final t = dev.treadmill;
    final (minS, maxS) = _speedBounds(t);
    final supportsInc = t?.supportsIncline ?? false;
    final maxInc = t?.maxIncline ?? 12.0;
    final avgHrVal = _hrWeight > 0 ? (_hrSum / _hrWeight).round() : null;
    final targetSec = goal.value > 0 ? (goal.value * 60).round() : 0;
    final curHr = hr;
    final ceilHr = goal.value2?.round();
    final req = _userAiRequest;
    _userAiRequest = null;

    AiSupervisionDecision? decision;
    var usedOffline = false;
    if (settings.aiApiKey.trim().isNotEmpty && !kIsWeb) {
      _cachedAiContext ??= buildCompactAiContext(
        history.sessions,
        weightKg: settings.weightKg,
        heightCm: settings.heightCm,
        age: settings.age,
        speedLimit: settings.speedLimit,
        manualInclineEnabled: settings.manualInclineEnabled,
        manualInclinePct: settings.manualInclinePct,
        streakDays: history.streakDays,
      );
      try {
        decision = await superviseWorkoutWithAi(
          provider: settings.aiProvider,
          apiKey: settings.aiApiKey,
          model: settings.aiModel,
          baseUrl: settings.aiBaseUrl,
          preset: goal.aiPreset ?? AiCoachPreset.endurance,
          customGoal: goal.aiPrompt ?? '',
          targetDurationSec: targetSec,
          elapsedSec: elapsed,
          currentSpeed: targetSpeed,
          currentIncline: incline,
          minSpeed: minS,
          maxSpeed: maxS,
          supportsIncline: supportsInc,
          maxIncline: maxInc,
          manualIncline: settings.manualInclineEnabled,
          hr: curHr,
          avgHr: avgHrVal,
          hrTrendBpmPerMin: _hrTrendBpmPerMin,
          maxHr: settings.maxHr,
          targetHrCeiling: ceilHr ?? (settings.maxHr * 0.85).round(),
          userRequest: req,
          coachPreference: _userManualNote,
          lastDecisionSummary: '$aiCoachMode@${targetSpeed.toStringAsFixed(1)}',
          compactHistoryContext: _cachedAiContext!,
        );
      } catch (e) {
        debugPrint('AI supervision fallback: $e');
        usedOffline = true;
      }
    }
    if (settings.useTfLiteCoach && _tfliteCoach == null) {
      _tfliteCoach = await TfLiteCoach.load();
    }

    decision ??= localCoachDecision(
      preset: goal.aiPreset ?? AiCoachPreset.endurance,
      targetDurationSec: targetSec,
      elapsedSec: elapsed,
      currentSpeed: targetSpeed,
      minSpeed: minS,
      maxSpeed: maxS,
      supportsIncline: supportsInc,
      maxIncline: maxInc,
      manualIncline: settings.manualInclineEnabled,
      hr: curHr,
      maxHr: settings.maxHr,
      targetHrCeiling: ceilHr,
      isApiOffline: usedOffline,
      userRequest: req,
      tfliteCoach: _tfliteCoach,
      useTfLiteCoach: settings.useTfLiteCoach,
    );

    _aiCheckInFlight = false;
    aiCoachBusy = false;
    if (seq != _runSeq || state != RunState.running || _disposed) return;

    if (!usedOffline && _tfliteCoach != null) {
      _tfliteCoach!.learn(
        currentSpeed: targetSpeed,
        defaultCruise: 8.5,
        hr: curHr,
        hrTrendBpmPerMin: 0,
        maxHr: settings.maxHr,
        targetHrCeiling: ceilHr ?? (settings.maxHr * 0.85).round(),
        elapsedSec: elapsed,
        targetDurationSec: targetSec,
        presetIndex: (goal.aiPreset ?? AiCoachPreset.endurance).index,
        supportsIncline: supportsInc,
        manualIncline: settings.manualInclineEnabled,
        targetSpeedDelta: (decision.targetSpeed - targetSpeed).clamp(-2.0, 2.0),
      );
    }

    aiCoachMode = decision.mode;
    aiCoachMessage = decision.message;
    aiCoachOffline = usedOffline;
    _nextAiCheckAt =
        elapsed +
        decision.nextCheckSec.clamp(
          minAiSupervisionCheckSec,
          maxAiSupervisionCheckSec,
        );
    _userManualNote = null;
    aiCoachLog.add('${fmtDuration(elapsed)} · ${decision.message}');
    if (aiCoachLog.length > 15) aiCoachLog.removeAt(0);

    if (aiCoachAuto && (elapsed >= _manualSpeedHoldUntil || req != null)) {
      await setSpeed(decision.targetSpeed, fromAutoCtrl: true);
      if (decision.targetIncline != null) {
        await setIncline(decision.targetIncline!, fromAutoCtrl: true);
      }
    }
    HapticFeedback.selectionClick();
    notifyListeners();
  }

  void _stepHrAutoPace(int? currentHr) {
    if (elapsed < _nextHrAdjustAt || elapsed < _manualSpeedHoldUntil) return;
    _nextHrAdjustAt = elapsed + 10;
    if (currentHr == null || currentHr <= 0) return;

    final hrMin = goal.value;
    final hrMax = goal.value2 ?? (hrMin + 15);
    final (minS, maxS) = _speedBounds(dev.treadmill);
    final f = _core.telemetry.f;
    f[FSlot.hrFiltered] = currentHr.toDouble();
    f[FSlot.param0] = hrMin.toDouble();
    f[FSlot.param1] = hrMax.toDouble();
    f[FSlot.param2] = minS;
    f[FSlot.param3] = maxS;
    _core.runBytecode(TrainingBytecode.hrZonePace);
    final desired = f[FSlot.bytecodeSpeed];
    if ((desired - targetSpeed).abs() >= 0.05) {
      unawaited(setSpeed(desired, fromAutoCtrl: true));
    }
  }

  (double, double) _speedBounds(Treadmill? t) {
    final minS = t?.minSpeed ?? 1.0;
    final limit = settings.speedLimit;
    final rawMax = t == null
        ? limit
        : (t.maxSpeed < limit ? t.maxSpeed : limit);
    final maxS = rawMax < minS ? minS : rawMax;
    return (minS, maxS);
  }

  void _stepSpeed(double dt) {
    final t = dev.treadmill;
    if (t == null ||
        targetSpeed <= 0 ||
        state != RunState.running ||
        _hardwareControlSuspended) {
      return;
    }
    final (minS, maxS) = _speedBounds(t);
    final goalSpd = targetSpeed.clamp(minS, maxS);

    double next;
    if (!settings.smoothSpeedRamp) {
      next = goalSpd;
    } else {
      final maxStep = (0.6 * dt).clamp(0.1, 1.2);
      final delta = goalSpd - _commandedSpeed;
      if (delta.abs() <= maxStep) {
        next = goalSpd;
      } else {
        next = _commandedSpeed + maxStep * delta.sign;
      }
    }

    next = _tenths(next.clamp(minS, maxS));
    _commandedSpeed = next;

    final commandSpeed = calibratedTreadmillCommandSpeed(
      next,
      speedCalibration: settings.speedCalibration,
      minSpeed: t.minSpeed,
      maxSpeed: t.maxSpeed,
    );
    // Wysyłaj 0x02 wyłącznie przy realnej zmianie celu. Warunek
    // (next - goalSpd).abs() < 0.01 powodował co sekundę identyczny zapis
    // BLE przez cały trening (~200 niepotrzebnych komend w logu).
    if ((commandSpeed - _lastSentSpeed).abs() >= 0.01) {
      _lastSentSpeed = commandSpeed;
      unawaited(t.setSpeed(commandSpeed));
    }
  }

  void _pauseClock() {
    if (_runningSinceMs >= 0) {
      _accumSec += (_clock.elapsedMilliseconds - _runningSinceMs) / 1000;
      _runningSinceMs = -1;
    }
    elapsed = _accumSec.floor();
  }

  void _resumeClock() {
    final nowMs = _clock.elapsedMilliseconds;
    _runningSinceMs = nowMs;
    _lastTickMs = nowMs;
  }

  void _stopProgressTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _startProgressUpdates(int seq) {
    _dataSub?.cancel();
    _dataSub = dev.data.listen(_onData);
    _startProgressTimer(seq);
  }

  void _startProgressTimer(int seq) {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick(seq));
  }

  void _creditGap(double sec) {
    _pendingGap = 0;
    if (sec <= 0 || _lastV < 0.5) return;
    if (!_usingDeviceDist) {
      distanceM += _lastV / 3.6 * sec;
      if (_lastInc > 0) elevationM += _lastV / 3.6 * sec * (_lastInc / 100);
    }
    kcal += _kcalPerSec(_lastV, _lastInc) * sec;
    if (!_usingDeviceSteps) {
      steps +=
          _lastV /
          3.6 *
          sec /
          strideLengthM(settings.heightCm, _lastV, inclinePct: _lastInc);
    }
  }

  double _kcalPerSec(double kmh, double inclinePct) {
    if (kmh < 0.5) return 0;
    final v = kmh * 1000 / 60;
    final g = inclinePct / 100;
    final vo2 = kmh < 8
        ? 0.1 * v + 1.8 * v * g + 3.5
        : 0.2 * v + 0.9 * v * g + 3.5;
    return vo2 * settings.weightKg / 1000 * 5 / 60;
  }

  Future<void> setSpeed(double kmh, {bool fromAutoCtrl = false}) async {
    BleTrace.marker(
      'workout_set_speed_requested',
      detail:
          'kmh=$kmh fromAutoCtrl=$fromAutoCtrl state=$state targetBefore=$targetSpeed elapsed=$elapsed',
    );
    if (state == RunState.idle) return;
    final t = dev.treadmill;
    final (minS, maxS) = _speedBounds(t);
    targetSpeed = _tenths(kmh.clamp(minS, maxS));
    if (_hardwareControlSuspended) {
      if (fromAutoCtrl) {
        notifyListeners();
        return;
      }
      _hardwareControlSuspended = false;
    }
    if (!fromAutoCtrl) {
      if (goal.type == GoalType.hrZone) {
        _manualSpeedHoldUntil = elapsed + 20;
      } else if (goal.type == GoalType.aiCoach) {
        _manualSpeedHoldUntil = elapsed + 35;
        _userManualNote =
            'User manually changed speed to ${targetSpeed.toStringAsFixed(1)} km/h';
      }
    }
    if (state == RunState.running &&
        !settings.smoothSpeedRamp &&
        !_waitingResumeRamp) {
      _commandedSpeed = targetSpeed;
      if (t != null) {
        final commandSpeed = calibratedTreadmillCommandSpeed(
          targetSpeed,
          speedCalibration: settings.speedCalibration,
          minSpeed: t.minSpeed,
          maxSpeed: t.maxSpeed,
        );
        _lastSentSpeed = commandSpeed;
        await t.setSpeed(commandSpeed);
      }
    } else if (_commandedSpeed <= 0 && state == RunState.running) {
      _commandedSpeed = (dev.last.speedKmh ?? minS).clamp(minS, maxS);
    }
    notifyListeners();
  }

  Future<void> nudgeSpeed(int dir) =>
      setSpeed(targetSpeed + dir * settings.speedStep);

  Future<void> setIncline(double pct, {bool fromAutoCtrl = false}) async {
    BleTrace.marker(
      'workout_set_incline_requested',
      detail:
          'pct=$pct fromAutoCtrl=$fromAutoCtrl state=$state targetBefore=$targetIncline elapsed=$elapsed',
    );
    if (state == RunState.idle) return;
    final t = dev.treadmill;
    if (settings.manualInclineEnabled || t == null || !t.supportsIncline) {
      return;
    }
    final minI = t.minIncline;
    final maxI = t.maxIncline < minI ? minI : t.maxIncline;
    final nextInc = pct.clamp(minI, maxI);
    final changed = (nextInc - targetIncline).abs() >= 0.05;
    targetIncline = nextInc;
    if (_hardwareControlSuspended) {
      if (fromAutoCtrl) {
        if (changed) _notify();
        return;
      }
      _hardwareControlSuspended = false;
    }
    if (state == RunState.running &&
        !_waitingResumeRamp &&
        (_lastSentIncline.isNaN ||
            (nextInc - _lastSentIncline).abs() >= 0.05)) {
      _lastSentIncline = nextInc;
      await t.setIncline(nextInc);
    }
    if (changed) _notify();
  }

  Future<void> nudgeIncline(int dir) => setIncline(targetIncline + dir * 1.0);

  Future<bool> togglePause() {
    if (state == RunState.running) return pauseFromApp();
    if (state == RunState.paused) return resumeFromApp();
    return Future.value(false);
  }

  Future<bool> pauseFromApp() async {
    BleTrace.marker(
      'workout_pause_requested',
      detail: 'state=$state elapsed=$elapsed',
    );
    if (state != RunState.running || _appActionInFlight) return false;
    final t = dev.treadmill;
    if (t == null) return false;
    final seq = _runSeq;
    _appActionInFlight = true;
    try {
      await t.pauseFromApp();
    } catch (e) {
      debugPrint('Treadmill pause from app error: $e');
      return false;
    } finally {
      _appActionInFlight = false;
    }
    if (_disposed || seq != _runSeq || dev.treadmill != t) return false;
    if (state == RunState.paused) return true;
    if (state != RunState.running) return false;

    _stopRetryTimer?.cancel();
    _waitingResumeRamp = false;
    _resumeWaitUntilMs = -1;
    _pauseClock();
    state = RunState.paused;
    _stopProgressTimer();
    dev.setTrainingState(false);
    pausedByDisconnect = false;
    pausedByHardware = false;
    pausedBySafetyKey = false;
    _hardwareResumeDetector.reset(baselineSpeedKmh: dev.last.speedKmh ?? speed);
    _lastDeviceDist = null;
    _lastDeviceSteps = null;
    _autosave();
    _publishNotification(force: true);
    _notify();
    return true;
  }

  Future<bool> resumeFromApp() async {
    BleTrace.marker(
      'workout_resume_requested',
      detail:
          'state=$state pausedBySafetyKey=$pausedBySafetyKey pausedByDisconnect=$pausedByDisconnect elapsed=$elapsed',
    );
    if (state != RunState.paused || _appActionInFlight || pausedBySafetyKey) {
      return false;
    }
    final t = dev.treadmill;
    if (t == null) return false;
    final seq = _runSeq;
    _appActionInFlight = true;
    try {
      await t.resumeFromApp();
      if (_disposed || seq != _runSeq || dev.treadmill != t) return false;
      if (state == RunState.running) return true;
      if (state != RunState.paused || pausedBySafetyKey) return false;
      final resumeSpeed = calibratedTreadmillCommandSpeed(
        t.minSpeed,
        speedCalibration: settings.speedCalibration,
        minSpeed: t.minSpeed,
        maxSpeed: t.maxSpeed,
      );
      await t.setSpeed(resumeSpeed);
    } catch (e) {
      debugPrint('Treadmill resume from app error: $e');
      return false;
    } finally {
      _appActionInFlight = false;
    }
    if (_disposed || seq != _runSeq || dev.treadmill != t) return false;
    if (state == RunState.running) return true;
    if (state != RunState.paused || pausedBySafetyKey) return false;

    pausedByDisconnect = false;
    pausedByHardware = false;
    pausedBySafetyKey = false;
    _hardwareControlSuspended = false;
    _pendingGap = 0;
    _lastDeviceDist = null;
    _lastDeviceSteps = null;
    _lastDataAtMs = _clock.elapsedMilliseconds;
    _lastDeviceElapsed = null;
    _resumeClock();
    state = RunState.running;
    dev.setTrainingState(true);
    _waitingResumeRamp = true;
    _resumeWaitUntilMs = _clock.elapsedMilliseconds + 6000;
    _commandedSpeed = t.minSpeed;
    _lastSentSpeed = -1;
    _lastSentIncline = double.nan;
    _startProgressUpdates(seq);
    _publishNotification(force: true);
    _notify();
    return true;
  }

  void _applySegment(int i) {
    final p = program;
    if (p == null || i < 0 || i >= p.segments.length) return;
    segmentIndex = i;
    final seg = p.segments[i];
    HapticFeedback.mediumImpact();
    unawaited(setSpeed(seg.speed, fromAutoCtrl: true));
    unawaited(setIncline(seg.incline, fromAutoCtrl: true));
  }

  WorkoutSession _snapshot({bool copyLists = false}) => WorkoutSession(
    id: 'w_${(_startTime ?? DateTime.now()).millisecondsSinceEpoch}',
    start: _startTime ?? DateTime.now(),
    title: title,
    durationSec: elapsed,
    distanceKm: distanceM / 1000,
    kcal: kcal,
    maxSpeed: maxSpeed,
    avgHr: _hrWeight > 0 ? (_hrSum / _hrWeight).round() : null,
    maxHr: _maxHr > 0 ? _maxHr : null,
    elevationM: elevationM,
    steps: steps > 0 ? steps.round() : null,
    stepsEstimated: stepsEstimated,
    hrFromExternalBand: _usedExternalBand,
    speedSamples: copyLists ? List<double>.from(speedSamples) : speedSamples,
    hrSamples: copyLists ? List<int>.from(hrSamples) : hrSamples,
    rankPlace: race.active ? race.userPlace : null,
    rankTotal: race.active ? race.totalRunners : null,
    aiCoached: isAiSupervised,
  );

  void _autosave() {
    if (state != RunState.running && state != RunState.paused) return;
    if (elapsed < 20) return;
    prefs.setString(_kActiveWorkout, jsonEncode(_snapshot().toJson()));
  }

  void _clearAutosave() => prefs.remove(_kActiveWorkout);

  WorkoutSession? finish() {
    BleTrace.marker(
      'workout_finish_requested',
      detail: 'state=$state elapsed=$elapsed minimized=$workoutMinimized',
    );
    if (state == RunState.idle) return null;
    final finishedWhileMinimized = workoutMinimized;
    _runSeq++;
    _stopRetryTimer?.cancel();
    _stopRetryTimer = null;
    if (state == RunState.running) _pauseClock();
    _timer?.cancel();
    _timer = null;
    _dataSub?.cancel();
    _dataSub = null;
    dev.keepAlive = false;
    dev.setTrainingState(false);

    final t = dev.treadmill;
    final wasAi = isAiSupervised;
    final snap = elapsed >= 20 ? _snapshot(copyLists: true) : null;
    if (snap != null) {
      unawaited(
        (_tfliteCoach != null
                ? Future.value(_tfliteCoach!)
                : TfLiteCoach.load().then((c) => _tfliteCoach = c))
            .then((coach) {
              coach.learn(
                currentSpeed: snap.avgSpeed,
                defaultCruise: 8.5,
                hr: snap.avgHr,
                hrTrendBpmPerMin: 0,
                maxHr: settings.maxHr,
                targetHrCeiling: (settings.maxHr * 0.85).round(),
                elapsedSec: snap.durationSec,
                targetDurationSec: snap.durationSec > 0
                    ? snap.durationSec
                    : 1800,
                presetIndex: 0,
                supportsIncline: t?.supportsIncline ?? false,
                manualIncline: settings.manualInclineEnabled,
                targetSpeedDelta: (snap.avgSpeed - 8.5).clamp(-2.0, 2.0),
              );
            }),
      );
    }

    state = RunState.idle;
    program = null;
    goal = Goal.none;
    _segmentEnds = const [];
    targetSpeed = 0;
    targetIncline = 0;
    _commandedSpeed = 0;
    _lastSentSpeed = -1;
    _lastSentIncline = double.nan;
    _waitingResumeRamp = false;
    _resumeWaitUntilMs = -1;
    pausedByDisconnect = false;
    pausedByHardware = false;
    pausedBySafetyKey = false;
    _zeroSpeedSec = 0;
    _aiCheckInFlight = false;
    aiCoachBusy = false;

    if (t != null) {
      unawaited(t.stopFromApp());
      BleTrace.event(
        'APP',
        'workout_finish_stop_retry_scheduled',
        detail: 'delayMs=650',
      );
      _stopRetryTimer = Timer(const Duration(milliseconds: 650), () {
        BleTrace.event(
          'APP',
          'workout_finish_stop_retry_fired',
          detail: 'state=$state speed=${dev.last.speedKmh}',
        );
        if (!_disposed &&
            state == RunState.idle &&
            dev.treadmill == t &&
            (dev.last.speedKmh ?? 0) >= 0.3) {
          unawaited(t.stopFromApp());
        }
      });
    }
    _activeTitle = null;
    _lastNotificationKey = -1;
    WakelockPlus.disable().catchError((_) {});
    WorkoutBackground.stop();

    if (snap != null) {
      history.add(snap.copyWith(aiCoached: wasAi));
      if (settings.ghAutoSync &&
          settings.ghRepo.trim().isNotEmpty &&
          settings.ghToken.trim().isNotEmpty &&
          programs != null) {
        unawaited(
          runCloudSync(settings, history, programs!).catchError((e) {
            debugPrint('Auto GitHub sync error: $e');
            return const GitHubSyncResult(
              pulledSessions: 0,
              pulledPrograms: 0,
              pushedSessions: 0,
              compressedBytes: 0,
            );
          }),
        );
      }
    }
    _clearAutosave();
    lastFinished = snap;
    workoutSummaryPending = finishedWhileMinimized && snap != null;
    workoutScreenVisible = false;
    race.reset();
    _notify();
    return snap;
  }

  WorkoutSession? get recoverable {
    if (active) return null;
    final raw = prefs.getString(_kActiveWorkout);
    if (raw == null) return null;
    try {
      final s = WorkoutSession.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
      return s.durationSec >= 20 ? s : null;
    } catch (_) {
      return null;
    }
  }

  void resolveRecovery({required bool save}) {
    final s = recoverable;
    if (save && s != null) history.importMany([s]);
    _clearAutosave();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _lifecycle.dispose();
    _stopRetryTimer?.cancel();
    _timer?.cancel();
    _dataSub?.cancel();
    super.dispose();
  }
}
