import 'dart:async';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_logger.dart';
import 'ble_trace.dart';
import 'background.dart';
import 'l10n.dart';
import 'models.dart';
import 'screens/history.dart';
import 'screens/home.dart';
import 'screens/programs.dart';
import 'screens/settings.dart';
import 'screens/workout.dart';
import 'device_manager.dart';
import 'state.dart';
import 'ui_scale.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await BleTrace.instance.startSession(reason: 'app_start_diagnostic_build');
  BleTrace.marker('app_start');
  AppLogger.log('APP', 'Starting StrideFree');
  FlutterError.onError = (details) {
    BleTrace.event(
      'APP',
      'flutter_error',
      detail: '${details.exceptionAsString()}\n${details.stack ?? ''}',
    );
    AppLogger.log(
      'FLUTTER_ERROR',
      '${details.exceptionAsString()}\n${details.stack ?? ''}',
    );
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    BleTrace.event('APP', 'platform_error', detail: '$error\n$stack');
    AppLogger.log('PLATFORM_ERROR', '$error\n$stack');
    return false;
  };
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Color(0xFF000000),
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  prefs = await SharedPreferences.getInstance();

  final settings = SettingsStore()..applyLanguage();
  final history = HistoryStore();
  final programs = ProgramStore();
  final devices = BleDeviceManager()
    ..configure(
      age: settings.age,
      weightKg: settings.weightKg,
      fitshowMiles: settings.fitshowMiles,
      preferFitShow: settings.preferFitShow,
    );
  final workout = WorkoutController(
    devices,
    settings,
    history,
    programs: programs,
  );
  WorkoutBackground.bindActions((action) {
    if (action == WorkoutNotificationAction.togglePause) {
      unawaited(workout.togglePause());
    } else if (action == WorkoutNotificationAction.open) {
      final context = strideFreeNavigatorKey.currentContext;
      if (context != null) unawaited(openWorkoutScreen(context));
    }
  });

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: history),
        ChangeNotifierProvider.value(value: programs),
        ChangeNotifierProvider.value(value: devices),
        ChangeNotifierProvider.value(value: workout),
      ],
      child: const StrideFreeApp(),
    ),
  );
}

final GlobalKey<NavigatorState> strideFreeNavigatorKey =
    GlobalKey<NavigatorState>();

class StrideFreeApp extends StatelessWidget {
  const StrideFreeApp({super.key});

  static final ThemeData _amoledTheme = _buildAmoledTheme();

  static ThemeData _buildAmoledTheme() {
    final baseScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFFB6F35C),
      brightness: Brightness.dark,
    );
    final scheme = baseScheme.copyWith(
      surface: const Color(0xFF000000),
      surfaceContainerLowest: const Color(0xFF000000),
      surfaceContainerLow: const Color(0xFF090909),
      surfaceContainer: const Color(0xFF0E0E0E),
      surfaceContainerHigh: const Color(0xFF151515),
      surfaceContainerHighest: const Color(0xFF1D1D1D),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: const Color(0xFF000000),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF000000),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: Color(0xFF000000),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xFF0E0E0E),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Color(0xFF1F1F1F), width: 1),
        ),
      ),
      cardTheme: CardThemeData(
        margin: const EdgeInsets.symmetric(vertical: 4),
        color: const Color(0xFF0B0B0B),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF1C1C1C), width: 1),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final (lang, uiScalePercent) = context.select<SettingsStore, (String, int)>(
      (s) => (s.language, s.uiScalePercent),
    );
    return MaterialApp(
      key: ValueKey(lang),
      navigatorKey: strideFreeNavigatorKey,
      builder: (context, child) => UiScaleScope(
        percent: uiScalePercent,
        child: child ?? const SizedBox.shrink(),
      ),
      title: 'StrideFree',
      locale: Locale(appLang.name),
      debugShowCheckedModeBanner: false,
      theme: _amoledTheme,
      darkTheme: _amoledTheme,
      themeMode: ThemeMode.dark,
      home: const RootNav(),
    );
  }
}

class RootNav extends StatefulWidget {
  const RootNav({super.key});
  @override
  State<RootNav> createState() => _RootNavState();
}

class _RootNavState extends State<RootNav> {
  static final ValueNotifier<int> index = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkRecovery());
  }

  Future<void> _checkRecovery() async {
    final wc = context.read<WorkoutController>();
    final s = wc.recoverable;
    if (s == null || !mounted) return;
    final save = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.restore),
        title: Text(tx('Niedokończony trening', 'Unfinished workout')),
        content: Text(
          '${tx('Aplikacja została zamknięta podczas treningu. Ostatni zapisany stan:', 'The app closed during a workout. Last saved state:')}\n\n'
          '${s.title}\n${fmtDuration(s.durationSec)} · '
          '${s.distanceKm.toStringAsFixed(2)} km · ${s.kcal.round()} kcal',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tx('Usuń', 'Delete')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tx('Zapisz w historii', 'Save to history')),
          ),
        ],
      ),
    );
    wc.resolveRecovery(save: save ?? false);
  }

  static const pages = [
    HomeScreen(),
    ProgramsScreen(),
    HistoryScreen(),
    SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: index,
    builder: (context, selected, _) {
      final (workoutMinimized, workoutScreenVisible) = context
          .select<WorkoutController, (bool, bool)>(
            (w) => (w.workoutMinimized, w.workoutScreenVisible),
          );
      return Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: IndexedStack(
              index: selected,
              children: [
                for (var i = 0; i < pages.length; i++)
                  TickerMode(
                    enabled: selected == i && !workoutScreenVisible,
                    child: RepaintBoundary(child: pages[i]),
                  ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (workoutMinimized) const WorkoutMiniBar(),
            NavigationBar(
              selectedIndex: selected,
              onDestinationSelected: (value) {
                if (value != index.value) {
                  BleTrace.marker(
                    'tab_changed',
                    detail:
                        'from=${index.value} to=$value workoutMinimized=$workoutMinimized',
                  );
                  index.value = value;
                }
              },
              destinations: [
                NavigationDestination(
                  icon: const Icon(Icons.directions_run),
                  label: tx('Bieg', 'Run'),
                ),
                NavigationDestination(
                  icon: const Icon(Icons.view_timeline),
                  label: tx('Programy', 'Programs'),
                ),
                NavigationDestination(
                  icon: const Icon(Icons.insights),
                  label: tx('Historia', 'History'),
                ),
                NavigationDestination(
                  icon: const Icon(Icons.person),
                  label: tx('Profil', 'Profile'),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
