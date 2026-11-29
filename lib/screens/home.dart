// Ekran główny: połączenie z urządzeniami, cel tygodniowy, szybki start.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n.dart';
import '../models.dart';
import '../state.dart';
import 'scan.dart';
import 'workout.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  GoalType goalType = GoalType.none;
  final Map<GoalType, double> goalValues = {
    GoalType.time: 30,
    GoalType.distance: 5,
    GoalType.calories: 300,
  };

  @override
  Widget build(BuildContext context) {
    final connected = context.select<DeviceManager, bool>((d) => d.connected);
    final error = context.select<DeviceManager, String?>((d) => d.error);
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            Row(
              children: [
                Text(
                  'Stride',
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    tx('WSZYSTKIE FUNKCJE DARMOWE', 'ALL FEATURES FREE'),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: cs.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const _WeeklyGoalCard(),
            const SizedBox(height: 12),
            const _DeviceCard(),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(error, style: TextStyle(color: cs.error)),
              ),
            const SizedBox(height: 20),
            Text(
              tx('Szybki start', 'Quick start'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            SegmentedButton<GoalType>(
              segments: [
                ButtonSegment(
                  value: GoalType.none,
                  label: Text(tx('Swobodny', 'Free')),
                ),
                ButtonSegment(
                  value: GoalType.time,
                  label: Text(tx('Czas', 'Time')),
                ),
                ButtonSegment(
                  value: GoalType.distance,
                  label: Text(tx('Dystans', 'Distance')),
                ),
                ButtonSegment(
                  value: GoalType.calories,
                  label: Text(tx('Kalorie', 'Calories')),
                ),
              ],
              showSelectedIcon: false,
              selected: {goalType},
              onSelectionChanged: (s) => setState(() => goalType = s.first),
            ),
            if (goalType != GoalType.none) ...[
              const SizedBox(height: 12),
              _GoalSlider(
                type: goalType,
                value: goalValues[goalType]!,
                onChanged: (v) => setState(() => goalValues[goalType] = v),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              height: 64,
              child: FilledButton.icon(
                icon: const Icon(Icons.play_arrow_rounded, size: 32),
                label: Text(
                  connected
                      ? tx('Start', 'Start')
                      : tx(
                          'Najpierw połącz bieżnię',
                          'Connect a treadmill first',
                        ),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: connected
                    ? () => startWorkout(
                        context,
                        goal: goalType == GoalType.none
                            ? Goal.none
                            : Goal(goalType, goalValues[goalType]!),
                      )
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WeeklyGoalCard extends StatelessWidget {
  const _WeeklyGoalCard();

  @override
  Widget build(BuildContext context) {
    final hist = context.watch<HistoryStore>();
    final weeklyGoalKm = context.select<SettingsStore, double>(
      (s) => s.weeklyGoalKm,
    );
    final cs = Theme.of(context).colorScheme;
    final weekKm = hist.thisWeekKm().fold(0.0, (a, b) => a + b);
    final pct = (weekKm / weeklyGoalKm * 100).clamp(0, 999).round();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            SizedBox(
              width: 72,
              height: 72,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CircularProgressIndicator(
                    value: (weekKm / weeklyGoalKm).clamp(0, 1),
                    strokeWidth: 8,
                    backgroundColor: cs.surfaceContainerHighest,
                    strokeCap: StrokeCap.round,
                  ),
                  Center(
                    child: Text(
                      '$pct%',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tx('Ten tydzień', 'This week'),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  Text(
                    '${weekKm.toStringAsFixed(1)} / ${weeklyGoalKm.toStringAsFixed(0)} km',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        Icons.local_fire_department,
                        size: 16,
                        color: hist.streakDays > 0
                            ? Colors.orangeAccent
                            : cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        isEn
                            ? '${hist.streakDays}-day streak'
                            : '${hist.streakDays} ${hist.streakDays == 1 ? 'dzień' : 'dni'} serii',
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GoalSlider extends StatelessWidget {
  final GoalType type;
  final double value;
  final ValueChanged<double> onChanged;
  const _GoalSlider({
    required this.type,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final (min, max, div, unit) = switch (type) {
      GoalType.time => (5.0, 120.0, 23, 'min'),
      GoalType.distance => (0.5, 42.0, 83, 'km'),
      GoalType.calories => (50.0, 1500.0, 29, 'kcal'),
      GoalType.none => (0.0, 1.0, 1, ''),
    };
    return Row(
      children: [
        Expanded(
          child: Slider(
            min: min,
            max: max,
            divisions: div,
            value: value.clamp(min, max),
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 84,
          child: Text(
            '${type == GoalType.distance ? value.toStringAsFixed(1) : value.toStringAsFixed(0)} $unit',
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

class _DeviceCard extends StatelessWidget {
  const _DeviceCard();

  @override
  Widget build(BuildContext context) {
    final dev = context.watch<DeviceManager>();
    final showHr = context.select<SettingsStore, bool>((s) => s.showHeartRate);
    final cs = Theme.of(context).colorScheme;
    final t = dev.treadmill;
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: CircleAvatar(
              backgroundColor: t != null
                  ? cs.primary
                  : cs.surfaceContainerHighest,
              child: Icon(
                Icons.directions_run,
                color: t != null ? cs.onPrimary : cs.onSurfaceVariant,
              ),
            ),
            title: Text(
              t?.name ?? tx('Nie połączono z bieżnią', 'No treadmill connected'),
            ),
            subtitle: Text(
              t == null
                  ? tx(
                      'Obsługiwane są bieżnie z modułami FTMS lub FitShow',
                      'Treadmills with FTMS or FitShow modules are supported',
                    )
                  : tx(
                      '${(dev.last.speedKmh ?? 0).toStringAsFixed(1)} km/h · '
                          'maks. ${t.maxSpeed.toStringAsFixed(0)} km/h'
                          '${t.supportsIncline ? ' · nachylenie ${t.maxIncline.toStringAsFixed(0)}%' : ''}',
                      '${(dev.last.speedKmh ?? 0).toStringAsFixed(1)} km/h · '
                          'max ${t.maxSpeed.toStringAsFixed(0)} km/h'
                          '${t.supportsIncline ? ' · incline ${t.maxIncline.toStringAsFixed(0)}%' : ''}',
                    ),
            ),
            trailing: dev.busy
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : t != null
                ? TextButton(
                    onPressed: dev.disconnectTreadmill,
                    child: Text(tx('Rozłącz', 'Disconnect')),
                  )
                : null,
          ),
          if (t == null && !dev.busy)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      icon: const Icon(Icons.bluetooth_searching),
                      label: Text(tx('Połącz', 'Connect')),
                      onPressed: () async {
                        final d = await showScanSheet(
                          context,
                          ScanKind.treadmill,
                        );
                        if (d != null && context.mounted) {
                          await dev.connectTreadmill(
                            d,
                            context.read<SettingsStore>(),
                          );
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.science_outlined),
                    label: const Text('Demo'),
                    onPressed: dev.connectDemo,
                  ),
                ],
              ),
            ),
          if (showHr) ...[
            const Divider(height: 1),
            ListTile(
              dense: true,
              leading: Icon(
                Icons.favorite,
                color: dev.hrm != null ? Colors.redAccent : cs.onSurfaceVariant,
              ),
              title: Text(
                dev.hrm?.name ??
                    tx(
                      'Czujnik tętna (opcjonalnie)',
                      'Heart-rate strap (optional)',
                    ),
              ),
              subtitle: dev.hrm != null
                  ? Text('${dev.strapHr ?? '--'} bpm')
                  : null,
              trailing: dev.hrm != null
                  ? TextButton(
                      onPressed: dev.disconnectHrm,
                      child: Text(tx('Rozłącz', 'Disconnect')),
                    )
                  : TextButton(
                      onPressed: () async {
                        final d = await showScanSheet(
                          context,
                          ScanKind.heartRate,
                        );
                        if (d != null) await dev.connectHrm(d);
                      },
                      child: Text(tx('Połącz', 'Connect')),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}
```

---

#### 13. `lib/screens/scan.dart`

```dart
// Ekran skanowania Bluetooth (bieżnia lub czujnik tętna).
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../devices.dart';
import '../fitshow.dart';
import '../l10n.dart';

enum ScanKind { treadmill, heartRate }

Future<BluetoothDevice?> showScanSheet(BuildContext context, ScanKind kind) {
  return showModalBottomSheet<BluetoothDevice>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ScanSheet(kind: kind),
  );
}

class _ScanSheet extends StatefulWidget {
  final ScanKind kind;
  const _ScanSheet({required this.kind});

  @override
  State<_ScanSheet> createState() => _ScanSheetState();
}

class _ScanSheetState extends State<_ScanSheet> {
  List<ScanResult> results = [];
  bool scanning = false;
  bool showAll = false;
  String? error;
  StreamSubscription? _sub, _scanSub;

  List<Guid> get services => widget.kind == ScanKind.treadmill
      ? [ftmsService, ...fitshowServices]
      : [hrService];

  String? matchLabel(ScanResult r) {
    final uu = r.advertisementData.serviceUuids;
    if (widget.kind == ScanKind.heartRate) {
      return uu.contains(hrService)
          ? tx('Czujnik tętna', 'Heart-rate sensor')
          : null;
    }
    if (uu.contains(ftmsService)) {
      return tx('Zgodny z FTMS', 'FTMS compatible');
    }
    final n =
        (r.device.platformName.isNotEmpty
                ? r.device.platformName
                : r.advertisementData.advName)
            .toUpperCase();
    if (fitshowServices.any(uu.contains) || n.startsWith('FS-')) {
      return tx('Protokół FitShow', 'FitShow protocol');
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _sub = FlutterBluePlus.scanResults.listen((r) {
      if (mounted) setState(() => results = r);
    });
    _scanSub = FlutterBluePlus.isScanning.listen((s) {
      if (mounted) setState(() => scanning = s);
    });
    _start();
  }

  Future<void> _start() async {
    setState(() => error = null);
    try {
      if (!await FlutterBluePlus.isSupported) {
        setState(
          () => error = tx(
            'To urządzenie nie obsługuje Bluetooth LE.',
            'This device does not support Bluetooth LE.',
          ),
        );
        return;
      }
      if (!kIsWeb && Platform.isAndroid) {
        try {
          await FlutterBluePlus.turnOn();
        } catch (_) {}
      }
      if (!kIsWeb) {
        final st = await FlutterBluePlus.adapterState
            .where((s) => s != BluetoothAdapterState.unknown)
            .first
            .timeout(
              const Duration(seconds: 3),
              onTimeout: () => BluetoothAdapterState.unknown,
            );
        if (st != BluetoothAdapterState.on) {
          setState(
            () => error = tx(
              'Bluetooth jest wyłączony lub brak uprawnień. Włącz Bluetooth i przyznaj uprawnienie „Urządzenia w pobliżu”.',
              'Bluetooth is off or permission was denied. Please turn it on.',
            ),
          );
          return;
        }
      }
      await FlutterBluePlus.startScan(
        withServices: showAll ? [] : services,
        webOptionalServices: [ftmsService, ...fitshowServices, hrService],
        androidScanMode: AndroidScanMode.balanced,
        timeout: const Duration(seconds: 8),
      );
    } catch (e) {
      final msg = e.toString();
      setState(
        () => error = msg.contains('BLUETOOTH_SCAN')
            ? tx(
                'Brak uprawnienia Bluetooth. Wejdź w Ustawienia telefonu → Aplikacje → StrideFree → Uprawnienia i włącz „Urządzenia w pobliżu”.',
                'Bluetooth permission missing. Enable Nearby devices in App Settings.',
              )
            : tx(
                'Nie udało się rozpocząć skanowania: $e',
                'Could not start scan: $e',
              ),
      );
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scanSub?.cancel();
    if (FlutterBluePlus.isScanningNow) {
      FlutterBluePlus.stopScan();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final list =
        results
            .where((r) => showAll || matchLabel(r) != null || kIsWeb)
            .where(
              (r) =>
                  !showAll ||
                  r.device.platformName.isNotEmpty ||
                  r.advertisementData.advName.isNotEmpty,
            )
            .toList()
          ..sort((a, b) => b.rssi.compareTo(a.rssi));
    final title = widget.kind == ScanKind.treadmill
        ? tx('Znajdź bieżnię', 'Find treadmill')
        : tx('Znajdź czujnik tętna', 'Find heart-rate strap');

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(
          children: [
            ListTile(
              title: Text(title, style: Theme.of(context).textTheme.titleLarge),
              subtitle: Text(
                widget.kind == ScanKind.treadmill
                    ? tx(
                        'Włącz bieżnię. Obsługiwane są bieżnie z modułami FTMS lub FitShow.',
                        'Turn on the treadmill. Treadmills with FTMS or FitShow modules are supported.',
                      )
                    : tx(
                        'Załóż pas tętna lub włącz udostępnianie tętna na opasce / zegarku.',
                        'Put on your chest strap or turn on heart-rate broadcast on your watch.',
                      ),
              ),
              trailing: scanning
                  ? const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : IconButton(
                      icon: const Icon(Icons.refresh),
                      onPressed: _start,
                    ),
            ),
            SwitchListTile(
              dense: true,
              title: Text(
                tx(
                  'Pokaż wszystkie urządzenia Bluetooth',
                  'Show all Bluetooth devices',
                ),
              ),
              subtitle: Text(
                tx(
                  'Włącz, jeśli Twojej bieżni nie ma na liście',
                  'Turn on if your treadmill is not listed',
                ),
              ),
              value: showAll,
              onChanged: (v) async {
                setState(() => showAll = v);
                if (FlutterBluePlus.isScanningNow) {
                  await FlutterBluePlus.stopScan();
                }
                _start();
              },
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(error!, style: TextStyle(color: cs.error)),
              ),
            Expanded(
              child: list.isEmpty
                  ? Center(
                      child: Text(
                        scanning
                            ? tx('Wyszukiwanie…', 'Searching…')
                            : tx('Nie znaleziono urządzeń', 'No devices found'),
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    )
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (_, i) {
                        final r = list[i];
                        final name = r.device.platformName.isNotEmpty
                            ? r.device.platformName
                            : (r.advertisementData.advName.isNotEmpty
                                  ? r.advertisementData.advName
                                  : r.device.remoteId.str);
                        final label = matchLabel(r);
                        final isMatch = label != null;
                        return ListTile(
                          leading: Icon(
                            widget.kind == ScanKind.treadmill
                                ? Icons.directions_run
                                : Icons.favorite,
                            color: isMatch ? cs.primary : cs.onSurfaceVariant,
                          ),
                          title: Text(name),
                          subtitle: Text(label ?? r.device.remoteId.str),
                          trailing: Text('${r.rssi} dBm'),
                          onTap: () {
                            if (FlutterBluePlus.isScanningNow) {
                              FlutterBluePlus.stopScan();
                            }
                            Navigator.pop(context, r.device);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
