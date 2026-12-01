// Profil i ustawienia.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../ai_generator.dart';
import '../l10n.dart';
import '../state.dart';
import '../widgets.dart';
import 'import.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(tx('Profil i ustawienia', 'Profile & Settings')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          _Section(tx('Język', 'Language'), [
            SegmentedButton<String>(
              segments: [
                ButtonSegment(
                  value: 'system',
                  label: Text(tx('Systemowy', 'System')),
                ),
                const ButtonSegment(value: 'pl', label: Text('Polski')),
                const ButtonSegment(value: 'en', label: Text('English')),
              ],
              selected: {s.language},
              onSelectionChanged: (v) => s.setLanguage(v.first),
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
              title: Text(
                tx('Płynne przyspieszanie', 'Smooth speed ramping'),
              ),
              subtitle: Text(
                tx(
                  'Stopniowo zwiększa i zmniejsza prędkość zamiast nagłych skoków',
                  'Gradually ramps speed up and down instead of sudden jumps',
                ),
              ),
              value: s.smoothSpeedRamp,
              onChanged: (v) => s.setNaturalSpeed(ramp: v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                tx('Naturalne wahania prędkości', 'Natural pace variations'),
              ),
              subtitle: Text(
                tx(
                  'Delikatne, losowe zmiany (±0,1–0,4 km/h) jak podczas biegu w terenie',
                  'Subtle random shifts (±0.1–0.4 km/h) to mimic outdoor running',
                ),
              ),
              value: s.naturalSpeedVariation,
              onChanged: (v) => s.setNaturalSpeed(variation: v),
            ),
          ]),
          const _GitHubSyncSection(),
          _Section(tx('Generator AI (treningi i analiza)', 'AI Generator'), [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'gemini', label: Text('Google Gemini')),
                ButtonSegment(value: 'openai', label: Text('OpenAI / Inne')),
              ],
              selected: {s.aiProvider},
              onSelectionChanged: (v) => s.setAi(provider: v.first),
            ),
            const SizedBox(height: 10),
            TextFormField(
              initialValue: s.aiApiKey,
              obscureText: true,
              decoration: InputDecoration(
                labelText: tx('Klucz API', 'API Key'),
                hintText: s.aiProvider == 'gemini' ? 'AIza...' : 'sk-...',
                border: const OutlineInputBorder(),
              ),
              onChanged: (v) => s.setAi(apiKey: v.trim()),
            ),
            const SizedBox(height: 8),
            TextFormField(
              initialValue: s.aiModel,
              decoration: InputDecoration(
                labelText: tx('Model (opcjonalnie)', 'Model (optional)'),
                hintText: s.aiProvider == 'gemini'
                    ? kDefaultGeminiModel
                    : 'gpt-4o-mini',
                border: const OutlineInputBorder(),
              ),
              onChanged: (v) => s.setAi(model: v.trim()),
            ),
            if (s.aiProvider != 'gemini') ...[
              const SizedBox(height: 8),
              TextFormField(
                initialValue: s.aiBaseUrl,
                decoration: InputDecoration(
                  labelText: tx(
                    'Adres API (opcjonalnie, np. OpenRouter/Groq)',
                    'Base URL (optional, e.g. OpenRouter/Groq)',
                  ),
                  hintText: 'https://api.openai.com/v1',
                  border: const OutlineInputBorder(),
                ),
                onChanged: (v) => s.setAi(baseUrl: v.trim()),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              tx(
                'Klucz zapisywany jest wyłącznie na tym urządzeniu. Darmowy klucz wygenerujesz w Google AI Studio (aistudio.google.com).',
                'Your key stays only on this device. Free keys are available at Google AI Studio (aistudio.google.com).',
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
                    '${(s.maxHr * (0.4 + z * 0.1)).round()}–${(s.maxHr * (0.5 + z * 0.1)).round()} bpm',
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
              leading: const Icon(Icons.swap_horiz),
              title: Text(
                tx('Import / kopia zapasowa danych', 'Import / back up data'),
              ),
              subtitle: Text(
                tx(
                  'Strava, Apple Health, TCX, GPX, CSV · kopia / przywracanie',
                  'Strava, Apple Health, TCX, GPX, CSV · back up / restore',
                ),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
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
}

class _GitHubSyncSection extends StatefulWidget {
  const _GitHubSyncSection();

  @override
  State<_GitHubSyncSection> createState() => _GitHubSyncSectionState();
}

class _GitHubSyncSectionState extends State<_GitHubSyncSection> {
  bool _busy = false;

  Future<void> _sync({required bool push}) async {
    final s = context.read<SettingsStore>();
    final h = context.read<HistoryStore>();
    final p = context.read<ProgramStore>();
    setState(() => _busy = true);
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
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final cs = Theme.of(context).colorScheme;
    return _Section(tx('Chmura GitHub (kopia .gz)', 'GitHub Cloud (.gz sync)'), [
      TextFormField(
        initialValue: s.ghRepo,
        decoration: InputDecoration(
          labelText: tx('Prywatne repozytorium', 'Private repository'),
          hintText: 'Karou69/stridefree-dane',
          border: const OutlineInputBorder(),
        ),
        onChanged: (v) => s.setGitHub(repo: v.trim()),
      ),
      const SizedBox(height: 8),
      TextFormField(
        initialValue: s.ghToken,
        obscureText: true,
        decoration: InputDecoration(
          labelText: tx('GitHub Token (PAT)', 'GitHub Token (PAT)'),
          hintText: 'github_pat_...',
          border: const OutlineInputBorder(),
        ),
        onChanged: (v) => s.setGitHub(token: v.trim()),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(tx('Auto-synchronizacja po treningu', 'Auto-sync after run')),
        value: s.ghAutoSync,
        onChanged: (v) => s.setGitHub(autoSync: v),
      ),
      Row(
        children: [
          Expanded(
            child: FilledButton.tonalIcon(
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_sync),
              label: Text(tx('Synchronizuj', 'Sync now')),
              onPressed: _busy ? null : () => _sync(push: true),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.cloud_download),
            label: Text(tx('Pobierz', 'Pull')),
            onPressed: _busy ? null : () => _sync(push: false),
          ),
        ],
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