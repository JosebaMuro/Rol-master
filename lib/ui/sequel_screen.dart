import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../ai/ai_engine.dart';
import '../ai/sequel_builder.dart';
import '../app_services.dart';
import '../core/models.dart';
import 'campaign_book_ui.dart';
import 'campaign_pdf_ui.dart';

/// Crea la segunda parte de una campaña: la IA continúa la historia usando la
/// primera como memoria y grafo, y el usuario marca qué personajes,
/// lugares y facciones pueden volver. Devuelve la campaña nueva (o null).
class SequelScreen extends StatefulWidget {
  const SequelScreen({super.key, required this.campaignId});
  final int campaignId;

  @override
  State<SequelScreen> createState() => _SequelScreenState();
}

class _SequelScreenState extends State<SequelScreen> {
  late final List<SequelElement> _items;
  final _keep = <String>{};
  final _title = TextEditingController();
  final _ideas = TextEditingController();
  int _acts = 3;
  bool _busy = false;
  String _step = '';

  @override
  void initState() {
    super.initState();
    final s = context.read<AppServices>();
    _items = s.sequelBuilder().candidates(widget.campaignId);
    _keep.addAll(_items.where((e) => !e.fallen).map((e) => e.name));
    final c = s.db.campaign(widget.campaignId);
    if (c != null && c.acts.isNotEmpty) _acts = c.acts.length.clamp(1, 6);
  }

  @override
  Widget build(BuildContext context) {
    final llm = context.watch<AiEngine>();
    final s = context.read<AppServices>();
    final c = s.db.campaign(widget.campaignId);
    if (c == null) return const Scaffold(body: Center(child: Text('Campaña no encontrada')));
    final t = Theme.of(context).textTheme;
    Widget group(String title, String kind) {
      final list = _items.where((e) => e.kind == kind).toList();
      if (list.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(title, style: t.titleMedium)),
            TextButton(
              onPressed: () => setState(() {
                final all = list.every((e) => _keep.contains(e.name));
                for (final e in list) {
                  all ? _keep.remove(e.name) : _keep.add(e.name);
                }
              }),
              child: Text(list.every((e) => _keep.contains(e.name)) ? 'Ninguno' : 'Todos'),
            ),
          ]),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final e in list)
              Tooltip(
                message: e.description.isEmpty ? e.name : e.description,
                child: FilterChip(
                  label: Text(e.fallen ? '${e.name} †' : e.name),
                  selected: _keep.contains(e.name),
                  onSelected: (v) => setState(() => v ? _keep.add(e.name) : _keep.remove(e.name)),
                ),
              ),
          ]),
        ]),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text('Segunda parte de «${c.title}»')),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'La IA escribirá una campaña nueva que continúa esta. Usa la primera parte como memoria (RAG) y grafo: '
              'lo que pasó, quién murió, las deudas y los cabos sueltos. Los personajes y escenarios que marques pueden '
              'volver con la misma voz, las mismas imágenes, lo que ya sabían y su actitud hacia el grupo. '
              'Los personajes jugadores siguen con su equipo y su oro.',
            ),
            group('Personajes no jugadores', 'pnj'),
            group('Lugares', 'lugar'),
            group('Facciones', 'facción'),
            if (_items.any((e) => e.fallen))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('† murió o desapareció en la primera parte.', style: t.bodySmall),
              ),
            const SizedBox(height: 16),
            Row(children: [
              const Text('Actos: '),
              Expanded(
                child: Slider(
                  value: _acts.toDouble(),
                  min: 1,
                  max: 6,
                  divisions: 5,
                  label: '$_acts',
                  onChanged: (v) => setState(() => _acts = v.round()),
                ),
              ),
              Text('$_acts'),
            ]),
            TextField(controller: _title, decoration: const InputDecoration(labelText: 'Título (opcional)')),
            const SizedBox(height: 12),
            TextField(
              controller: _ideas,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'Ideas para la continuación (opcional)',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 20),
            if (_busy) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text(_step, textAlign: TextAlign.center),
              const SizedBox(height: 8),
            ],
            FilledButton.icon(
              icon: const Icon(Icons.auto_stories),
              label: const Text('Crear la segunda parte'),
              onPressed: llm.isReady && !_busy ? () => _create(c) : null,
            ),
            if (!llm.isReady)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Activa FreeLLMAPI o carga un modelo local en Ajustes para generar la campaña.',
                    textAlign: TextAlign.center),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _create(Campaign source) async {
    setState(() {
      _busy = true;
      _step = 'Pensando…';
    });
    try {
      final c = await context.read<AppServices>().sequelBuilder().create(
            source: source,
            keep: _keep,
            acts: _acts,
            ideas: _ideas.text.trim(),
            title: _title.text.trim(),
            onStep: (s) => mounted ? setState(() => _step = s) : null,
          );
      if (!mounted) return;
      await writeBookForNewCampaign(context.read<AppServices>(), c, onStep: (s) => mounted ? setState(() => _step = s) : null);
      if (!mounted) return;
      final pdf = await createPdfForNewCampaign(context.read<AppServices>(), c, onStep: (s) => mounted ? setState(() => _step = s) : null);
      if (!mounted) return;
      if (pdf != null) showPdfReady(ScaffoldMessenger.of(context), pdf);
      Navigator.pop(context, c);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo crear: $e')));
      setState(() => _busy = false);
    }
  }
}
