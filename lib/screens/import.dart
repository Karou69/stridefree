// Ekran importu (Strava, Apple Health, TCX, GPX, CSV, plan ze schowka AI) i kopii zapasowej.
import 'dart:convert';
import 'dart:io' show File;
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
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
    if (head.contains('<HealthData') ||
        head.contains('HKWorkoutActivityType')) {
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

String _joinStrings(List<String> values, String separator) {
  final len = values.length;
  if (len == 0) return '';
  final out = StringBuffer(values[0]);
  for (int i = 1; i < len; ++i) {
    out.write(separator);
    out.write(values[i]);
  }
  return out.toString();
}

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
          content: Text(tx('Nie udało się zapisać: $e', 'Could not save: $e')),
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
  final lines = raw.split('\n');
  final lineCount = lines.length;
  var name = tx('Plan treningowy AI', 'AI Workout Plan');
  var desc = '';
  final segments = <Segment>[];

  for (int lineIndex = 0; lineIndex < lineCount; ++lineIndex) {
    var line = lines[lineIndex].trim();
    if (line.isEmpty || line.startsWith('```')) continue;
    if (line.toUpperCase().startsWith('PLAN:')) {
      final header = line.substring(5).trim();
      final separator = header.indexOf('|');
      final parsedName =
          (separator < 0 ? header : header.substring(0, separator)).trim();
      if (parsedName.isNotEmpty) name = parsedName;
      if (separator >= 0) desc = header.substring(separator + 1).trim();
      continue;
    }

    line = line.replaceFirst(RegExp(r'^(?:[-*•]+|\d+[.)])\s+'), '');

    final firstSeparator = line.indexOf('|');
    if (firstSeparator < 0) continue;
    final secondSeparator = line.indexOf('|', firstSeparator + 1);
    final timePart = line.substring(0, firstSeparator).trim();
    final speedPart =
        (secondSeparator < 0
                ? line.substring(firstSeparator + 1)
                : line.substring(firstSeparator + 1, secondSeparator))
            .trim();
    final thirdSeparator = secondSeparator < 0
        ? -1
        : line.indexOf('|', secondSeparator + 1);
    final inclinePart = secondSeparator < 0
        ? '0'
        : line
              .substring(
                secondSeparator + 1,
                thirdSeparator < 0 ? line.length : thirdSeparator,
              )
              .trim();

    final timeParts = timePart.split(':');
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

    final speedStr = speedPart
        .replaceAll(',', '.')
        .replaceAll(RegExp(r'km/h|kmh|mph', caseSensitive: false), '')
        .trim();
    final speed = double.tryParse(speedStr);

    final incStr = inclinePart.replaceAll(',', '.').replaceAll('%', '').trim();
    final incline = double.tryParse(incStr) ?? 0.0;

    if (sec != null &&
        sec >= 10 &&
        speed != null &&
        speed >= 1.0 &&
        speed <= 25.0) {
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

class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key});

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  final ValueNotifier<bool> _busy = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _busy.dispose();
    super.dispose();
  }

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
    if (!mounted) return;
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
        'Dodano „${program.name}” (${program.segments.length} ${plPlural(program.segments.length, 'etap', 'etapy', 'etapów')}) do zakładki Programy!',
        'Added "${program.name}" (${program.segments.length} segments) to Programs!',
      ),
    );
  }

  Future<void> _pick() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv', 'xml', 'tcx', 'gpx', 'json'],
    );
    if (!mounted || files.isEmpty) return;
    _busy.value = true;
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
    _busy.value = false;
    if (results.isEmpty) {
      _snack(
        errors.isEmpty
            ? tx('Nie udało się odczytać pliku.', 'Could not read the file.')
            : _joinStrings(errors, '\n'),
      );
      return;
    }
    await _confirm(results, errors);
  }

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _confirm(List<ImportResult> results, List<String> errors) async {
    final all = <WorkoutSession>[];
    final programs = <WorkoutProgram>[];
    final sources = <String, int>{};
    Map<String, dynamic>? settings;
    final resultCount = results.length;
    for (int i = 0; i < resultCount; ++i) {
      final result = results[i];
      all.addAll(result.sessions);
      programs.addAll(result.programs);
      for (final entry in result.sources.entries) {
        sources[entry.key] = (sources[entry.key] ?? 0) + entry.value;
      }
      settings ??= result.settings;
    }
    final selected = <String>{};
    for (final key in sources.keys) {
      selected.add(key);
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setD) {
          var chosenCount = 0;
          var km = 0.0;
          DateTime? firstDate;
          DateTime? lastDate;
          final allLen = all.length;
          for (int i = 0; i < allLen; ++i) {
            final session = all[i];
            if (sources.isNotEmpty && !selected.contains(session.source)) {
              continue;
            }
            chosenCount++;
            km += session.distanceKm;
            if (firstDate == null || session.start.isBefore(firstDate)) {
              firstDate = session.start;
            }
            if (lastDate == null || session.start.isAfter(lastDate)) {
              lastDate = session.start;
            }
          }
          String d(DateTime t) => '${t.day}.${t.month}.${t.year}';
          final formatSet = <String>{};
          for (int i = 0; i < resultCount; ++i) {
            formatSet.add(results[i].format);
          }
          final formatBuffer = StringBuffer();
          for (final format in formatSet) {
            if (formatBuffer.length > 0) formatBuffer.write(', ');
            formatBuffer.write(format);
          }
          final formats = formatBuffer.toString();
          return AlertDialog(
            title: Text(tx('Import: $formats', 'Import $formats')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tx(
                      '$chosenCount ${plPlural(chosenCount, 'trening', 'treningi', 'treningów')} · ${km.toStringAsFixed(1)} km'
                          '${firstDate == null ? '' : '\n${d(firstDate)} – ${d(lastDate!)}'}',
                      '$chosenCount runs/walks · ${km.toStringAsFixed(1)} km'
                          '${firstDate == null ? '' : '\n${d(firstDate)} – ${d(lastDate!)}'}',
                    ),
                  ),
                  if (programs.isNotEmpty)
                    Text(
                      tx(
                        '${programs.length} ${plPlural(programs.length, 'własny program', 'własne programy', 'własnych programów')}',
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
                        'Nieczytelne: ${_joinStrings(errors, ', ')}',
                        'Unreadable: ${_joinStrings(errors, ', ')}',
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
                    chosenCount == 0 && programs.isEmpty && settings == null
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

    final chosen = <WorkoutSession>[];
    final allLen = all.length;
    for (int i = 0; i < allLen; ++i) {
      final session = all[i];
      if (sources.isEmpty || selected.contains(session.source)) {
        chosen.add(session);
      }
    }
    final added = context.read<HistoryStore>().importMany(chosen);
    final pAdded = context.read<ProgramStore>().importMany(programs);
    if (settings != null) context.read<SettingsStore>().restore(settings);
    final skipped = chosen.length - added;
    _snack(
      tx(
        'Dodano: $added ${plPlural(added, 'trening', 'treningi', 'treningów')}'
            '${pAdded > 0 ? ', $pAdded ${plPlural(pAdded, 'własny program', 'własne programy', 'własnych programów')}' : ''}'
            '${skipped > 0 ? ' (pominięto duplikaty: $skipped)' : ''}.',
        '$added ${added == 1 ? 'workout' : 'workouts'}'
            '${pAdded > 0 ? ', $pAdded ${pAdded == 1 ? 'program' : 'programs'}' : ''} added'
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
                      ValueListenableBuilder<bool>(
                        valueListenable: _busy,
                        builder: (context, busy, _) => SizedBox(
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
