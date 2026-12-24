
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../ai/one_shot.dart';
import '../ai/story_mix.dart';
import '../app_services.dart';
import '../core/models.dart';
import 'campaign_book_ui.dart';
import 'campaign_package_ui.dart';
import 'campaign_pdf_ui.dart';
import 'gallery_screen.dart';
import 'graph_screen.dart';
import 'logs_screen.dart';
import 'npc_voices_screen.dart';
import 'play_screen.dart';
import 'sequel_screen.dart';

class CampaignDetailScreen extends StatefulWidget {
  const CampaignDetailScreen({super.key, required this.campaignId});
  final int campaignId;

  @override
  State<CampaignDetailScreen> createState() => _CampaignDetailScreenState();
}

class _CampaignDetailScreenState extends State<CampaignDetailScreen> {
  @override
  Widget build(BuildContext context) {
    final s = context.read<AppServices>();
    final c = s.db.campaign(widget.campaignId);
    if (c == null) return const Scaffold(body: Center(child: Text('Campaña no encontrada')));
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: Text(c.title),
          actions: [
            PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'delete') {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('¿Borrar campaña?'),
                      content: const Text('Se borrarán sesiones, PNJ, memoria, mapas e imágenes de esta campaña.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
                        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Borrar')),
                      ],
                    ),
                  );
                  if (ok == true && context.mounted) {
                    s.db.deleteCampaign(c.id!);
                    s.images.deleteCampaignFiles(c.id!);
                    Navigator.pop(context);
                  }
                } else if (v == 'sequel') {
                  final next = await Navigator.push<Campaign>(
                    context,
                    MaterialPageRoute(builder: (_) => SequelScreen(campaignId: c.id!)),
                  );
                  if (next != null && context.mounted) {
                    Navigator.pushReplacement(
                      context,
                      MaterialPageRoute(builder: (_) => CampaignDetailScreen(campaignId: next.id!)),
                    );
                  }
                } else if (v == 'book') {
                  if (await writeCampaignBook(context, s, c) && mounted) setState(() {});
                } else if (v == 'pdf') {
                  await exportCampaignPdf(context, s, c);
                } else if (v == 'story') {
                  await exportCampaignPackage(context, s, c);
                } else if (v == 'export') {
                  final path = await s.logs.exportCampaign(c);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Exportado a $path')));
                  }
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'book',
                  child: Text(c.bible['libro'] is List ? 'Reescribir el libro de la campaña' : 'Escribir el libro de la campaña'),
                ),
                const PopupMenuItem(value: 'sequel', child: Text('Crear segunda parte')),
                const PopupMenuItem(value: 'pdf', child: Text('PDF ilustrado (historia, imágenes y personajes)')),
                const PopupMenuItem(value: 'story', child: Text('Exportar campaña completa (.rolpack)')),
                const PopupMenuItem(value: 'export', child: Text('Exportar registro (Markdown)')),
                const PopupMenuItem(value: 'delete', child: Text('Borrar campaña')),
              ],
            ),
          ],
          bottom: const TabBar(isScrollable: true, tabs: [
            Tab(text: 'Historia'),
            Tab(text: 'PNJ y voces'),
            Tab(text: 'Imágenes'),
            Tab(text: 'Grafo'),
            Tab(text: 'Sesiones'),
          ]),
        ),
        floatingActionButton: FloatingActionButton.extended(
          icon: const Icon(Icons.play_arrow),
          label: Text(s.db.lastSession(c.id!) == null ? 'Empezar partida' : 'Continuar partida'),
          onPressed: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => PlayScreen(campaignId: c.id!)));
            setState(() {});
          },
        ),
        body: TabBarView(children: [
          _BibleTab(campaign: c),
          NpcVoicesScreen(campaignId: c.id!),
          GalleryScreen(campaignId: c.id!),
          GraphScreen(campaignId: c.id!),
          SessionsList(campaign: c),
        ]),
      ),
    );
  }
}

class _BibleTab extends StatelessWidget {
  const _BibleTab({required this.campaign});
  final Campaign campaign;

  @override
  Widget build(BuildContext context) {
    final c = campaign;
    final b = c.bible;
    final t = Theme.of(context).textTheme;
    Widget section(String title, Widget child) => Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: t.titleMedium?.copyWith(color: Theme.of(context).colorScheme.primary)),
            const SizedBox(height: 6),
            child,
          ]),
        );
    List<String> strings(Object? v) => v is List ? v.map((e) => '$e').toList() : const [];
    final villain = b['villain'];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      children: [
        Text(
          '${OneShot.isOneShot(b) ? 'One-shot (${OneShot.lengthOf(b[OneShot.lengthKey]).hours}, una sola sesión) · ' : ''}${c.theme} · ${c.tone}',
          style: t.bodySmall,
        ),
        if (c.premise.isNotEmpty) section('Premisa', Text(c.premise)),
        if ((b['hook'] ?? '').toString().isNotEmpty) section('Gancho', Text('${b['hook']}')),
        if (c.setting.isNotEmpty) section('Ambientación', Text(c.setting)),
        if (c.location.isNotEmpty) section('Ubicación actual', Text(c.location)),
        if (b['libro'] is List)
          section(
            'Libro de la campaña',
            Column(children: [
              for (final ch in (b['libro'] as List).whereType<Map>())
                Card(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  child: ListTile(
                    leading: const Icon(Icons.menu_book),
                    title: Text('Capítulo ${ch['acto']}: ${ch['titulo']}'),
                    subtitle: Text('${ch['texto']}'.split('\n').firstWhere((l) => l.trim().isNotEmpty && !l.startsWith('#'), orElse: () => ''),
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => BookChapterScreen(title: 'Capítulo ${ch['acto']}: ${ch['titulo']}', text: '${ch['texto']}'),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        if (c.acts.isNotEmpty)
          section(
            'Actos',
            Column(children: [
              for (var i = 0; i < c.acts.length; i++)
                Card(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: i == c.currentAct ? Theme.of(context).colorScheme.primary : null,
                      child: Text('${i + 1}'),
                    ),
                    title: Text('${c.acts[i]['title']}'
                        '${(c.acts[i]['phase'] ?? '').toString().isEmpty ? '' : ' · ${c.acts[i]['phase']}'}'),
                    subtitle: Text('${c.acts[i]['summary']}\nObjetivo: ${c.acts[i]['goal']}\nGiro: ${c.acts[i]['twist']}'
                        '${[
                      for (final s in ((c.acts[i]['scenes'] as List?) ?? const []).whereType<Map>())
                        '\n• ${StoryMix.typeOf('${s['type']}').name}: ${s['title']}',
                    ].join()}'),
                  ),
                ),
            ]),
          ),
        if (StoryMix.fromJson(b['mezcla']) case final mix?)
          section('Ritmo de la historia', Text('${mix.weightsText()}\nSorpresas: ${mix.ingredients.join('; ')}')),
        if (villain is Map)
          section('Antagonista', Text('${villain['name']}: ${villain['motivation']}\nPlan: ${villain['plan']}')),
        if (strings(b['secrets']).isNotEmpty)
          section('Secretos (sólo para el máster)', Text(strings(b['secrets']).map((e) => '• $e').join('\n'))),
        if (strings(b['clues']).isNotEmpty) section('Pistas', Text(strings(b['clues']).map((e) => '• $e').join('\n'))),
        if (strings(b['endings']).isNotEmpty)
          section('Finales posibles', Text(strings(b['endings']).map((e) => '• $e').join('\n'))),
        if (c.memory.isNotEmpty) section('Memoria del director', Text(c.memory)),
      ],
    );
  }
}
