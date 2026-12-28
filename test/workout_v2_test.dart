import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stride_free/background.dart';
import 'package:stride_free/device_manager.dart';
import 'package:stride_free/main.dart';
import 'package:stride_free/models.dart';
import 'package:stride_free/screens/home.dart';
import 'package:stride_free/screens/settings.dart';
import 'package:stride_free/screens/workout.dart';
import 'package:stride_free/state.dart';
import 'package:stride_free/ui_scale.dart';

class _Harness {
  late final SettingsStore settings;
  late final HistoryStore history;
  late final ProgramStore programs;
  late final BleDeviceManager devices;
  late final WorkoutController workout;

  Future<void> init({Map<String, Object> values = const {'lang': 'pl'}}) async {
    SharedPreferences.setMockInitialValues(values);
    prefs = await SharedPreferences.getInstance();
    settings = SettingsStore()..applyLanguage();
    history = HistoryStore();
    programs = ProgramStore();
    devices = BleDeviceManager();
    workout = WorkoutController(devices, settings, history, programs: programs);
  }

  Widget app(Widget home) => MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: history),
      ChangeNotifierProvider.value(value: programs),
      ChangeNotifierProvider.value(value: devices),
      ChangeNotifierProvider.value(value: workout),
    ],
    child: home,
  );

  Future<void> dispose() async {
    workout.dispose();
    await devices.disconnect();
  }
}

WorkoutNotificationSnapshot _snapshot({
  int elapsed = 61,
  int flags = WorkoutNotificationFlags.running,
  bool isDemo = false,
}) => WorkoutNotificationSnapshot(
  title: 'Swobodny bieg',
  elapsedSec: elapsed,
  distanceM: 1234,
  speedTenths: 85,
  hr: 141,
  kcal: 77,
  flags: flags,
  isDemo: isDemo,
);

void main() {
  test('UI scale auto is phone-safe, tablet-large and manual wins', () {
    expect(UiScale.effective(0, 412), 1);
    expect(UiScale.effective(0, 600), 1);
    expect(UiScale.effective(0, 800), closeTo(1.333, 0.001));
    expect(UiScale.effective(0, 1200), 1.6);
    expect(UiScale.effective(200, 412), 2);
    expect(UiScale.normalizePercent(83), 85);
    expect(UiScale.normalizePercent(999), 200);

    const mq = MediaQueryData(
      size: Size(800, 1280),
      devicePixelRatio: 2,
      padding: EdgeInsets.only(top: 24),
      viewInsets: EdgeInsets.only(bottom: 300),
    );
    final scaled = UiScale.apply(mq, 200);
    expect(scaled.size, const Size(400, 640));
    expect(scaled.devicePixelRatio, 4);
    expect(scaled.padding.top, 12);
    expect(scaled.viewInsets.bottom, 150);
  });

  test('UI scale persists and Auto resets manual choice', () async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);

    h.settings.setUiScalePercent(175);
    expect(prefs.getInt('uiScalePct'), 175);
    expect(SettingsStore().uiScalePercent, 175);

    h.settings.setUiScalePercent(UiScale.autoPercent);
    expect(prefs.getInt('uiScalePct'), 0);
    expect(SettingsStore().uiScalePercent, 0);
  });

  testWidgets('UI scale changes rendered size and hit test', (tester) async {
    const targetKey = ValueKey('ui-scale-target');
    var taps = 0;

    Future<void> pumpScale(
      int percent, {
      Size physicalSize = const Size(400, 300),
      double devicePixelRatio = 1,
    }) async {
      tester.view.physicalSize = physicalSize;
      tester.view.devicePixelRatio = devicePixelRatio;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) =>
              UiScaleScope(percent: percent, child: child!),
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              key: targetKey,
              width: 100,
              height: 50,
              child: ElevatedButton(
                onPressed: () => taps++,
                child: const Text('X'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await pumpScale(200);
    var rect = tester.getRect(find.byKey(targetKey));
    expect(rect.width, closeTo(200, 0.01));
    expect(rect.height, closeTo(100, 0.01));
    // Punkt wewnątrz przeskalowanego przycisku, ale poza jego
    // nieprzeskalowanym rozmiarem 100x50.
    await tester.tapAt(const Offset(150, 75));
    await tester.pump();
    expect(taps, 1);

    await pumpScale(80);
    rect = tester.getRect(find.byKey(targetKey));
    expect(rect.width, closeTo(80, 0.01));
    expect(rect.height, closeTo(40, 0.01));

    await pumpScale(160);
    rect = tester.getRect(find.byKey(targetKey));
    expect(rect.width, closeTo(160, 0.01));
    expect(rect.height, closeTo(80, 0.01));

    await pumpScale(100);
    rect = tester.getRect(find.byKey(targetKey));
    expect(rect.width, closeTo(100, 0.01));
    expect(rect.height, closeTo(50, 0.01));
    expect(
      find.descendant(
        of: find.byType(UiScaleScope),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );

    // Tablet Auto: 800 dp najkrótszego boku daje ok. 133,3%, zarówno
    // w portrait, jak i landscape.
    await pumpScale(
      UiScale.autoPercent,
      physicalSize: const Size(1600, 2560),
      devicePixelRatio: 2,
    );
    rect = tester.getRect(find.byKey(targetKey));
    expect(rect.width, closeTo(133.33, 0.01));
    expect(rect.height, closeTo(66.67, 0.01));

    await pumpScale(
      UiScale.autoPercent,
      physicalSize: const Size(2560, 1600),
      devicePixelRatio: 2,
    );
    rect = tester.getRect(find.byKey(targetKey));
    expect(rect.width, closeTo(133.33, 0.01));
    expect(rect.height, closeTo(66.67, 0.01));
    expect(tester.takeException(), isNull);
  });

  test('notification routing sends demo to plain and real to foreground', () {
    expect(
      WorkoutNotificationRouting.initial(isDemo: true),
      WorkoutNotificationRoute.plainNotification,
    );
    expect(
      WorkoutNotificationRouting.initial(isDemo: false),
      WorkoutNotificationRoute.foregroundService,
    );
    expect(
      WorkoutNotificationRouting.afterForegroundResult(
        isDemo: false,
        foregroundOk: true,
      ),
      WorkoutNotificationRoute.foregroundService,
    );
    expect(
      WorkoutNotificationRouting.afterForegroundResult(
        isDemo: false,
        foregroundOk: false,
      ),
      WorkoutNotificationRoute.plainNotification,
    );

    final gate = WorkoutNotificationGate();
    expect(gate.accept(_snapshot(elapsed: 60, isDemo: true)), isTrue);
    // Zmiana trybu w tym samym bucketcie czasu nie może zostać zgubiona.
    expect(gate.accept(_snapshot(elapsed: 61)), isTrue);
  });

  test('BLE duplicate packet subset check avoids merge work', () {
    const merged = TreadmillData(
      speedKmh: 8.5,
      totalDistanceM: 1234,
      heartRate: 141,
      hardwarePaused: false,
    );
    expect(
      const TreadmillData(speedKmh: 8.5, heartRate: 141).isSubsetOf(merged),
      isTrue,
    );
    expect(const TreadmillData(speedKmh: 8.6).isSubsetOf(merged), isFalse);
    expect(
      const TreadmillData(hardwarePaused: true).isSubsetOf(merged),
      isFalse,
    );
  });

  test('notification gate throttles to 5 second buckets', () {
    final gate = WorkoutNotificationGate();
    expect(gate.accept(_snapshot(elapsed: 60)), isTrue);
    expect(gate.accept(_snapshot(elapsed: 61)), isFalse);
    expect(gate.accept(_snapshot(elapsed: 64)), isFalse);
    expect(gate.accept(_snapshot(elapsed: 65)), isTrue);
    expect(
      gate.accept(
        _snapshot(elapsed: 66, flags: WorkoutNotificationFlags.paused),
      ),
      isTrue,
    );
    expect(
      gate.accept(
        _snapshot(elapsed: 67, flags: WorkoutNotificationFlags.paused),
        force: true,
      ),
      isTrue,
    );
  });

  test(
    'notification queue coalesces force publishes without cancelling start',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      final published = <int>[];
      var stops = 0;
      final queue = WorkoutNotificationQueue((snapshot) async {
        published.add(snapshot.elapsedSec);
        if (published.length == 1) {
          started.complete();
          await release.future;
        }
        return true;
      }, () async => stops++);

      queue.publish(_snapshot(elapsed: 0), force: true);
      await started.future;
      queue.publish(_snapshot(elapsed: 1), force: true);
      queue.publish(_snapshot(elapsed: 2), force: true);
      queue.publish(_snapshot(elapsed: 3), force: true);
      release.complete();
      await queue.idle;

      expect(published, [0, 3]);
      expect(stops, 0);
    },
  );

  test('notification queue orders stop before a later publish', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    final events = <String>[];
    final queue = WorkoutNotificationQueue((snapshot) async {
      events.add('publish${snapshot.elapsedSec}');
      if (snapshot.elapsedSec == 0) {
        started.complete();
        await release.future;
      }
      return true;
    }, () async => events.add('stop'));

    queue.publish(_snapshot(elapsed: 0), force: true);
    await started.future;
    final stopped = queue.stop();
    queue.publish(_snapshot(elapsed: 5), force: true);
    release.complete();
    await stopped;
    await queue.idle;

    expect(events, ['publish0', 'stop', 'publish5']);
  });

  test(
    'notification queue retries same bucket after publish failure',
    () async {
      var attempts = 0;
      final queue = WorkoutNotificationQueue(
        (_) async => ++attempts > 1,
        () async {},
      );

      queue.publish(_snapshot(elapsed: 60));
      await queue.idle;
      queue.publish(_snapshot(elapsed: 61));
      await queue.idle;

      expect(attempts, 2);
    },
  );

  test('notification text and buttons expose metrics and safe actions', () {
    final running = _snapshot();
    expect(running.text, contains('01:01'));
    expect(running.text, contains('1.23 km'));
    expect(running.text, contains('8.5 km/h'));
    expect(running.text, contains('141 bpm'));
    expect(running.buttons.map((b) => b.id), ['toggle', 'open']);
    expect(running.buttons.first.text, 'Pauza');

    final paused = _snapshot(flags: WorkoutNotificationFlags.paused);
    expect(paused.buttons.first.text, 'Wznów');

    final safety = _snapshot(
      flags:
          WorkoutNotificationFlags.paused | WorkoutNotificationFlags.safetyStop,
    );
    expect(safety.text, contains('Klucz bezpieczeństwa'));
    expect(safety.buttons.map((b) => b.id), ['open']);
  });

  testWidgets('workout slides up, minimizes down and mini bar slides in', (
    tester,
  ) async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    await h.devices.connectDemo();

    await tester.pumpWidget(h.app(const MaterialApp(home: RootNav())));
    await tester.pump();
    final started = startWorkout(tester.element(find.byType(HomeScreen)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byType(WorkoutScreen, skipOffstage: false), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));

    var slide = tester.widget<SlideTransition>(
      find
          .ancestor(
            of: find.byType(WorkoutScreen),
            matching: find.byType(SlideTransition),
          )
          .first,
    );
    expect(slide.position.value.dy, greaterThan(0));
    expect(slide.position.value.dy, lessThan(1));

    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Minimalizuj trening'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(WorkoutScreen), findsOneWidget);
    slide = tester.widget<SlideTransition>(
      find
          .ancestor(
            of: find.byType(WorkoutScreen),
            matching: find.byType(SlideTransition),
          )
          .first,
    );
    expect(slide.position.value.dy, greaterThan(0));

    await tester.pumpAndSettle();
    await started;
    expect(find.byType(WorkoutScreen), findsNothing);
    expect(find.byType(WorkoutMiniBar), findsOneWidget);
    expect(find.byTooltip('Pauza'), findsOneWidget);
    expect(h.workout.active, isTrue);

    h.workout.finish();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('tablet Auto and manual 200% scale whole app without overflow', (
    tester,
  ) async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    tester.view.physicalSize = const Size(1600, 2560);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(h.app(const StrideFreeApp()));
    await tester.pump();
    var mq = MediaQuery.of(tester.element(find.byType(RootNav)));
    expect(mq.size.width, closeTo(600, 1));
    expect(mq.devicePixelRatio, closeTo(2.667, 0.01));
    expect(tester.takeException(), isNull);

    h.settings.setUiScalePercent(200);
    await tester.pump();
    mq = MediaQuery.of(tester.element(find.byType(RootNav)));
    expect(mq.size, const Size(400, 640));
    expect(mq.devicePixelRatio, 4);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Profil'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.text('Skala interfejsu / DPI'), findsOneWidget);
    expect(find.text('200%'), findsWidgets);
    final settingsScrollable = find
        .descendant(
          of: find.byType(SettingsScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.drag(settingsScrollable, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('phone manual 200% renders app in portrait and landscape', (
    tester,
  ) async {
    final h = _Harness();
    await h.init(values: const {'lang': 'pl', 'uiScalePct': 200});
    addTearDown(h.dispose);
    tester.view.physicalSize = const Size(824, 1830);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(h.app(const StrideFreeApp()));
    await tester.pump();
    expect(MediaQuery.of(tester.element(find.byType(RootNav))).size.width, 206);
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(1830, 824);
    await tester.pump();
    expect(
      MediaQuery.of(tester.element(find.byType(RootNav))).size.height,
      206,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
