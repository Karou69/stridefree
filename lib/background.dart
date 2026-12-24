import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'l10n.dart';

final bool _isAndroid = defaultTargetPlatform == TargetPlatform.android;
const List<ForegroundServiceTypes> _kConnectedDeviceService = [
  ForegroundServiceTypes.connectedDevice,
];

class WorkoutBackground {
  static bool _initialized = false;
  static bool _running = false;
  static int _opSeq = 0;
  static String? _lastTitle;
  static String? _lastText;

  static void _init() {
    if (_initialized) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'workout',
        channelName: tx('Aktywny trening', 'Active workout'),
        channelDescription: tx(
          'Wyświetlane podczas treningu; zapobiega zamknięciu aplikacji w tle.',
          'Shown during a workout; keeps the app from being closed.',
        ),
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

  @pragma('vm:prefer-inline')
  static Future<void> start(String title, String text) async {
    if (!_isAndroid) return;
    final seq = ++_opSeq;
    try {
      _init();
      final perm = await FlutterForegroundTask.checkNotificationPermission();
      if (seq != _opSeq) return;
      if (perm != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
        if (seq != _opSeq) return;
      }
      _lastTitle = title;
      _lastText = text;
      if (_running || await FlutterForegroundTask.isRunningService) {
        if (seq != _opSeq) {
          await _stopServiceSafe();
          return;
        }
        _running = true;
        await FlutterForegroundTask.updateService(
          notificationTitle: title,
          notificationText: text,
        );
      } else {
        if (seq != _opSeq) return;
        await FlutterForegroundTask.startService(
          serviceId: 1001,
          serviceTypes: _kConnectedDeviceService,
          notificationTitle: title,
          notificationText: text,
        );
        if (seq != _opSeq) {
          await _stopServiceSafe();
          return;
        }
        _running = true;
      }
    } catch (e) {
      debugPrint('Foreground service error: $e');
    }
  }

  static Future<void> update(String title, String text) async {
    if (!_isAndroid || !_initialized || !_running) return;
    if (_lastTitle == title && _lastText == text) return;
    _lastTitle = title;
    _lastText = text;
    try {
      await FlutterForegroundTask.updateService(
        notificationTitle: title,
        notificationText: text,
      );
    } catch (e) {
      debugPrint('Foreground update error: $e');
    }
  }

  static Future<void> stop() async {
    if (!_isAndroid) return;
    _opSeq++;
    _running = false;
    _lastTitle = null;
    _lastText = null;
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
