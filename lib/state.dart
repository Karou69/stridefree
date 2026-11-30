// Stan aplikacji: ustawienia, programy, historia, urządzenia i aktywny trening.
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'background.dart';
import 'devices.dart';
import 'l10n.dart';
import 'models.dart';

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
  bool fitshowMiles = prefs.getBool('fsMiles') ?? false;
  bool preferFitShow = prefs.getBool('fsPrefer') ?? false;
  bool showHeartRate = prefs.getBool('showHr') ?? true;
  bool smoothSpeedRamp = prefs.getBool('smoothRamp') ?? true;

  String aiProvider = prefs.getString('aiProv') ?? 'gemini';
  String aiApiKey = prefs.getString('aiKey') ?? '';
  String aiModel = prefs.getString('aiModel') ?? '';
  String aiBaseUrl = prefs.getString('aiUrl') ?? '';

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

  void setShowHeartRate(bool v) {
    prefs.setBool('showHr', showHeartRate = v);
    notifyListeners();
  }

  void setSmoothRamp(bool v) {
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

  int get maxHr => 220 - age;

  Map<String, dynamic> toJson() => {
    'weight': weightKg,
    'height': heightCm,
    'age': age,
    'speedLimit': speedLimit,
    'speedStep': speedStep,
    'weeklyGoal': weeklyGoalKm,
    'manIncEnabled': manualInclineEnabled,
    'manIncPct': manualInclinePct,
    'smoothRamp': smoothSpeedRamp,
  };

  void restore(Map<String, dynamic> j) {
    double? d(String k) => (j[k] as num?)?.toDouble();
    setManualIncline(enabled: j['manIncEnabled'] as bool?, pct: d('manIncPct'));
    if (j['smoothRamp'] is bool) setSmoothRamp(j['smoothRamp'] as bool);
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

  void remove(String id) {
    sessions.removeWhere((s) => s.id == id);
    _save();
  }

  static int _dayBucket(DateTime t) =>
      DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch ~/ 86400000;

  int importMany(Iterable<WorkoutSession> incoming) {
    final byDay = <int, List<WorkoutSession>>{};
    for (final s in sessions) {
      (byDay[_dayBucket(s.start)] ??= []).add(s);
    }

    var added = 0;
    for (final s in incoming) {
      final b = _dayBucket(s.start);
      var dup = false;
      for (var d = b - 1; d <= b + 1 && !dup; d++) {
        final list = byDay[d];
        if (list == null) continue;
        for (final e in list) {
          if (e.start.difference(s.start).inSeconds.abs() < 120 &&
              (e.durationSec - s.durationSec).abs() < 120) {
            dup = true;
            break;
          }
        }
      }
      if (dup) continue;
      sessions.add(s);
      (byDay[b] ??= []).add(s);
      added++;
    }
    if (added > 0) {
      sessions.sort((a, b) => b.start.compareTo(a.start));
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

// ---------------------------------------------------------------------------
class DeviceManager extends ChangeNotifier {
  Treadmill? treadmill;
  HeartRateMonitor? hrm;
  TreadmillData last = const TreadmillData();
  int? strapHr;
  String? error;
  bool busy = false;

  bool keepAlive = false;
  bool reconnecting = false;
  Future<Treadmill> Function()? _lastMake;
  BluetoothDevice? _lastDevice;

  final _dataCtrl = StreamController<TreadmillData>.broadcast();
  Stream<TreadmillData> get data => _dataCtrl.stream;

  StreamSubscription? _dataSub, _connSub, _hrSub;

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
      final m = await HeartRateMonitor.connect(d);
      hrm = m;
      _hrSub = m.heartRate.listen((v) {
        final next = v > 0 ? v : null;
        if (next != strapHr) {
          strapHr = next;
          notifyListeners();
        }
      });
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    }
    busy = false;
    notifyListeners();
  }

  Future<void> disconnectHrm() async {
    await _hrSub?.cancel();
    await hrm?.disconnect();
    hrm = null;
    strapHr = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _dataSub?.cancel();
    _connSub?.cancel();
    _hrSub?.cancel();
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
  late final AppLifecycleListener _lifecycle;

  WorkoutController(this.dev, this.settings, this.history) {
    _lifecycle = AppLifecycleListener(
      onHide: _autosave,
      onPause: _autosave,
      onDetach: _autosave,
    );
  }

  RunState state = RunState.idle;
  int countdown = 0;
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

  // Wykrywanie sprzętowej pauzy z bieżni / pilota
  bool _beltMovedSinceStart = false;
  double _zeroSpeedSec = 0;
  bool _pausedByHardware = false;

  bool pausedByDisconnect = false;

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
      GoalType.none => null,
      GoalType.time => (elapsed / (goal.value * 60)).clamp(0, 1),
      GoalType.distance => (distanceM / 1000 / goal.value).clamp(0, 1),
      GoalType.calories => (kcal / goal.value).clamp(0, 1),
    };
  }

  String get title =>
      program?.name ??
      (goal.type == GoalType.none
          ? tx('Swobodny bieg', 'Free Run')
          : '${tx('Cel', 'Goal')}: ${goal.label}');

  Future<void> begin({WorkoutProgram? program, Goal goal = Goal.none}) async {
    final t = dev.treadmill;
    if (t == null || active) return;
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
      if (state != RunState.countdown) return;
      countdown--;
      HapticFeedback.mediumImpact();
      if (countdown <= 0) {
        _timer?.cancel();
        await _startRunning();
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
    _beltMovedSinceStart = false;
    _zeroSpeedSec = 0;
    _pausedByHardware = false;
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
  }

  Future<void> _startRunning() async {
    final t = dev.treadmill;
    if (t == null) {
      finish();
      return;
    }
    _startTime = DateTime.now();
    _runningSince = _startTime;
    _lastTick = _startTime;
    _lastDataAt = _startTime;
    state = RunState.running;
    dev.keepAlive = true;

    _beltMovedSinceStart = false;
    _zeroSpeedSec = 0;
    _pausedByHardware = false;

    final minS = t.minSpeed;
    _commandedSpeed = (dev.last.speedKmh ?? minS).clamp(minS, t.maxSpeed);
    _lastSentSpeed = -1;

    WorkoutBackground.start(title, tx('Trening rozpoczęty', 'Workout started'));
    if (program != null) {
      _applySegment(0);
    } else {
      await setSpeed(3.0);
    }
    if (settings.smoothSpeedRamp) {
      _stepSpeed(1.0);
    }
    _dataSub = dev.data.listen(_onData);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    notifyListeners();
  }

  void _onData(TreadmillData d) {
    final now = DateTime.now();
    final sinceData = _lastDataAt == null
        ? 0.0
        : now.difference(_lastDataAt!).inMilliseconds / 1000;
    _lastDataAt = now;

    // Auto-wznowienie, jeśli użytkownik wznowił bieg pilotem na bieżni
    if (state == RunState.paused && _pausedByHardware && !pausedByDisconnect) {
      final beltStarted = (d.speedKmh ?? 0) >= 0.5;
      final hwResumed = d.hardwarePaused == false;
      if (beltStarted || hwResumed) {
        _resumeFromHardware();
      }
    }

    if (state == RunState.running) {
      if ((d.speedKmh ?? 0) >= 0.5 || d.hardwarePaused == false) {
        _beltMovedSinceStart = true;
      }
      if (_beltMovedSinceStart &&
          !_waitingResumeRamp &&
          d.hardwarePaused == true &&
          (d.speedKmh ?? speed) < 0.5) {
        _pauseFromHardware();
        return;
      }
    }

    final counting = state == RunState.running || pausedByDisconnect;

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
          elevationM += delta * (incline / 100);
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

  bool get stepsEstimated => !_usingDeviceSteps;

  void _pauseFromHardware() {
    if (state != RunState.running) return;
    _waitingResumeRamp = false;
    _resumeWaitUntil = null;
    _pauseClock();
    state = RunState.paused;
    pausedByDisconnect = false;
    _pausedByHardware = true;
    _zeroSpeedSec = 0;
    _lastDeviceDist = null;
    _lastDeviceSteps = null;
    _autosave();
    WorkoutBackground.update(
      title,
      '${tx('Wstrzymano', 'Paused')} · ${fmtDuration(elapsed)}',
    );
    HapticFeedback.heavyImpact();
    notifyListeners();
  }

  void _resumeFromHardware() {
    if (state != RunState.paused || !_pausedByHardware) return;
    _pausedByHardware = false;
    _beltMovedSinceStart = true;
    _zeroSpeedSec = 0;
    _pendingGap = 0;
    _lastDataAt = DateTime.now();
    _lastDeviceElapsed = null;
    _resumeClock();
    state = RunState.running;
    _waitingResumeRamp = true;
    _resumeWaitUntil = DateTime.now().add(const Duration(milliseconds: 3500));
    _commandedSpeed = speed >= 0.5 ? speed : (dev.treadmill?.minSpeed ?? 1.0);
    _lastSentSpeed = -1;
    notifyListeners();
  }

  void _tick() {
    if (state != RunState.running) return;

    if (dev.treadmill == null) {
      if (_pendingGap > 0) _creditGap(_pendingGap.clamp(0, 3600).toDouble());
      _pauseClock();
      state = RunState.paused;
      pausedByDisconnect = true;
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

    final v = speed;
    if (v >= 0.5) {
      _beltMovedSinceStart = true;
    }

    // Fallback dla bieżni FTMS bez 0x2ADA: jeśli pas już wcześniej jechał i nagle stanął na >= 3 s
    if (_beltMovedSinceStart && !_waitingResumeRamp && targetSpeed >= 1.0) {
      if (v < 0.2) {
        _zeroSpeedSec += dt > 0 ? dt : 1.0;
        if (_zeroSpeedSec >= 3.0) {
          _pauseFromHardware();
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
      elevationM += v / 3.6 * dt * (incline / 100);
    }
    kcal += _kcalPerSec(v, incline) * dt;
    if (!_usingDeviceSteps && v >= 0.5) {
      steps += v / 3.6 * dt / strideLengthM(settings.heightCm, v);
    }
    if (v > maxSpeed) maxSpeed = v;
    final h = hr;
    if (h != null && h > 0) {
      _hrSum += h * dt;
      _hrWeight += dt;
      if (h > _maxHr) _maxHr = h;
    }
    while (elapsed >= _nextSampleAt) {
      speedSamples.add(v);
      hrSamples.add(h ?? 0);
      _nextSampleAt += 5;
    }
    if (elapsed - _lastSavedAt >= 5) {
      _lastSavedAt = elapsed;
      _autosave();
      WorkoutBackground.update(
        title,
        '${fmtDuration(elapsed)} · ${(distanceM / 1000).toStringAsFixed(2)} km · ${kcal.round()} kcal',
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
    } else {
      final done = switch (goal.type) {
        GoalType.none => false,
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

  (double, double) _speedBounds(Treadmill? t) {
    final minS = t?.minSpeed ?? 1.0;
    final limit = settings.speedLimit;
    final rawMax = t == null ? limit : (t.maxSpeed < limit ? t.maxSpeed : limit);
    final maxS = rawMax < minS ? minS : rawMax;
    return (minS, maxS);
  }

  void _stepSpeed(double dt) {
    final t = dev.treadmill;
    if (t == null || targetSpeed <= 0) return;
    final (minS, maxS) = _speedBounds(t);

    final goal = targetSpeed.clamp(minS, maxS);

    double next;
    if (!settings.smoothSpeedRamp) {
      next = goal;
    } else {
      final maxStep = (0.6 * dt).clamp(0.1, 1.2);
      final delta = goal - _commandedSpeed;
      if (delta.abs() <= maxStep) {
        next = goal;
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
      elevationM += _lastV / 3.6 * sec * (_lastInc / 100);
    }
    kcal += _kcalPerSec(_lastV, _lastInc) * sec;
    if (!_usingDeviceSteps) {
      steps += _lastV / 3.6 * sec / strideLengthM(settings.heightCm, _lastV);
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

  Future<void> setSpeed(double kmh) async {
    final t = dev.treadmill;
    final (minS, maxS) = _speedBounds(t);
    targetSpeed = double.parse(kmh.clamp(minS, maxS).toStringAsFixed(1));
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
      _pausedByHardware = false;
      _zeroSpeedSec = 0;
      _pauseClock();
      state = RunState.paused;
      pausedByDisconnect = false;
      _lastDeviceDist = null;
      _lastDeviceSteps = null;
      _autosave();
      await dev.treadmill?.stop();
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
      final wasHwPaused = _pausedByHardware;
      _pausedByHardware = false;
      _beltMovedSinceStart = false;
      _zeroSpeedSec = 0;
      pausedByDisconnect = false;
      _pendingGap = 0;
      _lastDataAt = DateTime.now();
      _lastDeviceElapsed = null;
      _resumeClock();
      state = RunState.running;
      _waitingResumeRamp = true;
      _resumeWaitUntil = DateTime.now().add(const Duration(milliseconds: 3500));
      _commandedSpeed = t.minSpeed;
      _lastSentSpeed = -1;
      notifyListeners();
      if (wasHwPaused) {
        // Jeśli pauzę wymusiła bieżnia/pilot, wyczyść ją najpierw przez stop -> start
        await t.stop();
        await Future.delayed(const Duration(milliseconds: 350));
        if (state != RunState.running || dev.treadmill != t) return true;
      }
      await t.start();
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
    unawaited(setSpeed(seg.speed));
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
        speedSamples: copyLists ? List<double>.from(speedSamples) : speedSamples,
        hrSamples: copyLists ? List<int>.from(hrSamples) : hrSamples,
      );

  void _autosave() {
    if (state != RunState.running && state != RunState.paused) return;
    if (elapsed < 20) return;
    prefs.setString(_kActiveWorkout, jsonEncode(_snapshot().toJson()));
  }

  void _clearAutosave() => prefs.remove(_kActiveWorkout);

  WorkoutSession? finish() {
    if (state == RunState.idle) return null;
    if (state == RunState.running) _pauseClock();
    _timer?.cancel();
    _dataSub?.cancel();
    dev.keepAlive = false;
    dev.treadmill?.stop();
    WakelockPlus.disable().catchError((_) {});
    WorkoutBackground.stop();
    WorkoutSession? s;
    if (elapsed >= 20) {
      s = _snapshot(copyLists: true);
      history.add(s);
    }
    _clearAutosave();
    lastFinished = s;
    state = RunState.idle;
    targetSpeed = 0;
    targetIncline = 0;
    _commandedSpeed = 0;
    _lastSentSpeed = -1;
    _waitingResumeRamp = false;
    _resumeWaitUntil = null;
    _beltMovedSinceStart = false;
    _zeroSpeedSec = 0;
    _pausedByHardware = false;
    pausedByDisconnect = false;
    notifyListeners();
    return s;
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