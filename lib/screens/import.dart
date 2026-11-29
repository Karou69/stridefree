import 'dart:convert';
import 'dart:io' show File;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../importer.dart';
import '../l10n.dart';
import '../models.dart';
import '../state.dart';

Future<ImportResult> _parseFileInIsolate(
  String name,
  String? path,
  List<int>? fallbackBytes,
  AppLang lang,
) async {
  langOverride = lang;
  if (path != null) {
    final file = File(path);
    final raf = await file.open();
    List<int> headBytes;
    try {
      headBytes = await raf.read(4096);
    } finally {
      await raf.close();
    }
    final head = utf8.decode(headBytes, allowMalformed: true);
    if (head.contains('<HealthData') || head.contains('HKWorkoutActivityType')) {
      return parseAppleHealthStream(
        file.openRead().transform(const Utf8Decoder(allowMalformed: true)),
      );
    }
    final bytes = await file.readAsBytes();
    return parseImportFile(name, bytes);
  }
  return parseImportFile(name, fallbackBytes!);
}

Future<ImportResult> _runImportInIsolate(
  String name,
  String? path,
  List<int>? fallbackBytes,
  AppLang lang,
) => Isolate.run(() => _parseFileInIsolate(name, path, fallbackBytes, lang));

Future<void> saveTextFile(
  BuildContext context,
  String fileName,
  String content,
  String mime,
) async {
  try {
    final uri = await FilePicker.saveFile(
      fileName: fileName,
      bytes: Uint8List.fromList(utf8.encode(content)),
      mimeType: mime,
    );
    if (uri != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Zapisano $fileName', '$fileName saved'))),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tx('Nie udało się zapisać: $e', 'Could not save: $e'),
          ),
        ),
      );
    }
  }
}

const _aiPromptTemplatePl = '''
Ułóż mi plan treningowy na bieżnię i wypisz go WYŁĄCZNIE w poniższym formacie tekstowym (bez dodatkowych komentarzy):
PLAN: Nazwa treningu | Krótki opis celu treningu
mm:ss | prędkość_kmh | nachylenie_procent

Przykład:
PLAN: Interwały Fat Burn | 25 min zmiennego tempa na spalanie tłuszczu
05:00 | 5.0 | 0
01:30 | 9.5 | 2
02:00 | 5.5 | 0
04:00 | 4.5 | 0

Mój cel i poziom na ten trening to: ''';

const _aiPromptTemplateEn = '''
Create a treadmill workout plan for me and output it ONLY in the following plain text format (no extra commentary):
PLAN: Workout Name | Short goal description
mm:ss | speed_kmh | incline_percent

Example:
PLAN: Fat Burn Intervals | 25 min variable pace for fat burning
05:00 | 5.0 | 0
01:30 | 9.5 | 2
02:00 | 5.5 | 0
04:00 | 4.5 | 0

My goal and fitness level for this workout: ''';

WorkoutProgram? _parseAiPlanText(String raw) {
  final lines = raw
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && !l.startsWith('\u0060\u0060\u0060'))
      .toList();

  var name = tx('Plan treningowy AI', 'AI Workout Plan');
  var desc = '';
  final segments = <Segment>[];

  for (var line in lines) {
    if (line.toUpperCase().startsWith('PLAN:')) {
      final header = line.substring(5).trim();
      final parts = header.split('|');
      if (parts.isNotEmpty && parts[0].trim().isNotEmpty) {
        name = parts[0].trim();
      }
      if (parts.length > 1) {
        desc = parts[1].trim();
      }
      continue;
    }

    line = line.replaceFirst(RegExp(r'^(?:[-*•]+|\d+[.)])\s+'), '');

    final parts = line.split('|').map((e) => e.trim()).toList();
    if (parts.length < 2) continue;

    final timeParts = parts[0].split(':');
    int? sec;
    if (timeParts.length == 3) {
      final h = int.tryParse(timeParts[0]);
      final m = int.tryParse(timeParts[1]);
      final s = int.tryParse(timeParts[2]);
      if (h != null && m != null && s != null) sec = h * 3600 + m * 60 + s;
    } else if (timeParts.length == 2) {
      final m = int.tryParse(timeParts[0]);
      final s = int.tryParse(timeParts[1]);
      if (m != null && s != null) sec = m * 60 + s;
    } else if (timeParts.length == 1) {
      final m = int.tryParse(timeParts[0].replaceAll(RegExp(r'[^\d]'), ''));
      if (m != null) sec = m * 60;
    }

    final speedStr = parts[1]
        .replaceAll(',', '.')
        .replaceAll(RegExp(r'km/h|kmh|mph', caseSensitive: false), '')
        .trim();
    final speed = double.tryParse(speedStr);

    final incStr = parts.length >= 3
        ? parts[2].replaceAll(',', '.').replaceAll('%', '').trim()
        : '0';
    final incline = double.tryParse(incStr) ?? 0.0;

    if (sec != null && sec >= 10 && speed != null && speed >= 1.0 && speed <= 25.0) {
      segments.add(
        Segment(
          durationSec: sec.clamp(10, 7200),
          speed: speed.clamp(1.0, 25.0),
          incline: incline.clamp(0.0, 15.0),
        ),
      );
    }
  }

  if (segments.isEmpty) return null;
  return WorkoutProgram(
    id: 'ai_${DateTime.now().microsecondsSinceEpoch}',
    name: name,
    description: desc,
    segments: segments,
  );
}

String _plWorkoutsWord(int n) {
  if (n == 1) return 'trening';
  final m10 = n % 10;
  final m100 = n % 100;
  if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) return 'treningi';
  return 'treningów';
}

String _plProgramsWord(int n) {
  if (n == 1) return 'własny program';
  final m10 = n % 10;
  final m100 = n % 100;
  if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) return 'własne programy';
  return 'własnych programów';
}

class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key});

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  bool busy = false;

  Future<void> _copyAiPrompt() async {
    await Clipboard.setData(
      ClipboardData(text: isEn ? _aiPromptTemplateEn : _aiPromptTemplatePl),
    );
    if (!mounted) return;
    _snack(
      tx(
        'Skopiowano prompt! Wklej go do czatu AI i dopisz swój cel treningu.',
        'AI prompt copied! Paste it into any AI chat and add your goal.',
      ),
    );
  }

  Future<void> _importFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.trim().isEmpty) {
      _snack(tx('Schowek jest pusty.', 'Clipboard is empty.'));
      return;
    }

    final program = _parseAiPlanText(text);
    if (program == null) {
      _snack(
        tx(
          'Nie rozpoznano planu w schowku. Użyj najpierw przycisku „Skopiuj prompt dla AI”.',
          'No valid plan found in clipboard. Use the AI prompt first.',
        ),
      );
      return;
    }

    if (!mounted) return;
    context.read<ProgramStore>().upsert(program);
    _snack(
      tx(
        'Dodano „${program.name}” (${program.segments.length} etapów) do zakładki Programy!',
        'Added "${program.name}" (${program.segments.length} segments) to Programs!',
      ),
    );
  }

  Future<void> _pick() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv', 'xml', 'tcx', 'gpx', 'json'],
    );
    if (files.isEmpty) return;
    setState(() => busy = true);
    final lang = appLang;
    final results = <ImportResult>[];
    final errors = <String>[];
    for (final f in files) {
      final name = f.name;
      final path = kIsWeb ? null : f.path;
      try {
        if (!kIsWeb && path != null) {
          results.add(await _runImportInIsolate(name, path, null, lang));
        } else {
          final bytes = await f.xFile.readAsBytes();
          if (!kIsWeb) {
            results.add(await _runImportInIsolate(name, null, bytes, lang));
          } else {
            results.add(parseImportFile(name, bytes));
          }
        }
      } catch (e) {
        errors.add('$name: ${e is FormatException ? e.message : e}');
      }
    }
    if (!mounted) return;
    setState(() => busy = false);
    if (results.isEmpty) {
      _snack(
        errors.isEmpty
            ? tx('Nie udało się odczytać pliku.', 'Could not read the file.')
            : errors.join('\n'),
      );
      return;
    }
    await _confirm(results, errors);
  }

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _confirm(List<ImportResult> results, List<String> errors) async {
    final all = results.expand((r) => r.sessions).toList();
    final sources = <String, int>{};
    for (final r in results) {
      r.sources.forEach((k, v) => sources[k] = (sources[k] ?? 0) + v);
    }
    final programs = results.expand((r) => r.programs).toList();
    final settings = results
        .map((r) => r.settings)
        .whereType<Map<String, dynamic>>()
        .firstOrNull;

    final selected = sources.keys.toSet();

    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setD) {
          final chosen = all
              .where((s) => sources.isEmpty || selected.contains(s.source))
              .toList();
          final km = chosen.fold(0.0, (a, s) => a + s.distanceKm);
          final dates = chosen.map((s) => s.start).toList()..sort();
          String d(DateTime t) => '${t.day}.${t.month}.${t.year}';
          final formats = results.map((r) => r.format).toSet().join(', ');
          return AlertDialog(
            title: Text(tx('Import: $formats', 'Import $formats')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tx(
                      '${chosen.length} ${_plWorkoutsWord(chosen.length)} · ${km.toStringAsFixed(1)} km'
                          '${dates.isEmpty ? '' : '\n${d(dates.first)} – ${d(dates.last)}'}',
                      '${chosen.length} runs/walks · ${km.toStringAsFixed(1)} km'
                          '${dates.isEmpty ? '' : '\n${d(dates.first)} – ${d(dates.last)}'}',
                    ),
                  ),
                  if (programs.isNotEmpty)
                    Text(
                      tx(
                        '${programs.length} ${_plProgramsWord(programs.length)}',
                        '${programs.length} custom ${programs.length == 1 ? 'program' : 'programs'}',
                      ),
                    ),
                  if (settings != null)
                    Text(tx('Ustawienia profilu', 'Profile settings')),
                  if (sources.length > 1) ...[
                    const SizedBox(height: 12),
                    Text(
                      tx('Aplikacje źródłowe:', 'Source apps:'),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    for (final e in sources.entries)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: selected.contains(e.key),
                        title: Text('${e.key} (${e.value})'),
                        onChanged: (v) => setD(
                          () => v == true
                              ? selected.add(e.key)
                              : selected.remove(e.key),
                        ),
                      ),
                  ],
                  if (errors.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      tx(
                        'Nieczytelne: ${errors.join(', ')}',
                        'Unreadable: ${errors.join(', ')}',
                      ),
                      style: TextStyle(color: Theme.of(c).colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    tx(
                      'Już zapisane treningi zostaną pominięte.',
                      'Workouts already saved will be skipped.',
                    ),
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(c).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: Text(tx('Anuluj', 'Cancel')),
              ),
              FilledButton(
                onPressed:
                    chosen.isEmpty && programs.isEmpty && settings == null
                    ? null
                    : () => Navigator.pop(c, true),
                child: Text(tx('Importuj', 'Import')),
              ),
            ],
          );
        },
      ),
    );
    if (ok != true || !mounted) return;

    final chosen = all
        .where((s) => sources.isEmpty || selected.contains(s.source))
        .toList();
    final added = context.read<HistoryStore>().importMany(chosen);
    final pAdded = context.read<ProgramStore>().importMany(programs);
    if (settings != null) context.read<SettingsStore>().restore(settings);
    final skipped = chosen.length - added;
    _snack(
      tx(
        'Dodano: $added ${_plWorkoutsWord(added)}${pAdded > 0 ? ', $pAdded ${_plProgramsWord(pAdded)}' : ''}'
            '${skipped > 0 ? ' (pominięto duplikaty: $skipped)' : ''}.',
        '$added ${added == 1 ? 'workout' : 'workouts'}${pAdded > 0 ? ', $pAdded ${pAdded == 1 ? 'program' : 'programs'}' : ''} added'
            '${skipped > 0 ? ' ($skipped duplicates skipped)' : ''}.',
      ),
    );
  }

  void _backup() {
    final json = buildBackup(
      sessions: context.read<HistoryStore>().sessions,
      programs: context.read<ProgramStore>().custom,
      settings: context.read<SettingsStore>().toJson(),
    );
    final n = DateTime.now();
    saveTextFile(
      context,
      'stridefree-${tx('kopia', 'backup')}-${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}.json',
      json,
      'application/json',
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget step(IconData icon, String title, String body) => ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: cs.secondaryContainer,
        child: Icon(icon, color: cs.onSecondaryContainer),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(body),
    );

    return Scaffold(
      appBar: AppBar(title: Text(tx('Przenoszenie danych', 'Transfer data'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.auto_awesome, color: cs.primary),
                          const SizedBox(width: 8),
                          Text(
                            tx('Plan treningowy od AI', 'AI Workout Generator'),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        tx(
                          '1. Skopiuj instrukcję dla AI i wklej ją do dowolnego czatu AI.\n2. Skopiuj wygenerowany plan i kliknij „Wklej plan ze schowka”.',
                          '1. Copy the instruction for AI and paste it into any AI chat.\n2. Copy the generated plan and tap "Paste plan from clipboard".',
                        ),
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: const Icon(Icons.copy),
                              label: Text(
                                tx('Skopiuj prompt dla AI', 'Copy AI prompt'),
                              ),
                              onPressed: _copyAiPrompt,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton.icon(
                              icon: const Icon(Icons.content_paste_go),
                              label: Text(
                                tx('Wklej plan ze schowka', 'Paste plan'),
                              ),
                              onPressed: _importFromClipboard,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tx(
                          'Importuj z innej aplikacji',
                          'Import from another app',
                        ),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tx(
                          'Dodaj swoje dotychczasowe biegi ze Stravy, Apple Health lub plików do historii za jednym razem:',
                          'Add your past runs from Strava, Apple Health or files to your history in one go:',
                        ),
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 8),
                      step(
                        Icons.directions_run,
                        tx('Ze Stravy', 'From Strava'),
                        tx(
                          'strava.com → Ustawienia → Moje konto → „Pobierz lub usuń swoje konto”. Wybierz plik activities.csv z pobranego archiwum zip.',
                          'strava.com → Settings → My Account → "Download or Delete Your Account". Pick the activities.csv file from the zip you receive.',
                        ),
                      ),
                      step(
                        Icons.favorite,
                        tx(
                          'Z Apple Health (iPhone)',
                          'From Apple Health (iPhone)',
                        ),
                        tx(
                          'Zdrowie → zdjęcie profilowe → „Eksportuj wszystkie dane zdrowotne”. Wybierz export.xml z archiwum export.zip; możesz wybrać aplikacje do zaimportowania.',
                          'Health → profile picture → "Export All Health Data". Pick export.xml from export.zip; you can choose which apps\' records to import.',
                        ),
                      ),
                      step(
                        Icons.description,
                        tx('Pliki TCX / GPX', 'TCX / GPX files'),
                        tx(
                          'Pliki wyeksportowane z aplikacji Garmin, Zwift, Strava i podobnych.',
                          'Files exported from Garmin, Zwift, Strava and similar apps.',
                        ),
                      ),
                      step(
                        Icons.table_chart,
                        tx('Własny arkusz (CSV)', 'Manual spreadsheet (CSV)'),
                        tx(
                          'Kolumny: data, czas trwania, dystans, kalorie (np. „05.11.2025 07:30, 32:10, 5.2, 310”).',
                          'Columns: date, duration, distance, calories (e.g. "05.11.2025 07:30, 32:10, 5.2, 310").',
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          icon: busy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.file_open),
                          label: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              tx(
                                'Wybierz plik i zaimportuj',
                                'Choose file and import',
                              ),
                            ),
                          ),
                          onPressed: busy ? null : _pick,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tx('Kopia zapasowa', 'Backup'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tx(
                          'Twoje dane pozostają wyłącznie na tym urządzeniu. Utwórz kopię zapasową przy zmianie telefonu i przywróć ją na nowym urządzeniu przyciskiem „Wybierz plik” powyżej.',
                          'Your data stays only on this device. Make a backup when switching phones and restore it on the new device with "Choose file" above.',
                        ),
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.save_alt),
                        label: Text(
                          tx('Utwórz kopię (.json)', 'Back up (.json)'),
                        ),
                        onPressed: _backup,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void exportSessionTcx(BuildContext context, WorkoutSession s) {
  final t = s.start;
  saveTextFile(
    context,
    'stridefree-${t.year}${t.month.toString().padLeft(2, '0')}${t.day.toString().padLeft(2, '0')}-'
        '${t.hour.toString().padLeft(2, '0')}${t.minute.toString().padLeft(2, '0')}.tcx',
    buildTcx(s),
    'application/vnd.garmin.tcx+xml',
  );
}
