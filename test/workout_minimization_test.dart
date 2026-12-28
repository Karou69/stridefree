import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stride_free/device_manager.dart';
import 'package:stride_free/main.dart';
import 'package:stride_free/models.dart';
import 'package:stride_free/screens/home.dart';
import 'package:stride_free/screens/settings.dart';
import 'package:stride_free/screens/workout.dart';
import 'package:stride_free/state.dart';

class _Harness {
  late final SettingsStore settings;
  late final HistoryStore history;
  late final ProgramStore programs;
  late final BleDeviceManager devices;
  late final WorkoutController workout;

  Future<void> init() async {
    SharedPreferences.setMockInitialValues({'lang': 'pl'});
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
    child: MaterialApp(home: home),
  );

  Future<void> dispose() async {
    workout.dispose();
    await devices.disconnect();
  }
}

void main() {
  testWidgets('minimizing keeps the workout alive and shows the mini bar', (
    tester,
  ) async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    await h.devices.connectDemo();

    await tester.pumpWidget(h.app(const RootNav()));
    await tester.pump();

    final context = tester.element(find.byType(HomeScreen));
    final started = startWorkout(context);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(WorkoutScreen), findsOneWidget);
    expect(h.workout.active, isTrue);

    await tester.tap(find.byTooltip('Minimalizuj trening'));
    await tester.pumpAndSettle();
    await started;

    expect(find.byType(WorkoutScreen), findsNothing);
    expect(find.byType(WorkoutMiniBar), findsOneWidget);
    expect(h.workout.active, isTrue);
    expect(h.workout.workoutMinimized, isTrue);
    await tester.scrollUntilVisible(
      find.text('Wróć do treningu'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(HomeScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Wróć do treningu'), findsOneWidget);

    // Starting again from Home returns to the same session instead of
    // creating a parallel workout.
    final elapsedBefore = h.workout.elapsed;
    await tester.tap(find.text('Wróć do treningu'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(WorkoutScreen), findsOneWidget);
    expect(h.workout.elapsed, greaterThanOrEqualTo(elapsedBefore));

    h.workout.finish();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('summary remains available after finishing while minimized', (
    tester,
  ) async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    await h.devices.connectDemo();

    await tester.pumpWidget(h.app(const RootNav()));
    await tester.pump();
    final context = tester.element(find.byType(HomeScreen));
    final started = startWorkout(context);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('Minimalizuj trening'));
    await tester.pumpAndSettle();
    await started;

    // Simulate a goal/program ending the session while it is minimized.
    h.workout.elapsed = 60;
    h.workout.finish();
    await tester.pumpAndSettle();

    expect(h.workout.active, isFalse);
    expect(h.workout.workoutSummaryPending, isTrue);
    await tester.scrollUntilVisible(
      find.text('Zobacz podsumowanie treningu'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(HomeScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Zobacz podsumowanie treningu'), findsOneWidget);

    await tester.tap(find.text('Zobacz podsumowanie treningu'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 400));
    expect(h.workout.workoutSummaryPending, isFalse);
    expect(find.text('Zobacz podsumowanie treningu'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('dangerous actions are disabled during a workout', (
    tester,
  ) async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    await h.devices.connectDemo();
    await h.workout.begin();
    h.workout.setWorkoutScreenVisible(false);

    await tester.pumpWidget(h.app(const SettingsScreen()));
    await tester.pump();

    final language = tester.widget<SegmentedButton<String>>(
      find.byType(SegmentedButton<String>),
    );
    expect(language.onSelectionChanged, isNull);
    expect(
      find.text('Język można zmienić po zakończeniu treningu.'),
      findsOneWidget,
    );

    await tester.scrollUntilVisible(
      find.text('Niedostępne podczas treningu'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Niedostępne podczas treningu'), findsOneWidget);

    h.workout.finish();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  test('a second workout cannot begin while one is active', () async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    await h.devices.connectDemo();

    expect(await h.workout.begin(), isTrue);
    expect(await h.workout.begin(goal: const Goal(GoalType.time, 30)), isFalse);
    h.workout.finish();
  });
}
