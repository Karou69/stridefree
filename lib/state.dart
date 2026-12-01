// Stan aplikacji: ustawienia (z sekretami w kopii .json), programy, historia, chmura, urządzenia, ranking i trening.
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'ai_generator.dart';
import 'background.dart';
import 'devices.dart';
import 'github_sync.dart';
import 'hr_processor.dart';
import 'l10n.dart';
import 'models.dart';
import 'ranking.dart';

late SharedPreferences prefs;

String _encodeHistoryJson(List<WorkoutSession> list) =>
    jsonEncode(list.map((s) => s.toJson()).toList());

Future<String> _encodeHistoryInIsolate(List<WorkoutSession> snapshot) =>
    Isolate.run(() => _encodeHistoryJson(snapshot));

// ---------------------------------------------------------------------------
class SettingsStore extends ChangeNotifier {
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
    if (name != null) prefs.setString('runnerName', runnerName = name);
    if (enabled != null) prefs.setBool('rankEnabled', rankingEnabled = enabled);
    if (difficulty != null) {
      raceDifficulty = difficulty;
      prefs.setInt('rankDiff', difficulty.index);
    }
    if (packSize != null) {
      racePackSize = packSize.clamp(6, 50);
      prefs.setInt('rankPack', racePackSize);
    }
    if (includeGhosts != null) {
      prefs.setBool('rankGhosts', rankingIncludeGhosts = includeGhosts);
    }
    notifyListeners();
  }

  void setAi({
    String? provider,
    String? apiKey,
    String? model,
    String? baseUrl,
  }) {
    if (provider != null) prefs.setString('aiProv', aiProvider = provider);
    if (apiKey != null) prefs.setString('aiKey', aiApiKey = apiKey);
    if (model != null) prefs.setString('aiModel', aiModel = model);
    if (baseUrl != null) prefs.setString('aiUrl', aiBaseUrl = baseUrl);
    notifyListeners();
  }

  void setGitHub({
    String? repo,
    String? token,
    bool? autoSync,
    String? lastSync,
  }) {
    if (repo != null) prefs.setString('ghRepo', ghRepo = repo);
    if (token != null) prefs.setString('ghToken', ghToken = token);
    if (autoSync != null) prefs.setBool('ghAuto', ghAutoSync = autoSync);
    if (lastSync != null) prefs.setString('ghLast', ghLastSync = lastSync);
    notifyListeners();
  }

  void setStepGoal(int v) {
    prefs.setInt('stepGoal', stepGoal = v.clamp(1000, 50000));
    notifyListeners();
  }

  void setShowHeartRate(bool v) {
    prefs.setBool('showHr', showHeartRate = v);
    notifyListeners();
  }

  void setSmoothSpeedRamp(bool v) {
    prefs.setBool('smoothRamp', smoothSpeedRamp = v);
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
    if (miles != null) prefs.setBool('fsMiles', fitshowMiles = miles);
    if (prefer != null) prefs.setBool('fsPrefer', preferFitShow = prefer);
    notifyListeners();
  }

  void setManualIncline({bool? enabled, bool? active, double? pct}) {
    if (enabled != null) {
      prefs.setBool('manIncEnabled', manualInclineEnabled = enabled);
    }
    if (active != null) {
      prefs.setBool('manIncActive', manualInclineActive = active);
    }
    if (pct != null) prefs.setDouble('manIncPct', manualInclinePct = pct);
    notifyListeners();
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
    setManualIncline(enabled: j['manIncEnabled'] as bool?, pct: d('manIncPct'));
    if (j['smoothRamp'] is bool) setSmoothSpeedRamp(j['smoothRamp'] as bool);
    if (j['stepGoal'] is num) setStepGoal((j['stepGoal'] as num).toInt());
    setRanking(
      name: j['runnerName'] as String?,
      enabled: j['rankEnabled'] as bool?,
      difficulty: j['rankDiff'] is num
          ? RaceDifficulty.values[(j['rankDiff'] as num).toInt().clamp(
              0,
              RaceDifficulty.values.length - 1,
            )]
          : null,
      packSize: (j['rankPack'] as num?)?.toInt(),
      includeGhosts: j['rankGhosts'] as bool?,
    );
    setAi(
      provider: j['aiProv'] as String?,
      apiKey: j['aiKey'] as String?,
      model: j['aiModel'] as String?,
      baseUrl: j['aiUrl'] as String?,
    );
    setGitHub(
      repo: j['ghRepo'] as String?,
      token: j['ghToken'] as String?,
      autoSync: j['ghAuto'] as bool?,
    );
    update(
      weight: d('weight'),
      height: d('height'),
      age: (j['age'] as num?)?.toInt(),
      limit: d('speedLimit'),
      step: d('speedStep'),
      weekly: d('weeklyGoal'),
    );
  }

  void update({
    double? weight,
    double? height,
    int? age,
    double? limit,
    double? step,
    double? weekly,
  }) {
    if (weight != null) prefs.setDouble('weight', weightKg = weight);
    if (height != null) prefs.setDouble('height', heightCm = height);
    if (age != null) prefs.setInt('age', this.age = age);
    if (limit != null) prefs.setDouble('speedLimit', speedLimit = limit);
    if (step != null) prefs.setDouble('speedStep', speedStep = step);
    if (weekly != null) prefs.setDouble('weeklyGoal', weeklyGoalKm = weekly);
    notifyListeners();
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
  final List<WorkoutProgram> custom = [];

  ProgramStore() {
    final raw = prefs.getString('programs');
    if (raw != null) {
      custom.addAll(
        (jsonDecode(raw) as List).map(
          (e) => WorkoutProgram.fromJson(Map<String, dynamic>.from(e as Map)),
        ),
      );
    }
  }

  List<WorkoutProgram> get all => [...builtInPrograms, ...custom];

  void _save() {
    prefs.setString(
      'programs',
      jsonEncode(custom.map((p) => p.toJson()).toList()),
    );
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

  bool _persisting = false;
  bool _saveQueued = false;

  HistoryStore() {
    final raw = prefs.getString('history');
    if (raw != null) {
      sessions.addAll(
        (jsonDecode(raw) as List).map(
          (e) => WorkoutSession.fromJson(Map<String, dynamic>.from(e as Map)),
        ),
      );
      sessions.sort((a, b) => b.start.compareTo(a.start));
    }
  }

  void _invalidate() {
    _revision++;
    _aggDirty = true;
    _weekKmCache = null;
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

  int importMany(Iterable<WorkoutSession> incoming) {
    final byDay = <int, List<int>>{};
    for (var i = 0; i < sessions.length; i++) {
      (byDay[_dayBucket(sessions[i].start)] ??= []).add(i);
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
          final e = sessions[idx];
          if (e.start.difference(s.start).inSeconds.abs() < 120 &&
              (e.durationSec - s.durationSec).abs() < 120) {
            dupIdx = idx;
            break;
          }
        }
      }
      if (dupIdx != null) {
        final cur = sessions[dupIdx];
        if ((cur.aiSummary == null && s.aiSummary != null) ||
            (cur.rankPlace == null && s.rankPlace != null) ||
            (!cur.aiCoached && s.aiCoached)) {
          sessions[dupIdx] = cur.copyWith(
            aiSummary: cur.aiSummary ?? s.aiSummary,
            rankPlace: cur.rankPlace ?? s.rankPlace,
            rankTotal: cur.rankTotal ?? s.rankTotal,
            aiCoached: cur.aiCoached || s.aiCoached,
          );
          enriched = true;
        }
        continue;
      }
      sessions.add(s);
      (byDay[b] ??= []).add(sessions.length - 1);
      added++;
    }
    if (added > 0) {
      sessions.sort((a, b) => b.start.compareTo(a.start));
      _save();
    } else if (enriched) {
      _save();
    }
    return added;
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
class DeviceManager extends ChangeNotifier {
  Treadmill? treadmill;
  HeartRateMonitor? hrm;
  TreadmillData last = const TreadmillData();
  int? strapHr;
  int? hrmBattery;
  String? error;
  bool busy = false;

  bool keepAlive = false;
  bool reconnecting = false;
  Future<Treadmill> Function()? _lastMake;
  BluetoothDevice? _lastDevice;

  final _hrProcessor = HrProcessor();
  final _dataCtrl = StreamController<TreadmillData>.broadcast();
  Stream<TreadmillData> get data => _dataCtrl.stream;

  StreamSubscription? _dataSub, _connSub, _hrSub, _batSub, _hrConnSub;

  bool get connected => treadmill != null;
  int? get heartRate => strapHr ?? last.heartRate;

  Future<void> connectDemo() => _attach(() async => SimulatedTreadmill());

  Future<void> connectTreadmill(BluetoothDevice d, SettingsStore s) => _attach(
    () => connectAnyTreadmill(
      d,
      age: s.age,
      weightKg: s.weightKg,
      fitshowMiles: s.fitshowMiles,
      preferFitShow: s.preferFitShow,
    ),
    device: d,
  );

  Future<bool> _attach(
    Future<Treadmill> Function() make, {
    BluetoothDevice? device,
  }) async {
    busy = true;
    error = null;
    notifyListeners();
    var ok = false;
    try {
      await disconnectTreadmill();
      final t = await make();
      treadmill = t;
      _lastMake = t.isDemo ? null : make;
      _lastDevice = t.isDemo ? null : device;
      _dataSub = t.data.listen((d) {
        final changed = !d.sameValuesAs(last);
        last = d;
        if (!_dataCtrl.isClosed) _dataCtrl.add(d);
        if (changed) notifyListeners();
      });
      _connSub = t.connection.listen((connected) {
        if (!connected && treadmill == t) {
          _clearTreadmill();
          if (keepAlive && _lastMake != null) {
            _reconnectLoop();
          } else {
            error = tx(
              'Utracono połączenie z bieżnią.',
              'Treadmill connection lost.',
            );
            notifyListeners();
          }
        }
      });
      ok = true;
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    }
    busy = false;
    notifyListeners();
    return ok;
  }

  Future<void> _reconnectLoop() async {
    if (reconnecting) return;
    reconnecting = true;
    error = tx(
      'Połączenie zerwane, ponowne łączenie…',
      'Connection lost, reconnecting…',
    );
    notifyListeners();
    final make = _lastMake!;
    final dev = _lastDevice;
    for (var i = 0; i < 24 && keepAlive && treadmill == null; i++) {
      await Future.delayed(const Duration(seconds: 5));
      if (!keepAlive || treadmill != null) break;
      if (i >= 2 && i.isEven && dev != null && !FlutterBluePlus.isScanningNow) {
        try {
          await FlutterBluePlus.startScan(timeout: const Duration(seconds: 3));
          await Future.delayed(const Duration(seconds: 3));
          if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
        } catch (_) {}
      }
      if (!keepAlive || treadmill != null) break;
      if (await _attach(make, device: dev)) break;
    }
    reconnecting = false;
    error = treadmill == null
        ? tx(
            'Nie udało się ponownie połączyć z bieżnią.',
            'Could not reconnect to the treadmill.',
          )
        : null;
    notifyListeners();
  }

  void _clearTreadmill() {
    _dataSub?.cancel();
    _connSub?.cancel();
    treadmill = null;
    last = const TreadmillData();
    notifyListeners();
  }

  Future<void> disconnectTreadmill() async {
    final t = treadmill;
    _clearTreadmill();
    await t?.disconnect();
  }

  Future<void> connectHrm(BluetoothDevice d) async {
    busy = true;
    error = null;
    notifyListeners();
    try {
      await disconnectHrm();
      _hrProcessor.reset();
      final m = await HeartRateMonitor.connect(d);
      hrm = m;
      hrmBattery = m.batteryPct;
      _hrSub = m.samples.listen((sample) {
        final next = _hrProcessor.process(sample);
        if (next != strapHr) {
          strapHr = next;
          notifyListeners();
        }
      });
      _batSub = m.battery.listen((b) {
        if (b != hrmBattery) {
          hrmBattery = b;
          notifyListeners();
        }
      });
      _hrConnSub = m.connection.listen((connected) {
        if (!connected && hrm == m) {
          unawaited(disconnectHrm());
        }
      });
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    }
    busy = false;
    notifyListeners();
  }

  Future<void> disconnectHrm() async {
    final m = hrm;
    hrm = null;
    strapHr = null;
    hrmBattery = null;
    await _hrSub?.cancel();
    await _batSub?.cancel();
    await _hrConnSub?.cancel();
    _hrSub = _batSub = _hrConnSub = null;
    _hrProcessor.reset();
    await m?.disconnect();
    notifyListeners();
  }

  @override
  void dispose() {
    _dataSub?.cancel();
    _connSub?.cancel();
    _hrSub?.cancel();
    _batSub?.cancel();
    _hrConnSub?.cancel();
    _dataCtrl.close();
    super.dispose();
  }
}

// ---------------------------------------------------------------------------
enum RunState { idle, countdown, running, paused }

const _kActiveWorkout = 'activeWorkout';

class WorkoutController extends ChangeNotifier {
  final DeviceManager dev;
  final SettingsStore settings;
  final HistoryStore history;
  final ProgramStore? programs;
  late final AppLifecycleListener _lifecycle;

  final LiveRaceEngine race = LiveRaceEngine();

  WorkoutController(
    this.dev,
    this.settings,
    this.history, {
    this.programs,
  }) {
    _lifecycle = AppLifecycleListener(
      onHide: _autosave,
      onPause: _autosave,
      onDetach: _autosave,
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
  bool _waitingResumeRamp = false;
  DateTime? _resumeWaitUntil;

  int _nextHrAdjustAt = 45;
  int _manualSpeedHoldUntil = 0;
  bool _usedExternalBand = false;

  bool pausedByDisconnect = false;
  bool pausedByHardware = false;
  bool pausedBySafetyKey = false;
  DateTime? _pausedAt;
  bool _sawBeltStoppedSincePause = false;
  int _zeroSpeedSec = 0;

  // Nadzór AI na żywo
  String aiCoachMessage = '';
  String aiCoachMode = 'warmup';
  bool aiCoachAuto = true;
  bool aiCoachBusy = false;
  bool aiCoachOffline = false;
  final List<String> aiCoachLog = [];
  int _nextAiCheckAt = 0;
  bool _aiCheckInFlight = false;
  String? _userManualNote;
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
  DateTime? _lastDataAt;

  static const _gapThreshold = 15.0;
  double _pendingGap = 0;
  double _lastV = 0, _lastInc = 0;
  int? _lastDeviceSteps;
  bool _usingDeviceSteps = false;
  DateTime? _startTime;

  double _accumSec = 0;
  DateTime? _runningSince;
  DateTime? _lastTick;
  int _nextSampleAt = 5;
  int _lastSavedAt = 0;

  double get speed => dev.last.speedKmh ?? 0;
  double get incline =>
      settings.manualIncline ?? dev.last.inclinePct ?? targetIncline;
  int? get hr => dev.heartRate;
  bool get active => state != RunState.idle;
  bool get isAiSupervised => goal.type == GoalType.aiCoach;
  int get aiNextCheckInSec =>
      isAiSupervised ? (_nextAiCheckAt - elapsed).clamp(0, 600) : 0;

  double? get paceMinPerKm => speed < 0.5 ? null : 60 / speed;

  int _elapsedNow() {
    final run = _runningSince == null
        ? 0.0
        : DateTime.now().difference(_runningSince!).inMilliseconds / 1000;
    return (_accumSec + run).floor();
  }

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
      GoalType.time || GoalType.aiCoach => (elapsed / (goal.value * 60)).clamp(
        0,
        1,
      ),
      GoalType.distance => (distanceM / 1000 / goal.value).clamp(0, 1),
      GoalType.calories => (kcal / goal.value).clamp(0, 1),
    };
  }

  String get title =>
      program?.name ??
      (goal.type == GoalType.none
          ? tx('Swobodny bieg', 'Free Run')
          : goal.type == GoalType.hrZone
          ? '${tx('Strefa tętna', 'HR Zone')}: ${goal.label}'
          : goal.type == GoalType.aiCoach
          ? goal.label
          : '${tx('Cel', 'Goal')}: ${goal.label}');

  Future<void> begin({WorkoutProgram? program, Goal goal = Goal.none}) async {
    final t = dev.treadmill;
    if (t == null || active) return;
    _runSeq++;
    final seq = _runSeq;
    this.program = program;
    this.goal = goal;
    if (program != null) {
      var acc = 0;
      _segmentEnds = [
        for (final s in program.segments) acc += s.durationSec,
      ];
    } else {
      _segmentEnds = const [];
    }
    _reset();
    WakelockPlus.enable().catchError((_) {});
    state = RunState.countdown;
    countdown = 3;
    notifyListeners();
    unawaited(t.start());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (seq != _runSeq || state != RunState.countdown) return;
      countdown--;
      HapticFeedback.mediumImpact();
      if (countdown <= 0) {
        _timer?.cancel();
        await _startRunning(seq);
      }
      notifyListeners();
    });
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
    _waitingResumeRamp = false;
    _resumeWaitUntil = null;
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
    _lastDataAt = null;
    _pendingGap = 0;
    _lastV = _lastInc = 0;
    _lastDeviceSteps = null;
    _usingDeviceSteps = false;
    _accumSec = 0;
    _runningSince = null;
    _lastTick = null;
    _nextSampleAt = 5;
    _lastSavedAt = 0;
    pausedByDisconnect = false;
    pausedByHardware = false;
    pausedBySafetyKey = false;
    _pausedAt = null;
    _sawBeltStoppedSincePause = false;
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
    _runningSince = _startTime;
    _lastTick = _startTime;
    _lastDataAt = _startTime;
    state = RunState.running;
    dev.keepAlive = true;

    final minS = t.minSpeed;
    _commandedSpeed = (dev.last.speedKmh ?? minS).clamp(minS, t.maxSpeed);
    _lastSentSpeed = -1;

    WorkoutBackground.start(title, tx('Trening rozpoczęty', 'Workout started'));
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
    _dataSub = dev.data.listen(_onData);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick(seq));
    notifyListeners();
  }

  void _onData(TreadmillData d) {
    final now = DateTime.now();
    final sinceData = _lastDataAt == null
        ? 0.0
        : now.difference(_lastDataAt!).inMilliseconds / 1000;
    _lastDataAt = now;
    final counting = state == RunState.running || pausedByDisconnect;

    if (state == RunState.running &&
        (d.safetyStop == true || d.hardwarePaused == true) &&
        elapsed >= 3 &&
        !_waitingResumeRamp) {
      _pauseFromHardware(safety: d.safetyStop == true);
      return;
    }

    if (state == RunState.paused && !pausedByDisconnect) {
      final spd = d.speedKmh;
      if (spd != null && spd < 0.25) _sawBeltStoppedSincePause = true;

      final pausedMs = _pausedAt == null
          ? 9999
          : now.difference(_pausedAt!).inMilliseconds;
      final beltStarted =
          _sawBeltStoppedSincePause &&
          pausedMs >= 1500 &&
          spd != null &&
          spd >= 0.4 &&
          d.safetyStop != true &&
          d.hardwarePaused != true;

      if (beltStarted) {
        _resumeFromHardware(spd);
      }
    }

    if (state == RunState.running && sinceData > _gapThreshold) {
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
      if (counting && _lastDeviceDist != null) {
        final delta = dist - _lastDeviceDist!;
        final maxDelta = 7 * (sinceData < 1 ? 1 : sinceData) + 100;
        if (delta >= 0 && delta <= maxDelta) {
          distanceM += delta;
          if (incline > 0) elevationM += delta * (incline / 100);
          _usingDeviceDist = true;
        }
      }
      _lastDeviceDist = dist;
    }
    final st = d.steps;
    if (st != null) {
      if (counting && _lastDeviceSteps != null) {
        final delta = st - _lastDeviceSteps!;
        if (delta >= 0 && delta < 1000) {
          steps += delta;
          _usingDeviceSteps = true;
        }
      }
      _lastDeviceSteps = st;
    }
  }

  void _pauseFromHardware({bool safety = false}) {
    if (state != RunState.running) return;
    _waitingResumeRamp = false;
    _resumeWaitUntil = null;
    _pauseClock();
    state = RunState.paused;
    pausedByDisconnect = false;
    pausedByHardware = true;
    pausedBySafetyKey = safety;
    _pausedAt = DateTime.now();
    _sawBeltStoppedSincePause = speed < 0.25 || safety;
    _zeroSpeedSec = 0;
    _lastDeviceDist = null;
    _lastDeviceSteps = null;
    _autosave();
    HapticFeedback.heavyImpact();
    WorkoutBackground.update(
      title,
      '${safety ? tx('Klucz bezpieczeństwa', 'Safety stop') : tx('Zatrzymano na bieżni', 'Paused on treadmill')} · ${fmtDuration(elapsed)}',
    );
    notifyListeners();
  }

  void _resumeFromHardware(double? currentBeltSpeed) {
    final t = dev.treadmill;
    if (t == null || state != RunState.paused || pausedByDisconnect) return;
    pausedByDisconnect = false;
    pausedByHardware = false;
    pausedBySafetyKey = false;
    _pausedAt = null;
    _sawBeltStoppedSincePause = false;
    _zeroSpeedSec = 0;
    _pendingGap = 0;
    _lastDataAt = DateTime.now();
    _lastDeviceElapsed = null;
    _resumeClock();
    state = RunState.running;
    _waitingResumeRamp = true;
    _resumeWaitUntil = DateTime.now().add(const Duration(milliseconds: 2500));
    final (minS, maxS) = _speedBounds(t);
    _commandedSpeed = (currentBeltSpeed != null && currentBeltSpeed >= 0.4)
        ? currentBeltSpeed.clamp(minS, maxS)
        : minS;
    _lastSentSpeed = -1;
    if (targetSpeed < minS) {
      targetSpeed = _commandedSpeed;
    }
    HapticFeedback.selectionClick();
    WorkoutBackground.update(
      title,
      '${fmtDuration(elapsed)} · ${(distanceM / 1000).toStringAsFixed(2)} km',
    );
    notifyListeners();
  }

  bool get stepsEstimated => !_usingDeviceSteps;

  void _tick(int seq) {
    if (seq != _runSeq || state != RunState.running) return;

    if (dev.treadmill == null) {
      if (_pendingGap > 0) _creditGap(_pendingGap.clamp(0, 3600).toDouble());
      _pauseClock();
      state = RunState.paused;
      pausedByDisconnect = true;
      pausedByHardware = false;
      pausedBySafetyKey = false;
      _pausedAt = DateTime.now();
      _autosave();
      HapticFeedback.heavyImpact();
      notifyListeners();
      return;
    }

    final now = DateTime.now();
    var dt = now.difference(_lastTick ?? now).inMilliseconds / 1000;
    _lastTick = now;
    elapsed = _elapsedNow();
    if (dt > _gapThreshold) {
      final dataAlreadyBack =
          _lastDataAt != null &&
          now.difference(_lastDataAt!).inMilliseconds / 1000 < dt;
      if (!dataAlreadyBack) _pendingGap = dt;
      dt = 0;
    }

    final staleDataSec = _lastDataAt == null
        ? 0.0
        : now.difference(_lastDataAt!).inMilliseconds / 1000;

    // Gdy bieżnia po wyjęciu klucza (-----) całkowicie przestaje wysyłać dane BLE przy aktywnym zegarze
    if (!_waitingResumeRamp &&
        elapsed >= 6 &&
        targetSpeed >= 1.0 &&
        dt <= 2.5 &&
        staleDataSec >= 4.0) {
      _pauseFromHardware(safety: true);
      return;
    }

    final v = (staleDataSec >= 3.0 && dt <= 2.5) ? 0.0 : speed;

    if (!_waitingResumeRamp && elapsed >= 6 && targetSpeed >= 1.0) {
      if (v < 0.25) {
        _zeroSpeedSec++;
        if (_zeroSpeedSec >= 3) {
          _pauseFromHardware(safety: true);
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
    kcal += _kcalPerSec(v, incline) * dt;
    if (!_usingDeviceSteps && v >= 0.5) {
      steps +=
          v / 3.6 * dt / strideLengthM(settings.heightCm, v, inclinePct: incline);
    }
    if (v > maxSpeed) maxSpeed = v;
    final h = hr;
    if (dev.hrm != null) _usedExternalBand = true;
    if (h != null && h > 0) {
      _hrSum += h * dt;
      _hrWeight += dt;
      if (h > _maxHr) _maxHr = h;
      if (elapsed - _hrTrendAt >= 30) {
        if (_hrSamplePrev != null) {
          _hrTrendBpmPerMin = ((h - _hrSamplePrev!) * 60 / (elapsed - _hrTrendAt))
              .round();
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
    if (elapsed - _lastSavedAt >= 5) {
      _lastSavedAt = elapsed;
      _autosave();
      final rankTag =
          race.active ? ' · #${race.userPlace}/${race.totalRunners}' : '';
      WorkoutBackground.update(
        title,
        '${fmtDuration(elapsed)} · ${(distanceM / 1000).toStringAsFixed(2)} km · ${kcal.round()} kcal$rankTag',
      );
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
          final desired = seg.speed + (seg.endSpeed! - seg.speed) * frac;
          final (minS, maxS) = _speedBounds(dev.treadmill);
          targetSpeed = double.parse(desired.clamp(minS, maxS).toStringAsFixed(1));
        }
      }
    } else if (goal.type == GoalType.hrZone) {
      _stepHrAutoPace(h);
    } else if (goal.type == GoalType.aiCoach) {
      if (elapsed >= goal.value * 60) {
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
      final timedOut =
          _resumeWaitUntil != null && now.isAfter(_resumeWaitUntil!);
      if (v >= 0.3 || timedOut) {
        _waitingResumeRamp = false;
        _resumeWaitUntil = null;
        final minS = dev.treadmill?.minSpeed ?? 1.0;
        _commandedSpeed = v >= 0.3 ? v : minS;
        _lastSentSpeed = -1;
        if (!settings.manualInclineEnabled &&
            (dev.treadmill?.supportsIncline ?? false)) {
          unawaited(dev.treadmill!.setIncline(targetIncline));
        }
        _stepSpeed(dt > 0 ? dt : 1.0);
      }
    } else {
      _stepSpeed(dt > 0 ? dt : 1.0);
    }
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
    _nextAiCheckAt = elapsed + 180;
    notifyListeners();

    final t = dev.treadmill;
    final (minS, maxS) = _speedBounds(t);
    final supportsInc = t?.supportsIncline ?? false;
    final maxInc = t?.maxIncline ?? 12.0;
    final avgHrVal = _hrWeight > 0 ? (_hrSum / _hrWeight).round() : null;
    final targetSec = (goal.value * 60).round();
    final curHr = hr;
    final ceilHr = goal.value2?.round();

    AiSupervisionDecision decision;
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
          targetHrCeiling: ceilHr,
          userManualNote: _userManualNote,
          lastDecisionSummary:
              '$aiCoachMode@${targetSpeed.toStringAsFixed(1)}',
          compactHistoryContext: _cachedAiContext!,
        );
      } catch (e) {
        debugPrint('AI supervision fallback: $e');
        usedOffline = true;
        decision = localCoachDecision(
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
          isApiOffline: true,
        );
      }
    } else {
      decision = localCoachDecision(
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
        isApiOffline: false,
      );
    }

    _aiCheckInFlight = false;
    aiCoachBusy = false;
    if (seq != _runSeq || state != RunState.running) return;

    aiCoachMode = decision.mode;
    aiCoachMessage = decision.message;
    aiCoachOffline = usedOffline;
    _nextAiCheckAt = elapsed + decision.nextCheckSec;
    _userManualNote = null;
    aiCoachLog.add('${fmtDuration(elapsed)} · ${decision.message}');
    if (aiCoachLog.length > 15) aiCoachLog.removeAt(0);

    if (aiCoachAuto && elapsed >= _manualSpeedHoldUntil) {
      await setSpeed(decision.targetSpeed, fromAutoCtrl: true);
      if (decision.targetIncline != null) {
        await setIncline(decision.targetIncline!);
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
    double delta = 0;
    if (currentHr < hrMin) {
      final gap = hrMin - currentHr;
      delta = gap >= 10 ? 0.4 : 0.2;
    } else if (currentHr > hrMax) {
      final gap = currentHr - hrMax;
      delta = gap >= 8 ? -0.5 : -0.3;
    }
    if (delta != 0) {
      unawaited(setSpeed(targetSpeed + delta, fromAutoCtrl: true));
    }
  }

  (double, double) _speedBounds(Treadmill? t) {
    final minS = t?.minSpeed ?? 1.0;
    final limit = settings.speedLimit;
    final rawMax = t == null ? limit : (t.maxSpeed < limit ? t.maxSpeed : limit);
    final maxS = rawMax < minS ? minS : rawMax;
    return (minS, maxS);
  }

  void _stepSpeed(double dt) {
    final t = dev.treadmill;
    if (t == null || targetSpeed <= 0 || state != RunState.running) return;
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

    next = double.parse(next.clamp(minS, maxS).toStringAsFixed(1));
    _commandedSpeed = next;

    if ((next - _lastSentSpeed).abs() >= 0.09) {
      _lastSentSpeed = next;
      unawaited(t.setSpeed(next));
    }
  }

  void _pauseClock() {
    if (_runningSince != null) {
      _accumSec +=
          DateTime.now().difference(_runningSince!).inMilliseconds / 1000;
      _runningSince = null;
    }
    elapsed = _accumSec.floor();
  }

  void _resumeClock() {
    _runningSince = DateTime.now();
    _lastTick = _runningSince;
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
    if (state == RunState.idle) return;
    final t = dev.treadmill;
    final (minS, maxS) = _speedBounds(t);
    targetSpeed = double.parse(kmh.clamp(minS, maxS).toStringAsFixed(1));
    if (!fromAutoCtrl) {
      if (goal.type == GoalType.hrZone) {
        _manualSpeedHoldUntil = elapsed + 20;
      } else if (goal.type == GoalType.aiCoach) {
        _manualSpeedHoldUntil = elapsed + 35;
        _userManualNote =
            'User manually changed speed to ${targetSpeed.toStringAsFixed(1)} km/h';
      }
    }
    if (!settings.smoothSpeedRamp && !_waitingResumeRamp) {
      _commandedSpeed = targetSpeed;
      _lastSentSpeed = targetSpeed;
      await t?.setSpeed(targetSpeed);
    } else if (_commandedSpeed <= 0 && state == RunState.running) {
      _commandedSpeed = (dev.last.speedKmh ?? minS).clamp(minS, maxS);
    }
    notifyListeners();
  }

  Future<void> nudgeSpeed(int dir) =>
      setSpeed(targetSpeed + dir * settings.speedStep);

  Future<void> setIncline(double pct) async {
    if (state == RunState.idle) return;
    final t = dev.treadmill;
    if (settings.manualInclineEnabled || t == null || !t.supportsIncline) return;
    final minI = t.minIncline;
    final maxI = t.maxIncline < minI ? minI : t.maxIncline;
    targetIncline = pct.clamp(minI, maxI);
    if (!_waitingResumeRamp) {
      await t.setIncline(targetIncline);
    }
    notifyListeners();
  }

  Future<void> nudgeIncline(int dir) => setIncline(targetIncline + dir * 1.0);

  Future<bool> togglePause() async {
    if (state == RunState.running) {
      _waitingResumeRamp = false;
      _resumeWaitUntil = null;
      _pauseClock();
      state = RunState.paused;
      pausedByDisconnect = false;
      pausedByHardware = false;
      pausedBySafetyKey = false;
      _pausedAt = DateTime.now();
      _sawBeltStoppedSincePause = speed < 0.25;
      _zeroSpeedSec = 0;
      _lastDeviceDist = null;
      _lastDeviceSteps = null;
      _autosave();
      await dev.treadmill?.pause();
      WorkoutBackground.update(
        title,
        '${tx('Wstrzymano', 'Paused')} · ${fmtDuration(elapsed)}',
      );
      notifyListeners();
      return true;
    }
    if (state == RunState.paused) {
      final t = dev.treadmill;
      if (t == null) return false;
      pausedByDisconnect = false;
      pausedByHardware = false;
      pausedBySafetyKey = false;
      _pausedAt = null;
      _sawBeltStoppedSincePause = false;
      _zeroSpeedSec = 0;
      _pendingGap = 0;
      _lastDataAt = DateTime.now();
      _lastDeviceElapsed = null;
      _resumeClock();
      state = RunState.running;
      _waitingResumeRamp = true;
      _resumeWaitUntil = DateTime.now().add(const Duration(milliseconds: 7000));
      _commandedSpeed = t.minSpeed;
      _lastSentSpeed = -1;
      await t.start();
      notifyListeners();
      return true;
    }
    return false;
  }

  void _applySegment(int i) {
    final p = program;
    if (p == null || i < 0 || i >= p.segments.length) return;
    segmentIndex = i;
    final seg = p.segments[i];
    HapticFeedback.mediumImpact();
    unawaited(setSpeed(seg.speed, fromAutoCtrl: true));
    unawaited(setIncline(seg.incline));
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
    if (state == RunState.idle) return null;
    _runSeq++;
    if (state == RunState.running) _pauseClock();
    _timer?.cancel();
    _timer = null;
    _dataSub?.cancel();
    _dataSub = null;
    dev.keepAlive = false;

    // Natychmiastowe odcięcie rampy prędkości i priorytetowy STOP bieżni
    final t = dev.treadmill;
    final wasAi = isAiSupervised;
    final snap = elapsed >= 20 ? _snapshot(copyLists: true) : null;

    state = RunState.idle;
    targetSpeed = 0;
    targetIncline = 0;
    _commandedSpeed = 0;
    _lastSentSpeed = -1;
    _waitingResumeRamp = false;
    _resumeWaitUntil = null;
    pausedByDisconnect = false;
    pausedByHardware = false;
    pausedBySafetyKey = false;
    _pausedAt = null;
    _sawBeltStoppedSincePause = false;
    _zeroSpeedSec = 0;
    _aiCheckInFlight = false;
    aiCoachBusy = false;

    if (t != null) {
      unawaited(t.stop());
      Future.delayed(const Duration(milliseconds: 650), () {
        if (state == RunState.idle &&
            dev.treadmill == t &&
            (dev.last.speedKmh ?? 0) >= 0.3) {
          unawaited(t.stop());
        }
      });
    }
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
    race.reset();
    notifyListeners();
    return snap;
  }

  WorkoutSession? lastFinished;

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
    _lifecycle.dispose();
    _timer?.cancel();
    _dataSub?.cancel();
    super.dispose();
  }
}