// Foreground service treningu (connectedDevice): jedno ongoing powiadomienie,
// aktualizowane najwyżej raz na 5 s i tylko po zmianie skwantowanych danych.
// Gorąca ścieżka porównuje inty; stringi powstają dopiero przy publikacji.
import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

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

  const WorkoutNotificationSnapshot({
    required this.title,
    required this.elapsedSec,
    required this.distanceM,
    required this.speedTenths,
    required this.hr,
    required this.kcal,
    required this.flags,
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

class WorkoutBackground {
  static bool _initialized = false;
  static bool _running = false;
  static bool _portReady = false;
  static int _opSeq = 0;
  static final WorkoutNotificationGate _gate = WorkoutNotificationGate();
  static WorkoutNotificationActionHandler? _actionHandler;

  /// Czy Android przyznał POST_NOTIFICATIONS. Bez zgody service nadal działa
  /// dla BLE, ale system może ukryć powiadomienie.
  static bool notificationPermissionGranted = false;
  static bool _permissionKnown = false;

  static void bindActions(WorkoutNotificationActionHandler handler) {
    _actionHandler = handler;
    if (!_isAndroid || _portReady) return;
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.addTaskDataCallback(_onTaskData);
    _portReady = true;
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
        stopWithTask: true,
      ),
    );
    _initialized = true;
  }

  static Future<void> publish(
    WorkoutNotificationSnapshot snapshot, {
    bool force = false,
  }) async {
    if (!_isAndroid || !_gate.accept(snapshot, force: force)) return;
    final seq = ++_opSeq;
    try {
      _init();
      if (!_permissionKnown || !notificationPermissionGranted) {
        var permission =
            await FlutterForegroundTask.checkNotificationPermission();
        if (seq != _opSeq) return;
        if (permission != NotificationPermission.granted) {
          permission =
              await FlutterForegroundTask.requestNotificationPermission();
          if (seq != _opSeq) return;
        }
        notificationPermissionGranted =
            permission == NotificationPermission.granted;
        _permissionKnown = true;
      }

      final title = snapshot.title;
      final text = snapshot.text;
      final buttons = snapshot.buttons;
      final alreadyRunning =
          _running || await FlutterForegroundTask.isRunningService;
      if (seq != _opSeq) return;

      final result = alreadyRunning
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
      if (seq != _opSeq) {
        await _stopServiceSafe();
        return;
      }
      _running = result is ServiceRequestSuccess;
      if (!_running) {
        debugPrint('Foreground service error: $result');
        _gate.reset();
      }
    } catch (e) {
      debugPrint('Foreground service error: $e');
      _running = false;
      _gate.reset();
    }
  }

  static Future<void> stop() async {
    if (!_isAndroid) return;
    _opSeq++;
    _running = false;
    _gate.reset();
    _permissionKnown = false;
    if (!_initialized) return;
    await _stopServiceSafe();
  }

  static Future<void> _stopServiceSafe() async {
    try {
      await FlutterForegroundTask.stopService();
    } catch (e) {
      debugPrint('Foreground stop error: $e');
    }
  }
}
