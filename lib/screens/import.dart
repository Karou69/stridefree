import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../importer.dart';
import '../l10n.dart';
import '../models.dart';
import '../state.dart';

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
        SnackBar(content: Text(tx('\(fileName kaydedildi', '\)fileName saved'))),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Kaydedilemedi: \(e', 'Could not save:\)e'))),
      );
    }
  }
}

const _aiPromptTemplate = '''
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

WorkoutProgram? _parseAiPlanText(String raw) {
  final lines = raw
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && !l.startsWith('```'))
      .toList();

  var name = isEn ? 'AI Workout Plan' : 'Plan treningowy AI';
  var desc = '';
  final segments = <Segment>[];

  for (final line in lines) {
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

    final parts = line.split('|').map((e) => e.trim()).toList();
    if (parts.length < 2) continue;

    final timeParts = parts[0].split(':');
    int? sec;
    if (timeParts.length == 2) {
      final m = int.tryParse(timeParts[0]);
      final s = int.tryParse(timeParts[1]);
      if (m != null && s != null) sec = m * 60 + s;
    } else if (timeParts.length == 1) {
      final m = int.tryParse(timeParts[0]);
      if (m != null) sec = m * 60;
    }

    final speed = double.tryParse(parts[1].replaceAll(',', '.'));
    final incline = parts.length >= 3
        ? (double.tryParse(parts[2].replaceAll(',', '.').replaceAll('%', '')) ?? 0.0)
        : 0.0;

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
class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key});

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  bool busy = false;

  Future<void> _copyAiPrompt() async {
    await Clipboard.setData(const ClipboardData(text: _aiPromptTemplate));
    if (!mounted) return;
    _snack(
      isEn
          ? 'AI prompt copied! Paste it into any AI chat and add your goal.'
          : 'Skopiowano prompt! Wklej go do czatu AI i dopisz swój cel treningu.',
    );
  }

  Future<void> _importFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.trim().isEmpty) {
      _snack(isEn ? 'Clipboard is empty.' : 'Schowek jest pusty.');
      return;
    }

    final program = _parseAiPlanText(text);
    if (program == null) {
      _snack(
        isEn
            ? 'No valid plan found in clipboard. Use the AI prompt first.'
            : 'Nie rozpoznano planu w schowku. Użyj najpierw przycisku „Skopiuj prompt dla AI”.',
      );
      return;
    }

    if (!mounted) return;
    context.read<ProgramStore>().upsert(program);
    _snack(
      isEn
          ? 'Added "${program.name}" (${program.segments.length} segments) to Programs!'
          : 'Dodano „${program.name}” (${program.segments.length} etapów) do zakładki Programy!',
    );
  }

  Future<void> _pick() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv', 'xml', 'tcx', 'gpx', 'json'],
    );
    if (files.isEmpty) return;
    setState(() => busy = true);
    final results = <ImportResult>[];
    final errors = <String>[];
    for (final f in files) {
      try {
        final bytes = await f.xFile.readAsBytes();
        results.add(parseImportFile(f.name, bytes));
      } catch (e) {
        errors.add('${f.name}: ${e is FormatException ? e.message : e}');
      }
    }
    setState(() => busy = false);
    if (!mounted) return;
    if (results.isEmpty) {
      _snack(
        errors.isEmpty
            ? tx('Dosya okunamadı.', 'Could not read the file.')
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
          return AlertDialog(
            title: Text(
              tx(
                '${results.map((r) => r.format).toSet().join(', ')} içe aktar',
                'Import ${results.map((r) => r.format).toSet().join(', ')}',
              ),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tx(
                      '${chosen.length} koşu/yürüyüş · ${km.toStringAsFixed(1)} km'
                          '${dates.isEmpty ? '' : '\n${d(dates.first)} – ${d(dates.last)}'}',
                      '${chosen.length} runs/walks · ${km.toStringAsFixed(1)} km'
                          '${dates.isEmpty ? '' : '\n${d(dates.first)} – ${d(dates.last)}'}',
                    ),
                  ),
                  if (programs.isNotEmpty)
                    Text(
                      tx(
                        '${programs.length} özel program',
                        '${programs.length} custom ${programs.length == 1 ? 'program' : 'programs'}',
                      ),
                    ),
                  if (settings != null)
                    Text(tx('Profil ayarları', 'Profile settings')),
                  if (sources.length > 1) ...[
                    const SizedBox(height: 12),
                    Text(
                      tx('Kaynak uygulamalar:', 'Source apps:'),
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
                        'Okunamayan: ${errors.join(', ')}',
                        'Unreadable: ${errors.join(', ')}',
                      ),
                      style: TextStyle(color: Theme.of(c).colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    tx(
                      'Zaten kayıtlı olan antrenmanlar atlanır.',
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
                child: Text(tx('Vazgeç', 'Cancel')),
              ),
              FilledButton(
                onPressed:
                    chosen.isEmpty && programs.isEmpty && settings == null
                    ? null
                    : () => Navigator.pop(c, true),
                child: Text(tx('İçe aktar', 'Import')),
              ),
            ],
          );
        },
      ),
    );
    if (ok != true || !mounted) return;

    final chosen = all.where(
      (s) => sources.isEmpty || selected.contains(s.source),
    );
    final added = context.read<HistoryStore>().importMany(chosen);
    final pAdded = context.read<ProgramStore>().importMany(programs);
    if (settings != null) context.read<SettingsStore>().restore(settings);
    _snack(
      tx(
        '$added antrenman${pAdded > 0 ? ', $pAdded program' : ''} eklendi'
            '${chosen.length - added > 0 ? ' (${chosen.length - added} tekrar atlandı)' : ''}.',
        '$added ${added == 1 ? 'workout' : 'workouts'}${pAdded > 0 ? ', $pAdded ${pAdded == 1 ? 'program' : 'programs'}' : ''} added'
            '${chosen.length - added > 0 ? ' (${chosen.length - added} duplicates skipped)' : ''}.',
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
      'stridefree-${tx('yedek', 'backup')}-${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}.json',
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
      appBar: AppBar(title: Text(tx('Verileri aktar', 'Transfer data'))),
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
                            isEn ? 'AI Workout Generator' : 'Plan treningowy od AI',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        isEn
                            ? '1. Copy the instruction for AI and paste it into any AI chat.\n2. Copy the generated plan and tap "Paste plan from clipboard".'
                            : '1. Skopiuj instrukcję dla AI i wklej ją do dowolnego czatu AI.\n2. Skopiuj wygenerowany plan i kliknij „Wklej plan ze schowka”.',
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: const Icon(Icons.copy),
                              label: Text(
                                isEn ? 'Copy AI prompt' : 'Skopiuj prompt dla AI',
                              ),
                              onPressed: _copyAiPrompt,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton.icon(
                              icon: const Icon(Icons.content_paste_go),
                              label: Text(
                                isEn ? 'Paste plan' : 'Wklej plan ze schowka',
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
                          'Başka uygulamadan aktar',
                          'Import from another app',
                        ),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tx(
                          'Strava, Apple Sağlık veya dosyalardaki eski koşularınızı tek seferde geçmişinize ekleyin:',
                          'Add your past runs from Strava, Apple Health or files to your history in one go:',
                        ),
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 8),
                      step(
                        Icons.directions_run,
                        tx('Strava üzerinden', 'From Strava'),
                        tx(
                          'strava.com → Ayarlar → Hesabım → "Hesabınızı indirin". '
                              'Gelen zip içindeki activities.csv dosyasını seçin.',
                          'strava.com → Settings → My Account → "Download or Delete Your Account". '
                              'Pick the activities.csv file from the zip you receive.',
                        ),
                      ),
                      step(
                        Icons.favorite,
                        tx(
                          'Apple Sağlık üzerinden (iPhone)',
                          'From Apple Health (iPhone)',
                        ),
                        tx(
                          'Sağlık → profil resmi → "Tüm sağlık verilerini dışa aktar". '
                              'export.zip içindeki export.xml dosyasını seçin; hangi uygulamanın kayıtlarının alınacağını seçebilirsiniz.',
                          'Health → profile picture → "Export All Health Data". '
                              'Pick export.xml from export.zip; you can choose which apps\' records to import.',
                        ),
                      ),
                      step(
                        Icons.description,
                        tx('TCX / GPX dosyaları', 'TCX / GPX files'),
                        tx(
                          'Garmin, Zwift, Strava vb. uygulamalardan dışa aktarılan dosyalar.',
                          'Files exported from Garmin, Zwift, Strava and similar apps.',
                        ),
                      ),
                      step(
                        Icons.table_chart,
                        tx('Elle tablo (CSV)', 'Manual spreadsheet (CSV)'),
                        tx(
                          'Sütunlar: tarih, süre, mesafe, kalori (ör. "05.11.2025 07:30, 32:10, 5.2, 310").',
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
                                'Dosya seç ve içe aktar',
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
                        tx('Yedekleme', 'Backup'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tx(
                          'Verileriniz yalnızca bu cihazda durur. Telefon değiştirirken yedek alın, '
                              'yeni cihazda yukarıdaki "Dosya seç" ile geri yükleyin.',
                          'Your data stays only on this device. Make a backup when switching phones '
                              'and restore it on the new device with "Choose file" above.',
                        ),
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.save_alt),
                        label: Text(tx('Yedek al (.json)', 'Back up (.json)')),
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
