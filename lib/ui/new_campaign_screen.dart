import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../ai/ai_engine.dart';
import '../ai/one_shot.dart';
import '../ai/story_mix.dart';
import '../app_services.dart';
import '../core/models.dart';
import 'campaign_detail_screen.dart';
import 'campaign_book_ui.dart';
import 'campaign_pdf_ui.dart';

class _PlayerRow {
  final player = TextEditingController();
  final character = TextEditingController();
  final sheet = TextEditingController();
}

class NewCampaignScreen extends StatefulWidget {
  const NewCampaignScreen({super.key, this.oneShot = false});

  /// Empieza con el modo «one-shot» elegido.
  final bool oneShot;

  @override
  State<NewCampaignScreen> createState() => _NewCampaignScreenState();
}

class _NewCampaignScreenState extends State<NewCampaignScreen> {
  static const themes = [
    'Fantasía épica',
    'Fantasía oscura',
    'Terror cósmico',
    'Ciencia ficción',
    'Cyberpunk',
    'Piratas',
    'Western',
    'Misterio / detectives',
    'Postapocalíptico',
    'Mitología',
  ];
  static const tones = ['Épico', 'Oscuro y adulto', 'Aventura ligera', 'Intriga política', 'Horror', 'Humor'];

  String _theme = themes.first;
  final _customTheme = TextEditingController();
  String _tone = tones.first;
  int _acts = 3;
  late bool _oneShot = widget.oneShot;
  OneShotLength _length = OneShot.lengths[1];
  late StoryMix _mix = _roll();
  final _title = TextEditingController();
  final _ideas = TextEditingController();
  final _rows = [_PlayerRow()];
  bool _busy = false;
  String _step = '';

  /// Sortea (o rehace con la misma semilla) el reparto de escenas.
  StoryMix _roll({int? seed}) => _oneShot
      ? StoryMix.roll(acts: OneShot.acts, seed: seed, totalScenes: _length.scenes)
      : StoryMix.roll(acts: _acts, seed: seed);

  @override
  Widget build(BuildContext context) {
    final llm = context.watch<AiEngine>();
    final s = context.read<AppServices>();
    final known = s.db.players();
    return Scaffold(
      appBar: AppBar(
        title: Text(_oneShot ? 'Nuevo one-shot' : 'Nueva campaña'),
        actions: [
          IconButton(
            tooltip: 'Importar biblia (JSON)',
            icon: const Icon(Icons.file_open),
            onPressed: _busy ? null : _importJson,
          ),
        ],
      ),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, icon: Icon(Icons.auto_stories), label: Text('Campaña')),
                ButtonSegment(value: true, icon: Icon(Icons.bolt), label: Text('One-shot')),
              ],
              selected: {_oneShot},
              onSelectionChanged: (v) => setState(() {
                _oneShot = v.first;
                _mix = _roll(seed: _mix.seed);
              }),
            ),
            const SizedBox(height: 6),
            Text(
              _oneShot
                  ? 'Aventura autoconclusiva que empieza y termina en una sola sesión: objetivo claro desde el principio, '
                      'pocas piezas bien usadas y un final completo. Quien no tenga personaje recibe uno pregenerado.'
                  : 'Historia larga en varios actos para jugar a lo largo de muchas sesiones.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            Text('Tema', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final t in themes)
                ChoiceChip(label: Text(t), selected: _theme == t, onSelected: (_) => setState(() => _theme = t)),
            ]),
            const SizedBox(height: 8),
            TextField(
              controller: _customTheme,
              decoration: const InputDecoration(labelText: 'Otro tema (opcional, sustituye al elegido)'),
            ),
            const SizedBox(height: 16),
            Text('Tono', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final t in tones)
                ChoiceChip(label: Text(t), selected: _tone == t, onSelected: (_) => setState(() => _tone = t)),
            ]),
            const SizedBox(height: 16),
            if (_oneShot) ...[
              Text('Duración de la sesión', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final l in OneShot.lengths)
                  ChoiceChip(
                    label: Text('${l.name} (${l.hours})'),
                    selected: _length.id == l.id,
                    onSelected: (_) => setState(() {
                      _length = l;
                      _mix = _roll(seed: _mix.seed);
                    }),
                  ),
              ]),
              const SizedBox(height: 4),
              Text('${_length.scenes} escenas en 3 actos cortos (inicio, nudo y final).',
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 8),
            ] else Row(children: [
              const Text('Actos: '),
              Expanded(
                child: Slider(
                  value: _acts.toDouble(),
                  min: 1,
                  max: 6,
                  divisions: 5,
                  label: '$_acts',
                  onChanged: (v) => setState(() {
                    _acts = v.round();
                    // Misma semilla: se mantiene el reparto y se rehace el plan de escenas.
                    _mix = _roll(seed: _mix.seed);
                  }),
                ),
              ),
              Text('$_acts'),
            ]),
            _mixCard(context),
            const SizedBox(height: 12),
            TextField(controller: _title, decoration: const InputDecoration(labelText: 'Título (opcional)')),
            const SizedBox(height: 12),
            TextField(
              controller: _ideas,
              minLines: 3,
              maxLines: 6,
              decoration: const InputDecoration(
                labelText: 'Ideas, ambientación, cosas que queréis (o no) ver',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 20),
            Text('Jugadores', style: Theme.of(context).textTheme.titleMedium),
            for (final r in _rows) _playerCard(r, known),
            TextButton.icon(
              icon: const Icon(Icons.person_add),
              label: const Text('Añadir jugador'),
              onPressed: () => setState(() => _rows.add(_PlayerRow())),
            ),
            const SizedBox(height: 20),
            if (_busy) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text(_step, textAlign: TextAlign.center),
              const SizedBox(height: 8),
            ],
            FilledButton.icon(
              icon: const Icon(Icons.auto_awesome),
              label: Text(_oneShot ? 'Que la IA invente el one-shot' : 'Que la IA invente la campaña'),
              onPressed: llm.isReady && !_busy ? _create : null,
            ),
            if (!llm.isReady)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Activa FreeLLMAPI o carga un modelo local en Ajustes para generar la campaña.', textAlign: TextAlign.center),
              ),
          ],
        ),
      ),
    );
  }

  Widget _playerCard(_PlayerRow r, List<Player> known) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(children: [
          Row(children: [
            Expanded(
              child: Autocomplete<String>(
                optionsBuilder: (v) =>
                    known.map((p) => p.name).where((n) => n.toLowerCase().contains(v.text.toLowerCase())),
                onSelected: (v) => r.player.text = v,
                fieldViewBuilder: (context, ctrl, focus, onSubmit) {
                  ctrl.addListener(() => r.player.text = ctrl.text);
                  return TextField(
                    controller: ctrl,
                    focusNode: focus,
                    decoration: const InputDecoration(labelText: 'Jugador'),
                  );
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: r.character,
                decoration: InputDecoration(labelText: _oneShot ? 'Personaje (vacío = pregenerado)' : 'Personaje'),
              ),
            ),
            if (_rows.length > 1)
              IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _rows.remove(r))),
          ]),
          const SizedBox(height: 8),
          TextField(
            controller: r.sheet,
            decoration: const InputDecoration(labelText: 'Clase, raza, trasfondo… (opcional)'),
          ),
        ]),
      ),
    );
  }

  List<CampaignPlayer> _players() {
    final s = context.read<AppServices>();
    final out = <CampaignPlayer>[];
    for (final r in _rows) {
      final name = r.player.text.trim();
      if (name.isEmpty) continue;
      final p = s.db.upsertPlayer(name);
      out.add(CampaignPlayer(
        playerId: p.id!,
        playerName: p.name,
        characterName: r.character.text.trim(),
        characterSheet: r.sheet.text.trim(),
      ));
    }
    return out;
  }

  /// Reparto de escenas sorteado: se ve antes de crear y se puede volver a sortear.
  Widget _mixCard(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final sorted = _mix.weights.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('Ritmo de la historia (sorteado)', style: t.titleSmall)),
            IconButton(
              tooltip: 'Volver a sortear',
              icon: const Icon(Icons.casino),
              onPressed: () => setState(() => _mix = _roll()),
            ),
          ]),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final e in sorted)
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text('${StoryMix.typeOf(e.key).name} ${(e.value * 100).round()} %'),
              ),
          ]),
          const SizedBox(height: 6),
          Text('Inicio, nudo y final con humor, sobresaltos, acción y combate siempre presentes. '
              'Sorpresas: ${_mix.ingredients.join('; ')}.', style: t.bodySmall),
        ]),
      ),
    );
  }

  String get _effectiveTheme => _customTheme.text.trim().isEmpty ? _theme : _customTheme.text.trim();

  Future<void> _create() async {
    final players = _players();
    if (players.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Añade al menos un jugador')));
      return;
    }
    setState(() {
      _busy = true;
      _step = 'Pensando…';
    });
    try {
      final builder = context.read<AppServices>().campaignBuilder();
      void step(String s) => mounted ? setState(() => _step = s) : null;
      final c = _oneShot
          ? await builder.createOneShot(
              theme: _effectiveTheme,
              tone: _tone,
              length: _length,
              ideas: _ideas.text.trim(),
              players: players,
              title: _title.text.trim(),
              mix: _mix,
              onStep: step,
            )
          : await builder.create(
              theme: _effectiveTheme,
              tone: _tone,
              acts: _acts,
              ideas: _ideas.text.trim(),
              players: players,
              title: _title.text.trim(),
              mix: _mix,
              onStep: step,
            );
      if (!mounted) return;
      await writeBookForNewCampaign(context.read<AppServices>(), c, onStep: (s) => mounted ? setState(() => _step = s) : null);
      if (!mounted) return;
      final pdf = await createPdfForNewCampaign(context.read<AppServices>(), c, onStep: (s) => mounted ? setState(() => _step = s) : null);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => CampaignDetailScreen(campaignId: c.id!)));
      if (pdf != null) showPdfReady(messenger, pdf);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo crear: $e')));
      setState(() => _busy = false);
    }
  }

  Future<void> _importJson() async {
    final players = _players();
    final res = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['json']);
    final path = res?.path;
    if (path == null || !mounted) return;
    final services = context.read<AppServices>();
    try {
      final bible = (jsonDecode(await File(path).readAsString()) as Map).cast<String, dynamic>();
      if (_oneShot && !OneShot.isOneShot(bible)) OneShot.mark(bible, _length);
      final c = await services.campaignBuilder().import(
            bible,
            theme: _effectiveTheme,
            tone: _tone,
            players: players,
            fallbackTitle: _title.text.trim(),
          );
      if (!mounted) return;
      setState(() {
        _busy = true;
        _step = 'Creando el PDF de la campaña…';
      });
      final pdf = await createPdfForNewCampaign(services, c, onStep: (s) => mounted ? setState(() => _step = s) : null);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => CampaignDetailScreen(campaignId: c.id!)));
      if (pdf != null) showPdfReady(messenger, pdf);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('JSON no válido: $e')));
      setState(() => _busy = false);
    }
  }
}
