import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Persistent file-based debug logger for diagnosing BLE/FTMS, pause, and AI issues.
class AppLogger {
  AppLogger._();

  static final AppLogger instance = AppLogger._();

  static const int _maxFileBytes = 5 * 1024 * 1024; // 5 MB
  static const int _trimKeepBytes = 2560 * 1024; // 2.5 MB
  static const int _maxMemoryLines = 500;

  final ListQueue<String> _memoryLines = ListQueue<String>(_maxMemoryLines);
  File? _logFile;
  Future<void> _writeChain = Future<void>.value();
  int _writes = 0;

  String get logFilePath =>
      _logFile?.path ??
      '${Directory.systemTemp.path}${Platform.pathSeparator}stridefree_debug.log';

  File _ensureFile() {
    return _logFile ??= File(logFilePath);
  }

  static void log(String tag, String message) {
    instance._log(tag, message);
  }

  void _log(String tag, String message) {
    final now = DateTime.now();
    final ts =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}.'
        '${now.millisecond.toString().padLeft(3, '0')}';
    final line = '[$ts] [$tag] $message';

    if (!kReleaseMode) debugPrint(line);

    if (_memoryLines.length >= _maxMemoryLines) {
      _memoryLines.removeFirst();
    }
    _memoryLines.addLast(line);

    _writeChain = _writeChain.then((_) async {
      try {
        final file = _ensureFile();
        // Stat + ewentualny trim tylko co 256 wpisów; flush:true na każdy
        // wpis wymuszał fsync w ścieżce komend BLE.
        if ((++_writes & 255) == 0 && await file.exists()) {
          final len = await file.length();
          if (len > _maxFileBytes) {
            final bytes = await file.readAsBytes();
            final start = bytes.length > _trimKeepBytes
                ? bytes.length - _trimKeepBytes
                : 0;
            // Find next newline so we don't cut in the middle of a line
            var nl = bytes.indexOf(10, start);
            if (nl < 0 || nl + 1 >= bytes.length) nl = start;
            await file.writeAsBytes(bytes.sublist(nl + 1));
          }
        }
        await file.writeAsString('$line\n', mode: FileMode.append);
      } catch (e) {
        debugPrint('AppLogger write error: $e');
      }
    });
  }

  List<String> get recentLines => List<String>.unmodifiable(_memoryLines);

  Future<String> readAll() async {
    await _writeChain;
    try {
      final file = _ensureFile();
      if (await file.exists()) {
        return await file.readAsString();
      }
    } catch (e) {
      debugPrint('AppLogger read error: $e');
    }
    if (_memoryLines.isEmpty) return '';
    final iterator = _memoryLines.iterator;
    if (!iterator.moveNext()) return '';
    final out = StringBuffer(iterator.current);
    while (iterator.moveNext()) {
      out
        ..write('\n')
        ..write(iterator.current);
    }
    return out.toString();
  }

  Future<void> clear() async {
    _memoryLines.clear();
    await _writeChain;
    try {
      final file = _ensureFile();
      if (await file.exists()) {
        await file.writeAsString('', flush: true);
      }
    } catch (e) {
      debugPrint('AppLogger clear error: $e');
    }
  }
}
