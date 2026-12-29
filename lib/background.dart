// Foreground service treningu (connectedDevice): jedno ongoing powiadomienie,
// aktualizowane najwyżej raz na 5 s i tylko po zmianie skwantowanych danych.
// Gorąca ścieżka porównuje inty; stringi powstają dopiero przy publikacji.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'app_logger.dart';
import 'l10n.dart';

final bool _isAndroid = defaultTargetPlatform == TargetPlatform.android;
const List<ForegroundServiceTypes> _kConnectedDeviceService = [
  ForegroundServiceTypes.connectedDevice,
];

abstract final class WorkoutNotificationAction {
  static const int open = 1;
  static const int togglePause = 2;
}

abstract final class WorkoutNotificationFlags {
  static const int countdown = 1 << 0;
  static const int running = 1 << 1;
  static const int paused = 1 << 2;
  static const int safetyStop = 1 << 3;
  static const int disconnected = 1 << 4;
  static const int hardwarePaused = 1 << 5;
}

typedef WorkoutNotificationActionHandler = void Function(int action);

/// Skwantowany snapshot: same inty poza tytułem, zero double'ów i closure'ów
/// w porównaniu throttlingu.
class WorkoutNotificationSnapshot {
  final String title;
  final int elapsedSec;
  final int distanceM;
  final int speedTenths;
  final int hr;
  final int kcal;
  final int flags;
  final bool isDemo;

  const WorkoutNotificationSnapshot({
    required this.title,
    required this.elapsedSec,
    required this.distanceM,
    required this.speedTenths,
    required this.hr,
    required this.kcal,
    required this.flags,
    this.isDemo = false,
  });

  @pragma('vm:prefer-inline')
  bool get _canToggle =>
      (flags &
              (WorkoutNotificationFlags.countdown |
                  WorkoutNotificationFlags.safetyStop |
                  WorkoutNotificationFlags.disconnected)) ==
          0 &&
      (flags &
              (WorkoutNotificationFlags.running |
                  WorkoutNotificationFlags.paused)) !=
          0;

  String get text {
    final b = StringBuffer();
    if ((flags & WorkoutNotificationFlags.safetyStop) != 0) {
      b.write(tx('Klucz bezpieczeństwa', 'Safety stop'));
    } else if ((flags & WorkoutNotificationFlags.disconnected) != 0) {
      b.write(tx('Utracono połączenie', 'Connection lost'));
    } else if ((flags & WorkoutNotificationFlags.countdown) != 0) {
      b.write(tx('Start za chwilę', 'Starting shortly'));
    } else if ((flags & WorkoutNotificationFlags.paused) != 0) {
      b.write(
        (flags & WorkoutNotificationFlags.hardwarePaused) != 0
            ? tx('Zatrzymano na bieżni', 'Paused on treadmill')
            : tx('Wstrzymano', 'Paused'),
      );
    } else {
      b.write(tx('Trening aktywny', 'Workout active'));
    }

    final sec = elapsedSec < 0 ? 0 : elapsedSec;
    final h = sec ~/ 3600;
    final m = (sec - h * 3600) ~/ 60;
    final s = sec - h * 3600 - m * 60;
    b.write(' · ');
    if (h > 0) b.write('$h:');
    if (m < 10) b.write('0');
    b.write('$m:');
    if (s < 10) b.write('0');
    b.write(s);

    final distanceHundredthsKm = (distanceM < 0 ? 0 : distanceM) ~/ 10;
    b.write(
      ' · ${distanceHundredthsKm ~/ 100}.'
      '${(distanceHundredthsKm % 100).toString().padLeft(2, '0')} km',
    );
    final speed = speedTenths < 0 ? 0 : speedTenths;
    b.write(' · ${speed ~/ 10}.${speed % 10} km/h');
    if (hr > 0) b.write(' · $hr bpm');
    if (kcal > 0) b.write(' · $kcal kcal');
    return b.toString();
  }

  List<NotificationButton> get buttons => [
    if (_canToggle)
      NotificationButton(
        id: 'toggle',
        text: (flags & WorkoutNotificationFlags.paused) != 0
            ? tx('Wznów', 'Resume')
            : tx('Pauza', 'Pause'),
      ),
    NotificationButton(id: 'open', text: tx('Otwórz', 'Open')),
  ];
}

enum WorkoutNotificationRoute { foregroundService, plainNotification }

/// Demo nie ma prawdziwego urządzenia BLE, więc nie może uczciwie używać
/// FGS connectedDevice. Dla prawdziwej bieżni FGS jest podstawą, a zwykłe
/// powiadomienie jest tylko fallbackiem po nieudanym starcie/aktualizacji.
abstract final class WorkoutNotificationRouting {
  static WorkoutNotificationRoute initial({required bool isDemo}) => isDemo
      ? WorkoutNotificationRoute.plainNotification
      : WorkoutNotificationRoute.foregroundService;

  static WorkoutNotificationRoute afterForegroundResult({
    required bool isDemo,
    required bool foregroundOk,
  }) => isDemo || !foregroundOk
      ? WorkoutNotificationRoute.plainNotification
      : WorkoutNotificationRoute.foregroundService;
}

/// Bramka 5 s: caller może wołać co sekundę, publikacja przejdzie tylko przy
/// zmianie bucketu czasu, stanu, tytułu albo wymuszeniu (pauza/wznowienie/tło).
class WorkoutNotificationGate {
  WorkoutNotificationSnapshot? _last;

  bool accept(WorkoutNotificationSnapshot next, {bool force = false}) {
    final last = _last;
    if (!force &&
        last != null &&
        last.title == next.title &&
        last.flags == next.flags &&
        last.isDemo == next.isDemo &&
        last.elapsedSec ~/ 5 == next.elapsedSec ~/ 5) {
      return false;
    }
    _last = next;
    return true;
  }

  void reset() => _last = null;
}

@pragma('vm:entry-point')
void workoutNotificationCallback() {
  FlutterForegroundTask.setTaskHandler(_WorkoutNotificationTaskHandler());
}

class _WorkoutNotificationTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onNotificationButtonPressed(String id) {
    FlutterForegroundTask.sendDataToMain(
      id == 'toggle'
          ? WorkoutNotificationAction.togglePause
          : WorkoutNotificationAction.open,
    );
  }

  @override
  void onNotificationPressed() {
    FlutterForegroundTask.sendDataToMain(WorkoutNotificationAction.open);
  }
}

typedef WorkoutNotificationPublishHandler =
    Future<bool> Function(WorkoutNotificationSnapshot snapshot);

/// Serializuje operacje foreground service i łączy oczekujące publikacje w
/// najnowszy snapshot. Nowsza publikacja nigdy nie anuluje startu ani nie
/// wywołuje stopService; stop jest kolejną operacją w tej samej kolejce.
class WorkoutNotificationQueue {
  WorkoutNotificationQueue(this._publish, this._stop);

  final WorkoutNotificationPublishHandler _publish;
  final Future<void> Function() _stop;
  final WorkoutNotificationGate _gate = WorkoutNotificationGate();

  Future<void> _chain = Future<void>.value();
  WorkoutNotificationSnapshot? _pending;
  int _pendingGeneration = 0;
  int _generation = 0;
  int _barrierGeneration = -1;
  bool _drainQueued = false;

  Future<void> get idle => _chain;

  void publish(WorkoutNotificationSnapshot snapshot, {bool force = false}) {
    if (!_gate.accept(snapshot, force: force)) return;
    _pending = snapshot;
    _pendingGeneration = _generation;
    _scheduleDrain();
  }

  Future<void> stop() {
    final generation = ++_generation;
    _barrierGeneration = generation;
    _pending = null;
    _gate.reset();
    _chain = _chain.then((_) async {
      await _stop();
      if (_barrierGeneration == generation) {
        _barrierGeneration = -1;
        if (_pending != null) _scheduleDrain();
      }
    });
    return _chain;
  }

  void _scheduleDrain() {
    if (_drainQueued) return;
    _drainQueued = true;
    _chain = _chain.then((_) => _drain());
  }

  Future<void> _drain() async {
    try {
      while (_pending != null && _pendingGeneration != _barrierGeneration) {
        final snapshot = _pending!;
        final generation = _pendingGeneration;
        _pending = null;
        if (generation != _generation) continue;
        final ok = await _publish(snapshot);
        if (!ok) _gate.reset();
      }
    } finally {
      _drainQueued = false;
    }
  }
}

class WorkoutBackground {
  static bool _initialized = false;
  static bool _running = false;
  static bool _foregroundPossiblyRunning = false;
  static bool _portReady = false;
  static bool _actionChannelReady = false;
  static WorkoutNotificationActionHandler? _actionHandler;
  static final WorkoutNotificationQueue _queue = WorkoutNotificationQueue(
    _publishNow,
    _stopNow,
  );

  /// Czy Android przyznał POST_NOTIFICATIONS. Bez zgody service nadal działa
  /// dla BLE, ale system może ukryć powiadomienie.
  static bool notificationPermissionGranted = false;
  static bool _permissionRequested = false;
  static NotificationPermission? _loggedPermission;
  static bool _plainActive = false;
  static String? _loggedRoute;
  static const MethodChannel _plainChannel = MethodChannel(
    'stridefree/workout_notification',
  );

  static void bindActions(WorkoutNotificationActionHandler handler) {
    _actionHandler = handler;
    if (!_isAndroid) return;
    if (!_portReady) {
      FlutterForegroundTask.initCommunicationPort();
      FlutterForegroundTask.addTaskDataCallback(_onTaskData);
      _portReady = true;
    }
    if (!_actionChannelReady) {
      _actionChannelReady = true;
      _plainChannel.setMethodCallHandler((call) async {
        // Kliknięcie zwykłego powiadomienia (demo / fallback FGS) wraca przez
        // MainActivity.onNewIntent jako wywołanie natywne na tym kanale.
        if (call.method == 'openWorkout') {
          _actionHandler?.call(WorkoutNotificationAction.open);
        }
        return null;
      });
    }
  }

  static void _onTaskData(Object data) {
    if (data is int) _actionHandler?.call(data);
  }

  static void _init() {
    if (_initialized) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        // Nowy kanał: stary 'workout' miał LOW i Android nie pozwala podnieść
        // importance istniejącego kanału. DEFAULT = widoczne, bez dźwięku.
        channelId: 'workout_v2',
        channelName: tx('Aktywny trening', 'Active workout'),
        channelDescription: tx(
          'Wyświetlane podczas treningu; zapobiega zamknięciu aplikacji w tle.',
          'Shown during a workout; keeps the app from being closed.',
        ),
        channelImportance: NotificationChannelImportance.DEFAULT,
        priority: NotificationPriority.DEFAULT,
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
        // Plugin 11.x przy true zatrzymuje service, gdy ostatnia Activity
        // przejdzie w paused, czyli dokładnie po wyjściu z aplikacji.
        // Powiadomienie treningu ma wtedy zostać, więc jawnie false.
        stopWithTask: false,
      ),
    );
    _initialized = true;
    _foregroundPossiblyRunning = true;
  }

  static Future<void> publish(
    WorkoutNotificationSnapshot snapshot, {
    bool force = false,
  }) async {
    if (!_isAndroid) return;
    _queue.publish(snapshot, force: force);
  }

  static Future<bool> _publishNow(WorkoutNotificationSnapshot snapshot) async {
    try {
      // Zgoda jest sprawdzana raz na sesję: co 5 s nie potrzeba IPC do systemu.
      await _ensureNotificationPermission();
      final mode = snapshot.isDemo ? 'demo' : 'real';

      if (WorkoutNotificationRouting.initial(isDemo: snapshot.isDemo) ==
          WorkoutNotificationRoute.plainNotification) {
        // Demo celowo omija FGS connectedDevice: bez przyznanego runtime
        // BLUETOOTH_* Android 14+ odrzuca startForeground SecurityException.
        await _stopForegroundServiceIfRunning();
        final ok = await _showPlainNotification(snapshot);
        _logRoute(
          'mode=$mode route=plain ok=$ok permission=$notificationPermissionGranted',
        );
        return ok;
      }

      _init();
      final title = snapshot.title;
      final text = snapshot.text;
      final buttons = snapshot.buttons;
      var alreadyRunning =
          _running || await FlutterForegroundTask.isRunningService;

      var result = alreadyRunning
          ? await FlutterForegroundTask.updateService(
              notificationTitle: title,
              notificationText: text,
              notificationButtons: buttons,
              callback: workoutNotificationCallback,
            )
          : await FlutterForegroundTask.startService(
              serviceId: 1001,
              serviceTypes: _kConnectedDeviceService,
              notificationTitle: title,
              notificationText: text,
              notificationButtons: buttons,
              callback: workoutNotificationCallback,
            );

      // Service mógł zostać zatrzymany przez system między sprawdzeniem a
      // update albo wystartować inną ścieżką między sprawdzeniem a start.
      // Jedna próba przeciwną operacją zamiast gubienia publikacji.
      if (result is ServiceRequestFailure) {
        final runningNow = await FlutterForegroundTask.isRunningService;
        if (runningNow != alreadyRunning) {
          alreadyRunning = runningNow;
          result = alreadyRunning
              ? await FlutterForegroundTask.updateService(
                  notificationTitle: title,
                  notificationText: text,
                  notificationButtons: buttons,
                  callback: workoutNotificationCallback,
                )
              : await FlutterForegroundTask.startService(
                  serviceId: 1001,
                  serviceTypes: _kConnectedDeviceService,
                  notificationTitle: title,
                  notificationText: text,
                  notificationButtons: buttons,
                  callback: workoutNotificationCallback,
                );
        }
      }

      final wasRunning = _running;
      _running = result is ServiceRequestSuccess;
      if (_running) {
        await _cancelPlainNotification();
        if (!wasRunning || !alreadyRunning) {
          AppLogger.log(
            'NOTIF',
            'mode=$mode route=foreground started permission=$notificationPermissionGranted',
          );
        }
        _loggedRoute = 'mode=$mode route=foreground ok=true';
        return true;
      }

      AppLogger.log(
        'NOTIF',
        'mode=$mode route=foreground ${alreadyRunning ? 'update' : 'start'} failed: $result; trying plain fallback',
      );
      // Awaria może oznaczać cofnięcie POST_NOTIFICATIONS w trakcie treningu.
      await _ensureNotificationPermission(force: true);
      final fallbackOk = await _showPlainNotification(snapshot);
      _logRoute(
        'mode=$mode route=plain-fallback ok=$fallbackOk permission=$notificationPermissionGranted',
      );
      return fallbackOk;
    } catch (e) {
      AppLogger.log(
        'NOTIF',
        'mode=${snapshot.isDemo ? 'demo' : 'real'} publish exception: $e; trying plain fallback',
      );
      _running = false;
      try {
        final fallbackOk = await _showPlainNotification(snapshot);
        _logRoute(
          'mode=${snapshot.isDemo ? 'demo' : 'real'} route=plain-fallback ok=$fallbackOk permission=$notificationPermissionGranted',
        );
        return fallbackOk;
      } catch (fallbackError) {
        AppLogger.log('NOTIF', 'plain fallback exception: $fallbackError');
        return false;
      }
    }
  }

  static void _logRoute(String message) {
    if (_loggedRoute == message) return;
    _loggedRoute = message;
    AppLogger.log('NOTIF', message);
  }

  static Future<bool> _showPlainNotification(
    WorkoutNotificationSnapshot snapshot,
  ) async {
    final result = await _plainChannel.invokeMethod<bool>('show', {
      'title': snapshot.title,
      'text': snapshot.text,
      'openLabel': tx('Otwórz', 'Open'),
      'channelName': tx('Aktywny trening', 'Active workout'),
      'channelDescription': tx(
        'Wyświetlane podczas treningu.',
        'Shown during a workout.',
      ),
      // Demo nie trzyma procesu przy życiu przez FGS, więc jego powiadomienie
      // musi dać się zamknąć; fallback dla prawdziwej bieżni pozostaje ongoing.
      'ongoing': !snapshot.isDemo,
    });
    _plainActive = result ?? false;
    return _plainActive;
  }

  static Future<void> _cancelPlainNotification({bool force = false}) async {
    if (!_plainActive && !force) return;
    try {
      await _plainChannel.invokeMethod<void>('cancel');
    } catch (e) {
      AppLogger.log('NOTIF', 'plain notification cancel exception: $e');
    } finally {
      _plainActive = false;
    }
  }

  static Future<void> _stopForegroundServiceIfRunning() async {
    // Demo nigdy nie uruchamia FGS; bez tego flagu co 5 s byłoby dodatkowe
    // zapytanie isRunningService przez MethodChannel.
    if (!_foregroundPossiblyRunning) {
      _running = false;
      return;
    }
    final running = _running || await FlutterForegroundTask.isRunningService;
    if (!running) {
      _running = false;
      _foregroundPossiblyRunning = false;
      return;
    }
    final result = await FlutterForegroundTask.stopService();
    _running = false;
    if (result is ServiceRequestSuccess) {
      _foregroundPossiblyRunning = false;
    } else if (result is ServiceRequestFailure) {
      AppLogger.log(
        'NOTIF',
        'foreground service stop before demo failed: $result',
      );
    }
  }

  static Future<void> _ensureNotificationPermission({bool force = false}) async {
    if (!force && notificationPermissionGranted) return;
    var permission = await FlutterForegroundTask.checkNotificationPermission();
    if (permission != NotificationPermission.granted && !_permissionRequested) {
      _permissionRequested = true;
      permission = await FlutterForegroundTask.requestNotificationPermission();
    }
    notificationPermissionGranted =
        permission == NotificationPermission.granted;
    if (_loggedPermission != permission) {
      AppLogger.log(
        'NOTIF',
        'POST_NOTIFICATIONS permission=$permission granted=$notificationPermissionGranted',
      );
      _loggedPermission = permission;
    }
  }

  static Future<void> stop() async {
    if (!_isAndroid) return;
    await _queue.stop();
  }

  static Future<void> _stopNow() async {
    _permissionRequested = false;
    _loggedPermission = null;
    _loggedRoute = null;
    await _cancelPlainNotification(force: true);
    if (!_initialized) {
      _running = false;
      return;
    }
    try {
      final result = await FlutterForegroundTask.stopService();
      if (result is ServiceRequestFailure) {
        AppLogger.log('NOTIF', 'foreground service stop failed: $result');
      } else {
        _foregroundPossiblyRunning = false;
        AppLogger.log('NOTIF', 'foreground service stopped');
      }
    } catch (e) {
      AppLogger.log('NOTIF', 'foreground service stop exception: $e');
    } finally {
      _running = false;
    }
  }
}
