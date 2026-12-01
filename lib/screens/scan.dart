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
        if (!mounted) return;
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
        if (!mounted) return;
      }
      if (!kIsWeb) {
        final st = await FlutterBluePlus.adapterState
            .where((s) => s != BluetoothAdapterState.unknown)
            .first
            .timeout(
              const Duration(seconds: 3),
              onTimeout: () => BluetoothAdapterState.unknown,
            );
        if (!mounted) return;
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
      if (!mounted) return;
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
                          onTap: () async {
                            if (FlutterBluePlus.isScanningNow) {
                              await FlutterBluePlus.stopScan();
                            }
                            if (context.mounted) Navigator.pop(context, r.device);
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