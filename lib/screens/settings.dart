// Profil i ustawienia (zwijana sekcja rankingu, zsynchronizowane pola, AI, chmura GitHub).
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../ai_generator.dart';
import '../app_logger.dart';
import '../ble_trace.dart';
import '../devices.dart';
import '../l10n.dart';
import '../ranking.dart';
import '../state.dart';
import '../ui_scale.dart';
import '../widgets.dart';
import 'import.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    context.select<SettingsStore, int>((store) => store.revision);
    final workoutActive = context.select<WorkoutController, bool>(
      (w) => w.active,
    );
    final s = context.read<SettingsStore>();
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(tx('Profil i ustawienia', 'Profile & Settings')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          _Section(tx('Język', 'Language'), [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: SegmentedButton<String>(
                segments: [
                  ButtonSegment(
                    value: 'system',
                    label: Text(tx('Systemowy', 'System')),
                  ),
                  const ButtonSegment(value: 'pl', label: Text('Polski')),
                  const ButtonSegment(value: 'en', label: Text('English')),
                ],
                selected: {s.language},
                onSelectionChanged: workoutActive
                    ? null
                    : (v) => s.setLanguage(v.first),
              ),
            ),
            if (workoutActive)
              Text(
                tx(
                  'Język można zmienić po zakończeniu treningu.',
                  'Language can be changed after the workout.',
                ),
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
          ]),
          _Section(tx('Wyświetlanie', 'Display'), [
            Builder(
              builder: (context) {
                final view = View.of(context);
                final shortestSide =
                    view.physicalSize.shortestSide / view.devicePixelRatio;
                final effective = UiScale.effectivePercent(
                  s.uiScalePercent,
                  shortestSide,
                );
                final auto = s.uiScalePercent == UiScale.autoPercent;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tx(
                              'Skala interfejsu / DPI',
                              'Interface scale / DPI',
                            ),
                          ),
                        ),
                        Text(
                          auto
                              ? '${tx('Auto', 'Auto')} · $effective%'
                              : '$effective%',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: cs.primary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tx(
                        'Auto powiększa cały interfejs na tablecie. Ręczna skala działa od razu i jest zapisywana na tym urządzeniu.',
                        'Auto enlarges the whole interface on tablets. Manual scale applies immediately and is saved on this device.',
                      ),
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    Slider(
                      min: UiScale.minPercent.toDouble(),
                      max: UiScale.maxPercent.toDouble(),
                      divisions:
                          (UiScale.maxPercent - UiScale.minPercent) ~/
                          UiScale.stepPercent,
                      value: effective
                          .clamp(UiScale.minPercent, UiScale.maxPercent)
                          .toDouble(),
                      label: '$effective%',
                      onChanged: (v) => s.setUiScalePercent(v.round()),
                    ),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        ChoiceChip(
                          label: Text(tx('Auto', 'Auto')),
                          selected: auto,
                          onSelected: (_) =>
                              s.setUiScalePercent(UiScale.autoPercent),
                        ),
                        TextButton(
                          onPressed: () => s.setUiScalePercent(100),
                          child: Text(tx('Reset 100%', 'Reset 100%')),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ]),
          _Section(tx('Profil', 'Profile'), [
            _Row(
              tx('Waga', 'Weight'),
              AdjustControl(
                compact: true,
                label: 'kg',
                value: s.weightKg.toStringAsFixed(0),
                onMinus: () =>
                    s.update(weight: (s.weightKg - 1).clamp(30, 250)),
                onPlus: () => s.update(weight: (s.weightKg + 1).clamp(30, 250)),
              ),
            ),
            _Row(
              tx('Wzrost', 'Height'),
              AdjustControl(
                compact: true,
                label: 'cm',
                value: s.heightCm.toStringAsFixed(0),
                onMinus: () =>
                    s.update(height: (s.heightCm - 1).clamp(100, 230)),
                onPlus: () =>
                    s.update(height: (s.heightCm + 1).clamp(100, 230)),
              ),
            ),
            _Row(
              tx('Wiek', 'Age'),
              AdjustControl(
                compact: true,
                label: tx('lat', 'yrs'),
                value: '${s.age}',
                onMinus: () => s.update(age: (s.age - 1).clamp(10, 100)),
                onPlus: () => s.update(age: (s.age + 1).clamp(10, 100)),
              ),
            ),
            Text(
              tx(
                'Kalorie są obliczane na podstawie wagi (wzór ACSM), a strefy tętna na podstawie wieku (maks. ${s.maxHr} bpm). '
                    'Jeśli bieżnia nie liczy kroków, są one szacowane na podstawie wzrostu i prędkości (≈).',
                'Calories are based on your weight (ACSM formula), heart-rate zones on your age (max ${s.maxHr} bpm). '
                    "If the treadmill doesn't count steps, they're estimated from your height and speed (≈).",
              ),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          ]),
          _Section(
            tx('Ranking, liga i wyścig na żywo', 'Ranking & Live Race'),
            [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  tx(
                    'Włącz rankingi i wyścigi na żywo',
                    'Enable rankings & live races',
                  ),
                ),
                subtitle: Text(
                  s.rankingEnabled
                      ? tx(
                          'Aktywne w całej aplikacji (Bieg, Trening, Historia)',
                          'Active across the app (Home, Workout, History)',
                        )
                      : tx(
                          'Wyłączone — zakładki i paski rankingu są ukryte',
                          'Disabled — ranking tabs and bars are hidden',
                        ),
                ),
                value: s.rankingEnabled,
                onChanged: (v) => s.setRanking(enabled: v),
              ),
              if (s.rankingEnabled) ...[
                const SizedBox(height: 4),
                _SyncedTextField(
                  value: s.runnerName,
                  labelText: tx('Twoja nazwa w rankingu', 'Runner nickname'),
                  hintText: tx('Ty', 'You'),
                  onChanged: (v) => s.setRanking(name: v.trim()),
                ),
                const SizedBox(height: 4),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    tx(
                      'Dodaj moje duchy (rekord PR, ostatni bieg)',
                      'Include my ghosts (PR, last run)',
                    ),
                  ),
                  value: s.rankingIncludeGhosts,
                  onChanged: (v) => s.setRanking(includeGhosts: v),
                ),
                _Row(
                  tx('Liczba biegaczy', 'Pack size'),
                  SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 10, label: Text('10')),
                      ButtonSegment(value: 20, label: Text('20')),
                      ButtonSegment(value: 40, label: Text('40')),
                    ],
                    selected: {
                      [10, 20, 40].contains(s.racePackSize)
                          ? s.racePackSize
                          : 20,
                    },
                    onSelectionChanged: (v) => s.setRanking(packSize: v.first),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final d in RaceDifficulty.values)
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(raceDifficultyLabel(d)),
                        selected: s.raceDifficulty == d,
                        onSelected: (_) => s.setRanking(difficulty: d),
                      ),
                  ],
                ),
              ],
            ],
          ),
          _Section(tx('Cele', 'Goals'), [
            _Row(
              tx('Cel tygodniowy', 'Weekly goal'),
              AdjustControl(
                compact: true,
                label: 'km',
                value: s.weeklyGoalKm.toStringAsFixed(0),
                onMinus: () =>
                    s.update(weekly: (s.weeklyGoalKm - 1).clamp(1, 300)),
                onPlus: () =>
                    s.update(weekly: (s.weeklyGoalKm + 1).clamp(1, 300)),
              ),
            ),
            _Row(
              tx('Cel kroków', 'Step goal'),
              AdjustControl(
                compact: true,
                label: tx('kroki', 'steps'),
                value: '${(s.stepGoal / 1000).toStringAsFixed(0)}k',
                onMinus: () => s.setStepGoal(s.stepGoal - 1000),
                onPlus: () => s.setStepGoal(s.stepGoal + 1000),
              ),
            ),
          ]),
          _Section(tx('Bezpieczeństwo i sterowanie', 'Safety & control'), [
            _Row(
              tx('Limit prędkości', 'Speed limit'),
              AdjustControl(
                compact: true,
                label: 'km/h',
                value: s.speedLimit.toStringAsFixed(0),
                onMinus: () => s.update(limit: (s.speedLimit - 1).clamp(3, 25)),
                onPlus: () => s.update(limit: (s.speedLimit + 1).clamp(3, 25)),
              ),
            ),
            _Row(
              tx('Skok prędkości (+/-)', 'Speed step (+/-)'),
              SegmentedButton<double>(
                segments: const [
                  ButtonSegment(value: 0.1, label: Text('0.1')),
                  ButtonSegment(value: 0.5, label: Text('0.5')),
                  ButtonSegment(value: 1.0, label: Text('1.0')),
                ],
                selected: {s.speedStep},
                onSelectionChanged: (v) => s.update(step: v.first),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tx('Płynne przyspieszanie', 'Smooth speed ramping')),
              subtitle: Text(
                tx(
                  'Stopniowo zwiększa i zmniejsza prędkość zamiast nagłych skoków',
                  'Gradually ramps speed up and down instead of sudden jumps',
                ),
              ),
              value: s.smoothSpeedRamp,
              onChanged: s.setSmoothSpeedRamp,
            ),
            SwitchListTile(
              title: Text(
                tx(
                  'Przekraczaj maks. prędkość bieżni',
                  'Allow exceeding treadmill max speed',
                ),
              ),
              subtitle: Text(
                tx(
                  'Pozwala wysyłać prędkość powyżej limitu zgłoszonego przez bieżnię (do limitu prędkości w ustawieniach)',
                  'Allows sending speed above the treadmill reported max (up to your speed limit)',
                ),
              ),
              value: s.allowOverMaxSpeed,
              onChanged: s.setAllowOverMaxSpeed,
            ),
            const Divider(height: 16),
            Builder(
              builder: (_) {
                final pct = (s.speedCalibration - 1.0) * 100;
                final sign = pct >= 0 ? '+' : '';
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tx(
                              'Kalibracja pasa bieżni',
                              'Treadmill belt calibration',
                            ),
                          ),
                        ),
                        Text(
                          '${s.speedCalibration.toStringAsFixed(2)}x ($sign${pct.toStringAsFixed(1)}%)',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: cs.primary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tx(
                        'Korekta dotyczy odczytu prędkości i dystansu; prędkość docelowa jest przeliczana odwrotnie przy wysyłaniu do bieżni.',
                        'Corrects reported speed and distance; target speed is inversely scaled when sent to the treadmill.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    Slider(
                      min: 0.80,
                      max: 1.20,
                      divisions: 80,
                      value: s.speedCalibration.clamp(0.80, 1.20),
                      onChanged: s.setSpeedCalibration,
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => s.setSpeedCalibration(1.00),
                          child: const Text('1.00x'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: () => s.setSpeedCalibration(
                            defaultTreadmillSpeedCalibration,
                          ),
                          child: Text(
                            '${defaultTreadmillSpeedCalibration.toStringAsFixed(4)}x (+6%)',
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ]),
          const _GitHubSyncSection(),
          _Section(tx('Generator i trener AI', 'AI Generator & Coach'), [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'gemini', label: Text('Google Gemini')),
                ButtonSegment(value: 'openai', label: Text('OpenAI / Inne')),
              ],
              selected: {s.aiProvider},
              onSelectionChanged: (v) => s.setAi(provider: v.first),
            ),
            const SizedBox(height: 10),
            _SyncedTextField(
              value: s.aiApiKey,
              obscureText: true,
              labelText: tx('Klucz API', 'API Key'),
              hintText: s.aiProvider == 'gemini' ? 'AIza...' : 'sk-...',
              onChanged: (v) => s.setAi(apiKey: v.trim()),
            ),
            const SizedBox(height: 8),
            _SyncedTextField(
              value: s.aiModel,
              labelText: tx('Model (opcjonalnie)', 'Model (optional)'),
              hintText: s.aiProvider == 'gemini'
                  ? kDefaultGeminiModel
                  : 'gpt-4o-mini',
              onChanged: (v) => s.setAi(model: v.trim()),
            ),
            if (s.aiProvider == 'gemini') ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  for (final m in kSuggestedGeminiModels)
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(m),
                      onPressed: () => s.setAi(model: m),
                    ),
                ],
              ),
            ] else ...[
              const SizedBox(height: 8),
              _SyncedTextField(
                value: s.aiBaseUrl,
                labelText: tx(
                  'Adres API (opcjonalnie, np. OpenRouter/Groq)',
                  'Base URL (optional, e.g. OpenRouter/Groq)',
                ),
                hintText: 'https://api.openai.com/v1',
                onChanged: (v) => s.setAi(baseUrl: v.trim()),
              ),
            ],
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                tx(
                  'TFLite Coach (lokalna sieć neuronowa)',
                  'TFLite Coach (local neural net)',
                ),
              ),
              subtitle: Text(
                tx(
                  'Używaj wbudowanej sieci TFLite zamiast sztywnych reguł (wymaga coach_model.tflite)',
                  'Use built-in TFLite network instead of hard rules (requires coach_model.tflite)',
                ),
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
              value: s.useTfLiteCoach,
              onChanged: (v) => s.setTfLiteCoach(v),
            ),
            const SizedBox(height: 6),
            Text(
              tx(
                'Klucz zapisywany jest wyłącznie na tym urządzeniu (oraz w ręcznej kopii zapasowej .json). Darmowy klucz wygenerujesz w Google AI Studio (aistudio.google.com).',
                'Your key stays only on this device (and in manual .json backups). Free keys are available at Google AI Studio (aistudio.google.com).',
              ),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          ]),
          _Section(tx('Czujnik tętna', 'Heart-rate sensor'), [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                tx(
                  'Pokaż czujnik tętna i strefy pulsu',
                  'Show heart-rate sensor & zones',
                ),
              ),
              subtitle: Text(
                tx(
                  'Wyłącz, jeśli biegasz bez pasa lub zegarka z nadawaniem tętna BLE',
                  'Turn off if you run without a Bluetooth heart-rate strap',
                ),
              ),
              value: s.showHeartRate,
              onChanged: s.setShowHeartRate,
            ),
            if (s.showHeartRate)
              for (var z = 1; z <= 5; z++)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    radius: 8,
                    backgroundColor: zoneColors[z],
                  ),
                  title: Text(
                    tx(
                      'Strefa $z · ${zoneNames[z]}',
                      'Zone $z · ${zoneNames[z]}',
                    ),
                  ),
                  trailing: Text(
                    z == 1
                        ? '<${(s.maxHr * 0.6).round()} bpm'
                        : z == 5
                        ? '≥${(s.maxHr * 0.9).round()} bpm'
                        : '${(s.maxHr * (0.4 + z * 0.1)).round()}–${(s.maxHr * (0.5 + z * 0.1)).round()} bpm',
                  ),
                ),
          ]),
          _Section(tx('Ręczne nachylenie', 'Manual incline'), [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                tx(
                  'Moja bieżnia ma ręczne nachylenie',
                  'My treadmill has manual incline',
                ),
              ),
              subtitle: Text(
                tx(
                  'Włącz, jeśli nachylenie ustawia się nóżkami z przodu (bieżnie bez silnika nachylenia)',
                  'Turn on if incline is set by raising the front feet (treadmills without motorized incline)',
                ),
              ),
              value: s.manualInclineEnabled,
              onChanged: (v) => s.setManualIncline(enabled: v),
            ),
            if (s.manualInclineEnabled) ...[
              _Row(
                tx('Nachylenie', 'Incline'),
                AdjustControl(
                  compact: true,
                  label: '%',
                  value: s.manualInclinePct.toStringAsFixed(1),
                  onMinus: () => s.setManualIncline(
                    pct: (s.manualInclinePct - 0.5).clamp(0.5, 15),
                  ),
                  onPlus: () => s.setManualIncline(
                    pct: (s.manualInclinePct + 0.5).clamp(0.5, 15),
                  ),
                ),
              ),
              Text(
                tx(
                  'Jak zmierzyć: przy rozłożonych nóżkach odejmij wysokość tyłu od wysokości przodu, '
                      'podziel przez długość bieżni i pomnóż przez 100. Przykład: 5 cm różnicy, '
                      '100 cm długości → 5 / 100 × 100 = 5%.',
                  'To measure: with the feet attached, subtract the rear end height from the '
                      'front end height, divide by the treadmill length and multiply by 100. '
                      'Example: 5 cm difference, 100 cm length → 5 / 100 × 100 = 5%.',
                ),
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ],
          ]),
          _Section(tx('Moje dane', 'My data'), [
            ListTile(
              contentPadding: EdgeInsets.zero,
              enabled: !workoutActive,
              leading: const Icon(Icons.swap_horiz),
              title: Text(
                tx('Import / kopia zapasowa danych', 'Import / back up data'),
              ),
              subtitle: Text(
                workoutActive
                    ? tx(
                        'Niedostępne podczas treningu',
                        'Unavailable during a workout',
                      )
                    : tx(
                        'Strava, Apple Health, TCX, GPX, CSV · kopia / przywracanie',
                        'Strava, Apple Health, TCX, GPX, CSV · back up / restore',
                      ),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: workoutActive
                  ? null
                  : () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const ImportScreen()),
                    ),
            ),
          ]),
          _Section(tx('Bieżnie FitShow', 'FitShow treadmills'), [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                tx('Prędkość bieżni w milach', 'Treadmill speed in miles'),
              ),
              subtitle: Text(
                tx(
                  'Włącz, jeśli prędkość w aplikacji różni się od wyświetlacza bieżni 1,6x',
                  'Turn on if the app speed differs from the treadmill display by 1.6x',
                ),
              ),
              value: s.fitshowMiles,
              onChanged: (v) => s.setFitShow(miles: v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                tx('Preferuj protokół FitShow', 'Prefer FitShow protocol'),
              ),
              subtitle: Text(
                tx(
                  'Użyj FitShow, jeśli bieżnia obsługuje jednocześnie FTMS i FitShow',
                  'Use FitShow if the treadmill supports both FTMS and FitShow',
                ),
              ),
              value: s.preferFitShow,
              onChanged: (v) => s.setFitShow(prefer: v),
            ),
          ]),
          _Section(tx('Diagnostyka', 'Diagnostics'), [
            const _BleTraceSection(),
            const Divider(height: 24),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.bug_report_outlined),
              title: Text(tx('Logi debugowania', 'Debug logs')),
              subtitle: Text(
                AppLogger.instance.logFilePath,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              trailing: const Icon(Icons.open_in_new),
              onTap: () => _showDebugLogDialog(context),
            ),
          ]),
          _Section(tx('O aplikacji', 'About'), [
            Text(
              tx(
                'StrideFree – otwarta, darmowa aplikacja do obsługi bieżni Bluetooth FTMS i FitShow. '
                    'Bez subskrypcji, bez reklam i bez zablokowanych funkcji. Twoje dane są zapisywane wyłącznie na tym urządzeniu.',
                'StrideFree – an open, free controller app for Bluetooth FTMS and FitShow treadmills. '
                    'No subscription, no ads, no locked features. Your data is stored only on this device.',
              ),
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ]),
        ],
      ),
    );
  }

  Future<void> _showDebugLogDialog(BuildContext context) async {
    final content = ValueNotifier<String>(await AppLogger.instance.readAll());
    if (!context.mounted) {
      content.dispose();
      return;
    }
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tx('Logi debugowania', 'Debug logs')),
          content: SizedBox(
            width: double.maxFinite,
            height: 360,
            child: SingleChildScrollView(
              reverse: true,
              child: ValueListenableBuilder<String>(
                valueListenable: content,
                builder: (context, value, _) => SelectableText(
                  value.isEmpty ? tx('(brak logów)', '(no logs yet)') : value,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await AppLogger.instance.clear();
                content.value = '';
              },
              child: Text(tx('Wyczyść', 'Clear')),
            ),
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: content.value));
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    SnackBar(
                      content: Text(tx('Skopiowano logi', 'Logs copied')),
                    ),
                  );
                }
              },
              child: Text(tx('Kopiuj', 'Copy')),
            ),
            FilledButton.tonal(
              onPressed: () async {
                await FilePicker.saveFile(
                  dialogTitle: tx('Zapisz logi', 'Save logs'),
                  fileName: 'stridefree_debug.log',
                  bytes: utf8.encode(content.value),
                );
              },
              child: Text(tx('Zapisz plik', 'Save file')),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tx('Zamknij', 'Close')),
            ),
          ],
        ),
      );
    } finally {
      content.dispose();
    }
  }
}

class _BleTraceSection extends StatefulWidget {
  const _BleTraceSection();

  @override
  State<_BleTraceSection> createState() => _BleTraceSectionState();
}

class _BleTraceSectionState extends State<_BleTraceSection> {
  bool _busy = false;
  String? _path;
  int _size = 0;

  @override
  void initState() {
    super.initState();
    BleTrace.instance.revision.addListener(_refreshSoon);
    _refresh();
  }

  @override
  void dispose() {
    BleTrace.instance.revision.removeListener(_refreshSoon);
    super.dispose();
  }

  void _refreshSoon() {
    if (mounted) _refresh();
  }

  Future<void> _refresh() async {
    final file = await BleTrace.instance.latestFile();
    final size = file == null ? 0 : await file.length();
    if (!mounted) return;
    setState(() {
      _path = file?.path ?? BleTrace.instance.currentPath;
      _size = size;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
      await _refresh();
    }
  }

  String get _sizeLabel {
    if (_size < 1024) return '$_size B';
    if (_size < 1024 * 1024) return '${(_size / 1024).toStringAsFixed(1)} KB';
    return '${(_size / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final trace = BleTrace.instance;
    final messenger = ScaffoldMessenger.of(context);
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            tx(
              'Logowanie BLE bieżni (diagnostyka)',
              'Treadmill BLE trace (diagnostics)',
            ),
          ),
          subtitle: Text(
            trace.sessionActive
                ? tx(
                    'Aktywne od startu aplikacji. Zapisuje surowe pakiety FTMS/FitShow i znaczniki treningu.',
                    'Active since app start. Records raw FTMS/FitShow packets and workout markers.',
                  )
                : tx(
                    'Wyłączone. Włącz przed połączeniem z bieżnią.',
                    'Off. Turn on before connecting to the treadmill.',
                  ),
          ),
          value: trace.enabled && trace.sessionActive,
          onChanged: _busy
              ? null
              : (value) => _run(() => trace.setEnabled(value)),
        ),
        Text(
          _path ?? tx('Brak pliku logu', 'No log file yet'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 4),
        Text(
          '${tx('Rozmiar', 'Size')}: $_sizeLabel · '
          '${tx('w kolejce', 'queued')}: ${trace.queuedLines}'
          '${trace.lastError == null ? '' : '\n${tx('Błąd zapisu', 'Write error')}: ${trace.lastError}'}',
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      if (trace.sessionActive) {
                        await trace.stopSession(reason: 'settings_stop');
                      }
                      await trace.startSession(reason: 'settings_new_session');
                    }),
              icon: const Icon(Icons.fiber_manual_record),
              label: Text(tx('Nowa sesja logu', 'New log session')),
            ),
            FilledButton.tonalIcon(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      await trace.flush();
                      final file = await trace.latestFile();
                      if (file == null || !mounted) return;
                      final bytes = await file.readAsBytes();
                      final name = file.uri.pathSegments.last;
                      await FilePicker.saveFile(
                        dialogTitle: tx('Zapisz log BLE', 'Save BLE trace'),
                        fileName: name,
                        bytes: bytes,
                      );
                    }),
              icon: const Icon(Icons.save_alt),
              label: Text(tx('Eksportuj ostatni log', 'Export latest log')),
            ),
            OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      BleTrace.marker('manual_marker_from_settings');
                      await trace.flush();
                      if (!mounted) return;
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            tx(
                              'Dodano znacznik do logu BLE',
                              'Marker added to BLE trace',
                            ),
                          ),
                        ),
                      );
                    }),
              icon: const Icon(Icons.bookmark_add_outlined),
              label: Text(tx('Dodaj znacznik', 'Add marker')),
            ),
            OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      final deleted = await trace.clearOldLogs();
                      if (!mounted) return;
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            tx(
                              'Usunięto starych logów: $deleted',
                              'Deleted old logs: $deleted',
                            ),
                          ),
                        ),
                      );
                    }),
              icon: const Icon(Icons.delete_sweep_outlined),
              label: Text(tx('Wyczyść stare logi', 'Clear old logs')),
            ),
          ],
        ),
      ],
    );
  }
}

class _SyncedTextField extends StatefulWidget {
  final String value;
  final String labelText;
  final String hintText;
  final bool obscureText;
  final ValueChanged<String> onChanged;

  const _SyncedTextField({
    required this.value,
    required this.labelText,
    required this.hintText,
    this.obscureText = false,
    required this.onChanged,
  });

  @override
  State<_SyncedTextField> createState() => _SyncedTextFieldState();
}

class _SyncedTextFieldState extends State<_SyncedTextField> {
  late final TextEditingController _ctrl;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.value);
  }

  @override
  void didUpdateWidget(covariant _SyncedTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _ctrl.text && !_focus.hasFocus) {
      _ctrl.text = widget.value;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _ctrl,
      focusNode: _focus,
      obscureText: widget.obscureText,
      decoration: InputDecoration(
        labelText: widget.labelText,
        hintText: widget.hintText,
        border: const OutlineInputBorder(),
      ),
      onChanged: widget.onChanged,
    );
  }
}

class _GitHubSyncSection extends StatefulWidget {
  const _GitHubSyncSection();

  @override
  State<_GitHubSyncSection> createState() => _GitHubSyncSectionState();
}

class _GitHubSyncSectionState extends State<_GitHubSyncSection> {
  final ValueNotifier<bool> _busy = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _busy.dispose();
    super.dispose();
  }

  Future<void> _sync({required bool push}) async {
    final s = context.read<SettingsStore>();
    final h = context.read<HistoryStore>();
    final p = context.read<ProgramStore>();
    _busy.value = true;
    try {
      final res = await runCloudSync(s, h, p, push: push);
      if (!mounted) return;
      final kb = (res.compressedBytes / 1024).toStringAsFixed(1);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            push
                ? tx(
                    'Zsynchronizowano! Pobrano: ${res.pulledSessions}, wysłano: ${res.pushedSessions} ($kb KB).',
                    'Synced! Pulled: ${res.pulledSessions}, pushed: ${res.pushedSessions} ($kb KB).',
                  )
                : tx(
                    'Pobrano z chmury: ${res.pulledSessions} treningów.',
                    'Pulled from cloud: ${res.pulledSessions} workouts.',
                  ),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) _busy.value = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    context.select<SettingsStore, int>((store) => store.revision);
    final workoutActive = context.select<WorkoutController, bool>(
      (w) => w.active,
    );
    final s = context.read<SettingsStore>();
    final cs = Theme.of(context).colorScheme;
    return _Section(tx('Chmura GitHub (kopia .gz)', 'GitHub Cloud (.gz sync)'), [
      _SyncedTextField(
        value: s.ghRepo,
        labelText: tx('Prywatne repozytorium', 'Private repository'),
        hintText: 'Karou69/stridefree-dane',
        onChanged: (v) => s.setGitHub(repo: v.trim()),
      ),
      const SizedBox(height: 8),
      _SyncedTextField(
        value: s.ghToken,
        obscureText: true,
        labelText: tx('GitHub Token (PAT)', 'GitHub Token (PAT)'),
        hintText: 'github_pat_...',
        onChanged: (v) => s.setGitHub(token: v.trim()),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(
          tx('Auto-synchronizacja po treningu', 'Auto-sync after run'),
        ),
        value: s.ghAutoSync,
        onChanged: (v) => s.setGitHub(autoSync: v),
      ),
      ValueListenableBuilder<bool>(
        valueListenable: _busy,
        builder: (context, busy, _) => Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                icon: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.cloud_sync),
                label: Text(tx('Synchronizuj', 'Sync now')),
                onPressed: busy || workoutActive
                    ? null
                    : () => _sync(push: true),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.cloud_download),
              label: Text(tx('Pobierz', 'Pull')),
              onPressed: busy || workoutActive
                  ? null
                  : () => _sync(push: false),
            ),
          ],
        ),
      ),
      const SizedBox(height: 6),
      Text(
        tx(
          'Historia zapisuje się w skompresowanym pliku stridefree-history.json.gz (~85-90% mniejszy rozmiar).'
              '${s.ghLastSync.isNotEmpty ? '\nOstatnia synchronizacja: ${s.ghLastSync}' : ''}',
          'History is stored compressed in stridefree-history.json.gz (~85-90% smaller).'
              '${s.ghLastSync.isNotEmpty ? '\nLast sync: ${s.ghLastSync}' : ''}',
        ),
        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
      ),
    ]);
  }
}

class _Section extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _Section(this.title, this.children);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    ),
  );
}

class _Row extends StatelessWidget {
  final String label;
  final Widget child;
  const _Row(this.label, this.child);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        child,
      ],
    ),
  );
}
