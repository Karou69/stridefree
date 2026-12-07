import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stride_free/device_manager.dart';
import 'package:stride_free/screens/workout.dart';
import 'package:stride_free/state.dart';

void main() {
  testWidgets('WorkoutScreen renders without throwing with SimulatedTreadmill', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();

    final settings = SettingsStore()..applyLanguage();
    final history = HistoryStore();
    final programs = ProgramStore();
    final devices = BleDeviceManager();
    await devices.connectDemo();
    final workout = WorkoutController(
      devices,
      settings,
      history,
      programs: programs,
    );

    final started = await workout.begin();
    expect(started, isTrue);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: history),
          ChangeNotifierProvider.value(value: programs),
          ChangeNotifierProvider.value(value: devices),
          ChangeNotifierProvider.value(value: workout),
        ],
        child: const MaterialApp(home: WorkoutScreen()),
      ),
    );

    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);

    await workout.finish();
    await tester.pump(const Duration(seconds: 1));
    await devices.disconnect();
  });
}
