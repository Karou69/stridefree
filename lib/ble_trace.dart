import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Diagnostyczny rejestrator komunikacji BLE.
///
/// Wersja do zebrania protokołu bieżni: domyślnie włączona, zapisuje surowe
/// pakiety i znaczniki intencji do osobnego pliku sesji. Gorąca ścieżka BLE
/// tylko formatuje linię i wrzuca ją do kolejki; zapis do pliku idzie
/// asynchronicznie partiami, żeby nie blokować komend protokołu.
class BleTrace {
  BleTrace._();

  static final BleTrace instance = BleTrace._();

  static final Stopwatch _clock = Stopwatch()..start();

  final ValueNotifier<int> revision = ValueNotifier<int>(0);
  final ListQueue<String> _queue = ListQueue<String>();

  bool _enabled = true;
  bool _sessionActive = false;
  bool _starting = false;
  int _seq = 0;
  int _queuedBytes = 0;
  int _writtenBytes = 0;
  File? _file;
  IOSink? _sink;
  Timer? _flushTimer;
  Future<void> _ioChain = Future<void>.value();
  String? _lastError;

  bool get enabled => _enabled;
  bool get sessionActive => _sessionActive;
  String? get currentPath => _file?.path;
  String? get lastError => _lastError;
  int get queuedLines => _queue.length;
  int get approximateBytes => _writtenBytes + _queuedBytes;

  static String hexBytes(List<int> bytes) {
    if (bytes.isEmpty) return '';
    final out = StringBuffer();
    for (var i = 0; i < bytes.length; i++) {
      if (i > 0) out.write(' ');
      out.write((bytes[i] & 0xFF).toRadixString(16).padLeft(2, '0'));
    }
    return out.toString().toUpperCase();
  }

  static String compactHex(List<int> bytes) {
    final out = StringBuffer();
    for (final b in bytes) {
      out.write((b & 0xFF).toRadixString(16).padLeft(2, '0'));
    }
    return out.toString().toUpperCase();
  }

  static String asciiBytes(List<int> bytes) {
    final out = StringBuffer();
    for (final raw in bytes) {
      final b = raw & 0xFF;
      out.write(b >= 0x20 && b <= 0x7E ? String.fromCharCode(b) : '.');
    }
    return out.toString();
  }

  static String _clean(String? value) {
    if (value == null || value.isEmpty) return '-';
    return value
        .replaceAll('\n', '\\n')
        .replaceAll('\r', '\\r')
        .replaceAll('\t', ' ');
  }

  @visibleForTesting
  static String formatLine({
    required int seq,
    required int monoUs,
    required DateTime wall,
    required String direction,
    required String protocol,
    required String event,
    String? serviceUuid,
    String? characteristicUuid,
    List<int>? bytes,
    String? detail,
  }) {
    final payload = bytes ?? const <int>[];
    final monoMs = (monoUs / 1000).toStringAsFixed(3);
    return 'seq=$seq mono_ms=$monoMs mono_us=$monoUs '
        'wall=${wall.toIso8601String()} dir=${_clean(direction)} '
        'proto=${_clean(protocol)} event=${_clean(event)} '
        'svc=${_clean(serviceUuid)} char=${_clean(characteristicUuid)} '
        'len=${payload.length} hex=${compactHex(payload)} '
        'bytes="${hexBytes(payload)}" ascii="${asciiBytes(payload)}" '
        'detail="${_clean(detail)}"';
  }

  static String sessionFileName(DateTime now) {
    String two(int v) => v.toString().padLeft(2, '0');
    return 'ble-trace-${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}.log';
  }

  Directory get _directory => Directory(
    '${Directory.systemTemp.path}${Platform.pathSeparator}stridefree-ble-traces',
  );

  Future<void> ensureStarted({String reason = 'auto'}) async {
    if (!_enabled || _sessionActive || _starting) return;
    _starting = true;
    try {
      await startSession(reason: reason);
    } finally {
      _starting = false;
    }
  }

  Future<File?> startSession({String reason = 'manual'}) async {
    if (_sessionActive) return _file;
    _enabled = true;
    try {
      final dir = _directory;
      await dir.create(recursive: true);
      var file = File(
        '${dir.path}${Platform.pathSeparator}${sessionFileName(DateTime.now())}',
      );
      var suffix = 1;
      while (await file.exists()) {
        final base = sessionFileName(DateTime.now()).replaceAll('.log', '');
        file = File(
          '${dir.path}${Platform.pathSeparator}$base-${suffix++}.log',
        );
      }
      _file = file;
      _sink = file.openWrite(mode: FileMode.append);
      _sessionActive = true;
      _seq = 0;
      _writtenBytes = 0;
      _lastError = null;
      _flushTimer?.cancel();
      _flushTimer = Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => unawaited(flush()),
      );
      event(
        'TRACE',
        'session_start',
        detail:
            'reason=$reason path=${file.path} platform=${Platform.operatingSystem} '
            'os=${Platform.operatingSystemVersion}',
      );
      _bump();
      return file;
    } catch (e) {
      _lastError = '$e';
      _sessionActive = false;
      _bump();
      return null;
    }
  }

  Future<void> stopSession({String reason = 'manual'}) async {
    if (!_sessionActive) {
      _enabled = false;
      _bump();
      return;
    }
    event('TRACE', 'session_stop', detail: 'reason=$reason');
    _enabled = false;
    _sessionActive = false;
    _flushTimer?.cancel();
    _flushTimer = null;
    await flush(closeSink: true);
    _bump();
  }

  Future<void> setEnabled(bool value) async {
    if (value) {
      await startSession(reason: 'settings_on');
    } else {
      await stopSession(reason: 'settings_off');
    }
  }

  void _enqueue(String line) {
    if (!_enabled) return;
    if (!_sessionActive) {
      // Pierwszy pakiet/znacznik po starcie aplikacji sam otwiera sesję.
      // Linia trafia do kolejki przed otwarciem pliku i zostanie zapisana
      // przy pierwszym flushu po utworzeniu sinka.
      unawaited(ensureStarted(reason: 'first_event'));
    }
    _queue.addLast(line);
    _queuedBytes += line.length + 1;
    if (_queue.length >= 200 || _queuedBytes >= 64 * 1024) {
      unawaited(flush());
    }
  }

  void _log({
    required String direction,
    required String protocol,
    required String eventName,
    String? serviceUuid,
    String? characteristicUuid,
    List<int>? bytes,
    String? detail,
  }) {
    if (!_enabled) return;
    _enqueue(
      formatLine(
        seq: ++_seq,
        monoUs: _clock.elapsedMicroseconds,
        wall: DateTime.now(),
        direction: direction,
        protocol: protocol,
        event: eventName,
        serviceUuid: serviceUuid,
        characteristicUuid: characteristicUuid,
        bytes: bytes,
        detail: detail,
      ),
    );
  }

  static void event(
    String protocol,
    String eventName, {
    String? serviceUuid,
    String? characteristicUuid,
    String? detail,
  }) {
    instance._log(
      direction: 'EVENT',
      protocol: protocol,
      eventName: eventName,
      serviceUuid: serviceUuid,
      characteristicUuid: characteristicUuid,
      detail: detail,
    );
  }

  static void marker(String name, {String? detail}) {
    event('APP', 'marker:$name', detail: detail);
  }

  static void rx(
    String protocol,
    String eventName, {
    String? serviceUuid,
    String? characteristicUuid,
    required List<int> bytes,
    String? detail,
  }) {
    instance._log(
      direction: 'RX',
      protocol: protocol,
      eventName: eventName,
      serviceUuid: serviceUuid,
      characteristicUuid: characteristicUuid,
      bytes: List<int>.of(bytes),
      detail: detail,
    );
  }

  static void tx(
    String protocol,
    String eventName, {
    String? serviceUuid,
    String? characteristicUuid,
    required List<int> bytes,
    String? detail,
  }) {
    instance._log(
      direction: 'TX',
      protocol: protocol,
      eventName: eventName,
      serviceUuid: serviceUuid,
      characteristicUuid: characteristicUuid,
      bytes: List<int>.of(bytes),
      detail: detail,
    );
  }

  Future<void> flush({bool closeSink = false}) {
    _ioChain = _ioChain.then((_) async {
      try {
        if (_sink == null && _queue.isNotEmpty && _enabled) {
          await ensureStarted(reason: 'flush');
        }
        final sink = _sink;
        var changed = closeSink;
        if (sink != null && _queue.isNotEmpty) {
          changed = true;
          final batch = StringBuffer();
          var bytes = 0;
          while (_queue.isNotEmpty) {
            final line = _queue.removeFirst();
            batch
              ..write(line)
              ..write('\n');
            bytes += line.length + 1;
          }
          _queuedBytes = 0;
          sink.write(batch.toString());
          _writtenBytes += bytes;
          await sink.flush();
        }
        if (closeSink) {
          await _sink?.flush();
          await _sink?.close();
          _sink = null;
        }
        if (changed) _bump();
      } catch (e) {
        _lastError = '$e';
        _bump();
      }
    });
    return _ioChain;
  }

  Future<File?> latestFile() async {
    await flush();
    final current = _file;
    if (current != null && await current.exists()) return current;
    try {
      final dir = _directory;
      if (!await dir.exists()) return null;
      File? newest;
      DateTime? newestModified;
      await for (final entity in dir.list()) {
        if (entity is! File || !entity.path.endsWith('.log')) continue;
        final modified = await entity.lastModified();
        if (newestModified == null || modified.isAfter(newestModified)) {
          newest = entity;
          newestModified = modified;
        }
      }
      return newest;
    } catch (e) {
      _lastError = '$e';
      return null;
    }
  }

  Future<int> latestSize() async {
    final file = await latestFile();
    if (file == null) return 0;
    try {
      return await file.length();
    } catch (_) {
      return approximateBytes;
    }
  }

  Future<int> clearOldLogs() async {
    await flush();
    var deleted = 0;
    try {
      final dir = _directory;
      if (!await dir.exists()) return 0;
      await for (final entity in dir.list()) {
        if (entity is File &&
            entity.path.endsWith('.log') &&
            entity.path != _file?.path) {
          await entity.delete();
          deleted++;
        }
      }
    } catch (e) {
      _lastError = '$e';
    }
    _bump();
    return deleted;
  }

  void _bump() {
    revision.value++;
  }

  @visibleForTesting
  void resetForTest() {
    _flushTimer?.cancel();
    _flushTimer = null;
    _queue.clear();
    _queuedBytes = 0;
    _writtenBytes = 0;
    _seq = 0;
    _enabled = true;
    _sessionActive = false;
    _starting = false;
    _file = null;
    _sink = null;
    _lastError = null;
  }

  @visibleForTesting
  List<String> get queuedForTest => List<String>.unmodifiable(_queue);
}
