// Programy treningowe: wbudowane, własne, edytor etapów i generator paczek AI.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../ai_generator.dart';
import '../l10n.dart';
import '../models.dart';
import '../state.dart';
import '../widgets.dart';
import 'workout.dart';

class ProgramsScreen extends StatelessWidget {
  const ProgramsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    context.select<ProgramStore, int>((store) => store.revision);
    final store = context.read<ProgramStore>();
    final builtIn = builtInPrograms;
    return Scaffold(
      appBar: AppBar(
        title: Text(tx('Programy', 'Programs')),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.auto_awesome),
            label: Text(tx('Paczka AI', 'AI Pack')),
            onPressed: () => _openAiPackGenerator(context),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: Text(tx('Nowy program', 'New program')),
        onPressed: () => _openEditor(context, null),
      ),
      body: CustomScrollView(
        slivers: [
          if (store.custom.isNotEmpty) ...[
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(
                child: _Header(tx('Moje programy', 'My programs')),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList.builder(
                itemCount: store.custom.length,
                itemBuilder: (_, i) => _ProgramCard(store.custom[i]),
              ),
            ),
          ],
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(
              child: _Header(tx('Wbudowane programy', 'Built-in programs')),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
            sliver: SliverList.builder(
              itemCount: builtIn.length,
              itemBuilder: (_, i) => _ProgramCard(builtIn[i]),
            ),
          ),
        ],
      ),
    );
  }
}

void _openAiPackGenerator(BuildContext context) {
  showModalBottomSheet(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _AiPackSheet(parentContext: context),
  );
}

class _AiPackSheet extends StatefulWidget {
  final BuildContext parentContext;
  const _AiPackSheet({required this.parentContext});

  @override
  State<_AiPackSheet> createState() => _AiPackSheetState();
}

class _AiPackSheetState extends State<_AiPackSheet> {
  final _promptCtrl = TextEditingController();
  late final TextEditingController _keyCtrl;
  int _count = 4;
  bool _busy = false;
  String? _error;
  List<WorkoutProgram>? _preview;
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);

  void _update(VoidCallback update) {
    update();
    _revision.value++;
  }

  @override
  void initState() {
    super.initState();
    _keyCtrl = TextEditingController(
      text: widget.parentContext.read<SettingsStore>().aiApiKey,
    );
  }

  @override
  void dispose() {
    _promptCtrl.dispose();
    _keyCtrl.dispose();
    _revision.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final settings = widget.parentContext.read<SettingsStore>();
    final history = widget.parentContext.read<HistoryStore>();
    final key = _keyCtrl.text.trim();
    if (key != settings.aiApiKey) {
      settings.setAi(apiKey: key);
    }
    _update(() {
      _busy = true;
      _error = null;
    });
    try {
      final ctx = buildCompactAiContext(
        history.sessions,
        weightKg: settings.weightKg,
        heightCm: settings.heightCm,
        age: settings.age,
        speedLimit: settings.speedLimit,
        manualInclineEnabled: settings.manualInclineEnabled,
        manualInclinePct: settings.manualInclinePct,
        streakDays: history.streakDays,
      );
      final list = await generateWorkoutPack(
        provider: settings.aiProvider,
        apiKey: key,
        model: settings.aiModel,
        baseUrl: settings.aiBaseUrl,
        prompt: _promptCtrl.text,
        count: _count,
        speedLimit: settings.speedLimit,
        manualIncline: settings.manualInclineEnabled,
        manualInclinePct: settings.manualInclinePct,
        compactHistoryContext: ctx,
      );
      if (!mounted) return;
      _update(() {
        _preview = list;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      _update(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _busy = false;
      });
    }
  }

  void _savePack() {
    final list = _preview;
    if (list == null || list.isEmpty) return;
    final added = widget.parentContext.read<ProgramStore>().importMany(list);
    Navigator.pop(context);
    ScaffoldMessenger.of(widget.parentContext).showSnackBar(
      SnackBar(
        content: Text(
          tx(
            'Dodano paczkę: $added ${plPlural(added, 'trening', 'treningi', 'treningów')}!',
            'Added workout pack: $added workouts!',
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: _revision,
    builder: (context, _, _) => _buildSheet(context),
  );

  Widget _buildSheet(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    widget.parentContext.select<SettingsStore, int>(
      (settings) => settings.revision,
    );
    final settings = widget.parentContext.read<SettingsStore>();
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.auto_awesome, color: cs.primary),
                  const SizedBox(width: 8),
                  Text(
                    tx('Generator paczek AI', 'AI Workout Pack Generator'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                tx(
                  'Limit: ${settings.speedLimit.toStringAsFixed(0)} km/h · AI uwzględni Twoją historię i parametry profilu'
                      '${settings.manualInclineEnabled ? ' · stałe nachylenie ${settings.manualInclinePct.toStringAsFixed(1)}%' : ''}',
                  'Limit: ${settings.speedLimit.toStringAsFixed(0)} km/h · AI uses your compact history & profile'
                      '${settings.manualInclineEnabled ? ' · fixed incline ${settings.manualInclinePct.toStringAsFixed(1)}%' : ''}',
                ),
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              if (settings.aiApiKey.trim().isEmpty ||
                  _keyCtrl.text.isEmpty) ...[
                TextField(
                  controller: _keyCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: tx(
                      'Klucz API (${settings.aiProvider == 'gemini' ? 'Google AI Studio' : 'OpenAI'})',
                      'API Key (${settings.aiProvider == 'gemini' ? 'Google AI Studio' : 'OpenAI'})',
                    ),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              TextField(
                controller: _promptCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: tx('Cel paczki treningów', 'Pack goal'),
                  hintText: tx(
                    'np. 4 treningi na poprawę kondycji, od 25 do 40 min, z łagodnymi skosami',
                    'e.g. 4 endurance workouts, 25–40 min, with gradual speed ramps',
                  ),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(tx('Liczba treningów:', 'Workouts:')),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SegmentedButton<int>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 3, label: Text('3')),
                        ButtonSegment(value: 4, label: Text('4')),
                        ButtonSegment(value: 6, label: Text('6')),
                      ],
                      selected: {_count},
                      onSelectionChanged: (v) =>
                          _update(() => _count = v.first),
                    ),
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(color: cs.error, fontSize: 12.5),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton.icon(
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.bolt),
                label: Text(
                  _busy
                      ? tx('Generowanie…', 'Generating…')
                      : (_preview == null
                            ? tx('Wygeneruj paczkę', 'Generate pack')
                            : tx('Wygeneruj ponownie', 'Regenerate')),
                ),
                onPressed: _busy ? null : _generate,
              ),
              if (_preview != null) ...[
                const SizedBox(height: 12),
                for (final p in _preview!)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  p.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              Text(
                                '${(p.totalSec / 60).round()} min · ~${p.estimatedKm.toStringAsFixed(1)} km',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                          if (p.description.isNotEmpty)
                            Text(
                              p.description,
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          const SizedBox(height: 6),
                          ProgramChart(program: p, height: 32),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  icon: const Icon(Icons.check),
                  label: Text(
                    tx(
                      'Dodaj całą paczkę (${_preview!.length})',
                      'Add entire pack (${_preview!.length})',
                    ),
                  ),
                  onPressed: _savePack,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String text;
  const _Header(this.text);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

class _ProgramCard extends StatelessWidget {
  final WorkoutProgram p;
  const _ProgramCard(this.p);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showDetail(context, p),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      p.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  Text(
                    '${(p.totalSec / 60).round()} min · ~${p.estimatedKm.toStringAsFixed(1)} km',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
              if (p.description.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  p.description,
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: 12),
              ProgramChart(program: p, height: 40),
            ],
          ),
        ),
      ),
    );
  }
}

void _showDetail(BuildContext context, WorkoutProgram p) {
  showModalBottomSheet(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _ProgramDetailSheet(p: p, parentContext: context),
  );
}

class _ProgramDetailSheet extends StatefulWidget {
  final WorkoutProgram p;
  final BuildContext parentContext;
  const _ProgramDetailSheet({required this.p, required this.parentContext});

  @override
  State<_ProgramDetailSheet> createState() => _ProgramDetailSheetState();
}

class _ProgramDetailSheetState extends State<_ProgramDetailSheet> {
  int? _selectedIdx;
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);

  void _update(VoidCallback update) {
    update();
    _revision.value++;
  }

  @override
  void dispose() {
    _revision.dispose();
    super.dispose();
  }

  void _pickSegment(double dx, double width) {
    final total = widget.p.totalSec;
    if (total <= 0 || width <= 0) return;
    final targetSec = (dx / width).clamp(0.0, 0.9999) * total;
    var acc = 0;
    for (var i = 0; i < widget.p.segments.length; i++) {
      acc += widget.p.segments[i].durationSec;
      if (targetSec < acc) {
        if (_selectedIdx != i) {
          HapticFeedback.selectionClick();
          _update(() => _selectedIdx = i);
        }
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: _revision,
    builder: (context, _, _) => _buildDetail(context),
  );

  Widget _buildDetail(BuildContext context) {
    final p = widget.p;
    final cs = Theme.of(context).colorScheme;
    final sel = (_selectedIdx != null && _selectedIdx! < p.segments.length)
        ? p.segments[_selectedIdx!]
        : null;
    final selPace = (sel != null && sel.speed >= 0.5)
        ? fmtPace(60 / sel.speed)
        : null;
    final speedLabel = sel == null
        ? ''
        : (sel.endSpeed != null && sel.endSpeed != sel.speed)
        ? '${sel.speed.toStringAsFixed(1)} → ${sel.endSpeed!.toStringAsFixed(1)} km/h'
        : '${sel.speed.toStringAsFixed(1)} km/h ($selPace/km)';

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(p.name, style: Theme.of(context).textTheme.headlineSmall),
            if (p.description.isNotEmpty)
              Text(p.description, style: TextStyle(color: cs.onSurfaceVariant)),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: sel != null
                    ? cs.primaryContainer
                    : cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                sel != null
                    ? tx(
                        'Etap ${_selectedIdx! + 1}/${p.segments.length} · ${fmtDuration(sel.durationSec)} · $speedLabel${sel.incline > 0 ? ' · ${sel.incline.toStringAsFixed(0)}%' : ''}',
                        'Segment ${_selectedIdx! + 1}/${p.segments.length} · ${fmtDuration(sel.durationSec)} · $speedLabel${sel.incline > 0 ? ' · ${sel.incline.toStringAsFixed(0)}%' : ''}',
                      )
                    : tx(
                        'Dotknij lub przesuń po wykresie, aby sprawdzić prędkość i tempo',
                        'Touch or slide on chart to inspect speed & pace',
                      ),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: sel != null ? FontWeight.w700 : FontWeight.w400,
                  color: sel != null
                      ? cs.onPrimaryContainer
                      : cs.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, constraints) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) =>
                    _pickSegment(d.localPosition.dx, constraints.maxWidth),
                onHorizontalDragUpdate: (d) =>
                    _pickSegment(d.localPosition.dx, constraints.maxWidth),
                child: ProgramChart(
                  program: p,
                  selectedIndex: _selectedIdx,
                  height: 90,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                Chip(
                  avatar: const Icon(Icons.timer, size: 16),
                  label: Text('${(p.totalSec / 60).round()} min'),
                ),
                Chip(
                  avatar: const Icon(Icons.straighten, size: 16),
                  label: Text('~${p.estimatedKm.toStringAsFixed(1)} km'),
                ),
                Chip(
                  avatar: const Icon(Icons.bolt, size: 16),
                  label: Text(
                    tx(
                      'maks. ${p.maxSpeed.toStringAsFixed(1)} km/h',
                      'max ${p.maxSpeed.toStringAsFixed(1)} km/h',
                    ),
                  ),
                ),
                Chip(
                  avatar: const Icon(Icons.view_week, size: 16),
                  label: Text(
                    isEn
                        ? '${p.segments.length} ${p.segments.length == 1 ? 'segment' : 'segments'}'
                        : '${p.segments.length} ${plPlural(p.segments.length, 'etap', 'etapy', 'etapów')}',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Icons.play_arrow_rounded),
              label: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(tx('Uruchom program', 'Start program')),
              ),
              onPressed: () {
                Navigator.pop(context);
                startWorkout(widget.parentContext, program: p);
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: Icon(p.builtIn ? Icons.copy : Icons.edit),
                    label: Text(
                      p.builtIn
                          ? tx('Kopiuj i edytuj', 'Copy & edit')
                          : tx('Edytuj', 'Edit'),
                    ),
                    onPressed: () {
                      Navigator.pop(context);
                      _openEditor(widget.parentContext, p);
                    },
                  ),
                ),
                if (!p.builtIn) ...[
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () {
                      widget.parentContext.read<ProgramStore>().remove(p.id);
                      Navigator.pop(context);
                    },
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

void _openEditor(BuildContext context, WorkoutProgram? source) {
  final WorkoutProgram draft;
  if (source == null) {
    draft = WorkoutProgram(
      id: 'c_${DateTime.now().microsecondsSinceEpoch}',
      name: tx('Nowy program', 'New program'),
      segments: [
        Segment(durationSec: 300, speed: 4.0, endSpeed: 6.0),
        Segment(durationSec: 600, speed: 8.0),
        Segment(durationSec: 300, speed: 6.0, endSpeed: 3.5),
      ],
    );
  } else {
    final sourceSegments = source.segments;
    final segmentCount = sourceSegments.length;
    final copiedSegments = <Segment>[];
    for (int i = 0; i < segmentCount; ++i) {
      copiedSegments.add(sourceSegments[i].copy());
    }
    draft = WorkoutProgram(
      id: source.builtIn
          ? 'c_${DateTime.now().microsecondsSinceEpoch}'
          : source.id,
      name: source.builtIn
          ? tx('${source.name} (kopia)', '${source.name} (copy)')
          : source.name,
      description: source.description,
      segments: copiedSegments,
    );
  }
  Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => ProgramEditor(draft: draft)),
  );
}

class ProgramEditor extends StatefulWidget {
  final WorkoutProgram draft;
  const ProgramEditor({super.key, required this.draft});

  @override
  State<ProgramEditor> createState() => _ProgramEditorState();
}

class _ProgramEditorState extends State<ProgramEditor> {
  late final TextEditingController name = TextEditingController(
    text: widget.draft.name,
  );
  late final TextEditingController desc = TextEditingController(
    text: widget.draft.description,
  );
  WorkoutProgram get p => widget.draft;
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);

  void _update(VoidCallback update) {
    update();
    _revision.value++;
  }

  static const _quickSpeeds = [4.0, 6.0, 8.0, 10.0, 12.0];

  @override
  void dispose() {
    name.dispose();
    desc.dispose();
    _revision.dispose();
    super.dispose();
  }

  void _save() {
    p.name = name.text.trim().isEmpty
        ? tx('Mój program', 'My program')
        : name.text.trim();
    p.description = desc.text.trim();
    context.read<ProgramStore>().upsert(p);
    Navigator.pop(context);
  }

  void _addIntervals() async {
    final res = await showDialog<(int, int, double, int, double)>(
      context: context,
      builder: (_) => const _IntervalDialog(),
    );
    if (!mounted || res == null) return;
    final (reps, fastSec, fast, slowSec, slow) = res;
    _update(() {
      for (var i = 0; i < reps; i++) {
        p.segments.add(Segment(durationSec: fastSec, speed: fast));
        p.segments.add(Segment(durationSec: slowSec, speed: slow));
      }
    });
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: _revision,
    builder: (context, _, _) => _buildEditor(context),
  );

  Widget _buildEditor(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(tx('Edytuj program', 'Edit program')),
        actions: [
          TextButton(onPressed: _save, child: Text(tx('Zapisz', 'Save'))),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          TextField(
            controller: name,
            decoration: InputDecoration(labelText: tx('Nazwa', 'Name')),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: desc,
            decoration: InputDecoration(labelText: tx('Opis', 'Description')),
          ),
          const SizedBox(height: 16),
          ProgramChart(program: p, height: 70),
          const SizedBox(height: 4),
          Text(
            tx(
              'Łącznie ${fmtDuration(p.totalSec)} · ~${p.estimatedKm.toStringAsFixed(2)} km',
              'Total ${fmtDuration(p.totalSec)} · ~${p.estimatedKm.toStringAsFixed(2)} km',
            ),
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < p.segments.length; i++)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Text(
                          tx('Etap ${i + 1}', 'Segment ${i + 1}'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(width: 8),
                        FilterChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(tx('Skos', 'Ramp')),
                          selected: p.segments[i].endSpeed != null,
                          onSelected: (v) => _update(() {
                            p.segments[i].endSpeed = v
                                ? (p.segments[i].speed + 2.0).clamp(1.0, 25.0)
                                : null;
                          }),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: tx('Duplikuj', 'Duplicate'),
                          icon: const Icon(Icons.copy, size: 20),
                          onPressed: () => _update(
                            () =>
                                p.segments.insert(i + 1, p.segments[i].copy()),
                          ),
                        ),
                        IconButton(
                          tooltip: tx('Usuń', 'Delete'),
                          icon: const Icon(Icons.delete_outline, size: 20),
                          onPressed: p.segments.length > 1
                              ? () => _update(() => p.segments.removeAt(i))
                              : null,
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        AdjustControl(
                          compact: true,
                          label: tx('czas', 'time'),
                          value: fmtDuration(p.segments[i].durationSec),
                          onMinus: () => _update(() {
                            final s = p.segments[i];
                            s.durationSec =
                                (s.durationSec -
                                        (s.durationSec > 120 ? 60 : 15))
                                    .clamp(15, 7200);
                          }),
                          onPlus: () => _update(() {
                            final s = p.segments[i];
                            s.durationSec =
                                (s.durationSec +
                                        (s.durationSec >= 120 ? 60 : 15))
                                    .clamp(15, 7200);
                          }),
                        ),
                        AdjustControl(
                          compact: true,
                          label: p.segments[i].endSpeed != null
                              ? tx('start km/h', 'start km/h')
                              : 'km/h',
                          value: p.segments[i].speed.toStringAsFixed(1),
                          onMinus: () => _update(
                            () => p.segments[i].speed =
                                (p.segments[i].speed - 0.5).clamp(1.0, 25.0),
                          ),
                          onPlus: () => _update(
                            () => p.segments[i].speed =
                                (p.segments[i].speed + 0.5).clamp(1.0, 25.0),
                          ),
                        ),
                        if (p.segments[i].endSpeed != null)
                          AdjustControl(
                            compact: true,
                            label: tx('koniec km/h', 'end km/h'),
                            value: p.segments[i].endSpeed!.toStringAsFixed(1),
                            onMinus: () => _update(
                              () => p.segments[i].endSpeed =
                                  (p.segments[i].endSpeed! - 0.5).clamp(
                                    1.0,
                                    25.0,
                                  ),
                            ),
                            onPlus: () => _update(
                              () => p.segments[i].endSpeed =
                                  (p.segments[i].endSpeed! + 0.5).clamp(
                                    1.0,
                                    25.0,
                                  ),
                            ),
                          ),
                        AdjustControl(
                          compact: true,
                          label: tx('nachylenie %', 'incline %'),
                          value: p.segments[i].incline.toStringAsFixed(0),
                          onMinus: () => _update(
                            () => p.segments[i].incline =
                                (p.segments[i].incline - 1).clamp(0.0, 15.0),
                          ),
                          onPlus: () => _update(
                            () => p.segments[i].incline =
                                (p.segments[i].incline + 1).clamp(0.0, 15.0),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final sp in _quickSpeeds)
                          ActionChip(
                            visualDensity: VisualDensity.compact,
                            label: Text('${sp.toStringAsFixed(0)} km/h'),
                            onPressed: () =>
                                _update(() => p.segments[i].speed = sp),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.add),
                  label: Text(tx('Dodaj etap', 'Add segment')),
                  onPressed: () => _update(
                    () => p.segments.add(
                      p.segments.isEmpty
                          ? Segment(durationSec: 300, speed: 5)
                          : p.segments.last.copy(),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.repeat),
                  label: Text(tx('Dodaj interwały', 'Add intervals')),
                  onPressed: _addIntervals,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _IntervalDialog extends StatefulWidget {
  const _IntervalDialog();
  @override
  State<_IntervalDialog> createState() => _IntervalDialogState();
}

class _IntervalDialogState extends State<_IntervalDialog> {
  int reps = 6, fastSec = 60, slowSec = 90;
  double fast = 10, slow = 5;
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);

  void _update(VoidCallback update) {
    update();
    _revision.value++;
  }

  @override
  void dispose() {
    _revision.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: _revision,
    builder: (context, _, _) => _buildDialog(context),
  );

  Widget _buildDialog(BuildContext context) {
    Widget row(String l, Widget w) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(l)),
          w,
        ],
      ),
    );
    return AlertDialog(
      title: Text(tx('Dodaj blok interwałów', 'Add interval block')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          row(
            tx('Powtórzenia', 'Repeats'),
            AdjustControl(
              compact: true,
              label: tx('rundy', 'reps'),
              value: '$reps',
              onMinus: () => _update(() => reps = (reps - 1).clamp(1, 30)),
              onPlus: () => _update(() => reps = (reps + 1).clamp(1, 30)),
            ),
          ),
          row(
            tx('Szybko', 'Fast'),
            AdjustControl(
              compact: true,
              label: 'km/h',
              value: fast.toStringAsFixed(1),
              onMinus: () =>
                  _update(() => fast = (fast - 0.5).clamp(1.0, 25.0)),
              onPlus: () => _update(() => fast = (fast + 0.5).clamp(1.0, 25.0)),
            ),
          ),
          row(
            tx('Czas szybkiego', 'Fast time'),
            AdjustControl(
              compact: true,
              label: 's',
              value: '$fastSec',
              onMinus: () =>
                  _update(() => fastSec = (fastSec - 15).clamp(15, 600)),
              onPlus: () =>
                  _update(() => fastSec = (fastSec + 15).clamp(15, 600)),
            ),
          ),
          row(
            tx('Wolno', 'Slow'),
            AdjustControl(
              compact: true,
              label: 'km/h',
              value: slow.toStringAsFixed(1),
              onMinus: () =>
                  _update(() => slow = (slow - 0.5).clamp(1.0, 25.0)),
              onPlus: () => _update(() => slow = (slow + 0.5).clamp(1.0, 25.0)),
            ),
          ),
          row(
            tx('Czas wolnego', 'Slow time'),
            AdjustControl(
              compact: true,
              label: 's',
              value: '$slowSec',
              onMinus: () =>
                  _update(() => slowSec = (slowSec - 15).clamp(15, 600)),
              onPlus: () =>
                  _update(() => slowSec = (slowSec + 15).clamp(15, 600)),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tx('Anuluj', 'Cancel')),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, (reps, fastSec, fast, slowSec, slow)),
          child: Text(tx('Dodaj', 'Add')),
        ),
      ],
    );
  }
}
