// Ekran skanowania Bluetooth (bieżnia lub czujnik tętna).
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../ble_trace.dart';
import '../devices.dart';
import '../fitshow.dart';
import '../l10n.dart';

enum ScanKind { treadmill, heartRate }

final List<Guid> _kTreadmillServices = [ftmsService, ...fitshowServices];
final List<Guid> _kWebServices = [ftmsService, ...fitshowServices, hrService];
final List<Guid> _kHeartRateServices = [hrService];
const List<Guid> _kNoServices = <Guid>[];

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
  final ValueNotifier<List<ScanResult>> _visibleResults =
      ValueNotifier<List<ScanResult>>(<ScanResult>[]);
  final ValueNotifier<bool> _scanning = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _showAll = ValueNotifier<bool>(false);
  final ValueNotifier<String?> _error = ValueNotifier<String?>(null);
  List<ScanResult> _rawResults = const <ScanResult>[];
  StreamSubscription? _sub, _scanSub;

  List<Guid> get services => widget.kind == ScanKind.treadmill
      ? _kTreadmillServices
      : _kHeartRateServices;

  void _refreshResults(List<ScanResult> source) {
    _rawResults = source;
    for (final result in source) {
      final adv = result.advertisementData;
      BleTrace.event(
        'BLE',
        'scan_result',
        detail:
            'kind=${widget.kind} device=${result.device.remoteId.str} '
            'platformName=${result.device.platformName} advName=${adv.advName} '
            'rssi=${result.rssi} connectable=${adv.connectable} '
            'services=${adv.serviceUuids.map((g) => g.str).join(',')} '
            'manufacturerData=${adv.manufacturerData.entries.map((e) => '${e.key}:${BleTrace.compactHex(e.value)}').join(',')} '
            'serviceData=${adv.serviceData.entries.map((e) => '${e.key.str}:${BleTrace.compactHex(e.value)}').join(',')} '
            'txPower=${adv.txPowerLevel}',
      );
    }
    final out = <ScanResult>[];
    final len = source.length;
    for (int i = 0; i < len; ++i) {
      final result = source[i];
      final named =
          result.device.platformName.isNotEmpty ||
          result.advertisementData.advName.isNotEmpty;
      if ((_showAll.value || matchLabel(result) != null || kIsWeb) &&
          (!_showAll.value || named)) {
        out.add(result);
      }
    }
    out.sort((a, b) => b.rssi.compareTo(a.rssi));
    _visibleResults.value = out;
  }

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
    var isFitShow = false;
    final fitShowLen = fitshowServices.length;
    for (int i = 0; i < fitShowLen; ++i) {
      if (uu.contains(fitshowServices[i])) {
        isFitShow = true;
        break;
      }
    }
    if (isFitShow || n.startsWith('FS-')) {
      return tx('Protokół FitShow', 'FitShow protocol');
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _sub = FlutterBluePlus.scanResults.listen(_refreshResults);
    _scanSub = FlutterBluePlus.isScanning.listen((value) {
      BleTrace.event(
        'BLE',
        'scan_state',
        detail: 'scanning=$value kind=${widget.kind}',
      );
      if (mounted) _scanning.value = value;
    });
    _start();
  }

  Future<void> _start() async {
    BleTrace.event(
      'BLE',
      'scan_start_requested',
      detail:
          'kind=${widget.kind} showAll=${_showAll.value} services=${services.map((g) => g.str).join(',')}',
    );
    _error.value = null;
    try {
      if (!await FlutterBluePlus.isSupported) {
        if (!mounted) return;
        _error.value = tx(
          'To urządzenie nie obsługuje Bluetooth LE.',
          'This device does not support Bluetooth LE.',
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
            .firstWhere((s) => s != BluetoothAdapterState.unknown)
            .timeout(
              const Duration(seconds: 3),
              onTimeout: () => BluetoothAdapterState.unknown,
            );
        if (!mounted) return;
        if (st != BluetoothAdapterState.on) {
          _error.value = tx(
            'Bluetooth jest wyłączony lub brak uprawnień. Włącz Bluetooth i przyznaj uprawnienie „Urządzenia w pobliżu”.',
            'Bluetooth is off or permission was denied. Please turn it on.',
          );
          return;
        }
      }
      BleTrace.event(
        'BLE',
        'scan_start_call',
        detail: 'timeoutSec=8 mode=balanced',
      );
      await FlutterBluePlus.startScan(
        withServices: _showAll.value ? _kNoServices : services,
        webOptionalServices: _kWebServices,
        androidScanMode: AndroidScanMode.balanced,
        timeout: const Duration(seconds: 8),
      );
    } catch (e, st) {
      BleTrace.event('BLE', 'scan_start_error', detail: 'error=$e stack=$st');
      if (!mounted) return;
      final msg = e.toString();
      _error.value = msg.contains('BLUETOOTH_SCAN')
          ? tx(
              'Brak uprawnienia Bluetooth. Wejdź w Ustawienia telefonu → Aplikacje → StrideFree → Uprawnienia i włącz „Urządzenia w pobliżu”.',
              'Bluetooth permission missing. Enable Nearby devices in App Settings.',
            )
          : tx(
              'Nie udało się rozpocząć skanowania: $e',
              'Could not start scan: $e',
            );
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scanSub?.cancel();
    BleTrace.event('BLE', 'scan_sheet_dispose', detail: 'kind=${widget.kind}');
    if (FlutterBluePlus.isScanningNow) {
      FlutterBluePlus.stopScan();
    }
    _visibleResults.dispose();
    _scanning.dispose();
    _showAll.dispose();
    _error.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final treadmill = widget.kind == ScanKind.treadmill;
    final title = treadmill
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
                treadmill
                    ? tx(
                        'Włącz bieżnię. Obsługiwane są bieżnie z modułami FTMS lub FitShow.',
                        'Turn on the treadmill. Treadmills with FTMS or FitShow modules are supported.',
                      )
                    : tx(
                        'Załóż pas tętna lub włącz udostępnianie tętna na opasce / zegarku.',
                        'Put on your chest strap or turn on heart-rate broadcast on your watch.',
                      ),
              ),
              trailing: ValueListenableBuilder<bool>(
                valueListenable: _scanning,
                builder: (context, scanning, _) => scanning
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
            ),
            ValueListenableBuilder<bool>(
              valueListenable: _showAll,
              builder: (context, showAll, _) => SwitchListTile(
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
                onChanged: (value) async {
                  _showAll.value = value;
                  _refreshResults(_rawResults);
                  if (FlutterBluePlus.isScanningNow) {
                    await FlutterBluePlus.stopScan();
                  }
                  _start();
                },
              ),
            ),
            ValueListenableBuilder<String?>(
              valueListenable: _error,
              builder: (context, error, _) => error == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(error, style: TextStyle(color: cs.error)),
                    ),
            ),
            Expanded(
              child: ValueListenableBuilder<List<ScanResult>>(
                valueListenable: _visibleResults,
                builder: (context, list, _) => list.isEmpty
                    ? ValueListenableBuilder<bool>(
                        valueListenable: _scanning,
                        builder: (context, scanning, _) => Center(
                          child: Text(
                            scanning
                                ? tx('Wyszukiwanie…', 'Searching…')
                                : tx(
                                    'Nie znaleziono urządzeń',
                                    'No devices found',
                                  ),
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                        ),
                      )
                    : CustomScrollView(
                        slivers: [
                          SliverList.builder(
                            itemCount: list.length,
                            addAutomaticKeepAlives: false,
                            addRepaintBoundaries: true,
                            itemBuilder: (context, i) {
                              final result = list[i];
                              final device = result.device;
                              final advertised =
                                  result.advertisementData.advName;
                              final name = device.platformName.isNotEmpty
                                  ? device.platformName
                                  : advertised.isNotEmpty
                                  ? advertised
                                  : device.remoteId.str;
                              final label = matchLabel(result);
                              final matched = label != null;
                              return ListTile(
                                leading: Icon(
                                  treadmill
                                      ? Icons.directions_run
                                      : Icons.favorite,
                                  color: matched
                                      ? cs.primary
                                      : cs.onSurfaceVariant,
                                ),
                                title: Text(name),
                                subtitle: Text(label ?? device.remoteId.str),
                                trailing: Text('${result.rssi} dBm'),
                                onTap: () async {
                                  BleTrace.event(
                                    'BLE',
                                    'scan_device_selected',
                                    detail:
                                        'kind=${widget.kind} device=${device.remoteId.str} name=$name rssi=${result.rssi}',
                                  );
                                  if (FlutterBluePlus.isScanningNow) {
                                    await FlutterBluePlus.stopScan();
                                  }
                                  if (context.mounted) {
                                    Navigator.pop(context, device);
                                  }
                                },
                              );
                            },
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
