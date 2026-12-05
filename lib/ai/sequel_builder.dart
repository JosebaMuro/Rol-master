import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/db.dart';
import '../core/models.dart';
import '../core/portable.dart';
import 'campaign_builder.dart';
import 'llm.dart';
import 'memory/graph.dart';
import 'memory/rag.dart';
import 'prompts.dart';
import 'story_mix.dart';

/// Personaje, lugar o facción de la primera parte que puede volver a salir.
class SequelElement {
  SequelElement({
    required this.name,
    required this.kind,
    this.description = '',
    this.fallen = false,
  });

  /// 'pnj', 'lugar' o 'facción'.
  final String kind;
  final String name;
  final String description;

  /// Murió o desapareció en la primera parte (no se propone por defecto).
  final bool fallen;
}

/// Crea la segunda parte de una campaña: una campaña nueva que continúa la
/// historia, usa la primera como memoria (RAG) y grafo, y conserva los
/// personajes y escenarios que el usuario marque como comunes (con sus
/// voces, sus imágenes, lo que saben y su actitud hacia el grupo).
class SequelBuilder {
  SequelBuilder({
    required this.db,
    required this.llm,
    required this.rag,
    required this.graph,
    required this.builder,
    this.root,
  });

  final AppDatabase db;
  final TextGenerator llm;
  final RagMemory rag;
  final KnowledgeGraph graph;
  final CampaignBuilder builder;
  final DataRoot? root;

  static final _deathRe = RegExp(r'^(murio|ha muerto|muere|fue asesinad[oa]|fue destruid[oa]|desaparecio)');
  static String _n(String s) => AppDatabase.normalize(s);

  /// PNJ, lugares y facciones de [campaignId] que pueden repetir.
  List<SequelElement> candidates(int campaignId) {
    final c = db.campaign(campaignId);
    if (c == null) return const [];
    final fallen = <String>{
      for (final r in db.relations(campaignId))
        if (_deathRe.hasMatch(_n(r.relation))) _n(r.sourceName),
    };
    final out = <SequelElement>[];
    final seen = <String>{};
    void add(String kind, String name, String description) {
      final k = _n(name);
      if (k.isEmpty || !seen.add(k)) return;
      out.add(SequelElement(name: name.trim(), kind: kind, description: description.trim(), fallen: fallen.contains(k)));
    }

    final pcs = {for (final pl in db.campaignPlayers(campaignId)) _n(pl.characterName.isEmpty ? pl.playerName : pl.characterName)};
    for (final npc in db.npcs(campaignId)) {
      if (pcs.contains(_n(npc.name))) continue;
      add('pnj', npc.name, npc.description);
    }
    final entities = db.entities(campaignId);
    for (final l in CampaignBuilder.listOf(c.bible['locations'])) {
      add('lugar', '${l['name'] ?? ''}', '${l['description'] ?? ''}');
    }
    for (final e in entities.where((e) => e.type == 'lugar')) {
      add('lugar', e.name, e.description);
    }
    for (final f in CampaignBuilder.listOf(c.bible['factions'])) {
      add('facción', '${f['name'] ?? ''}', '${f['goal'] ?? ''}');
    }
    for (final e in entities.where((e) => e.type == 'facción')) {
      add('facción', e.name, e.description);
    }
    return out;
  }

  /// Genera y guarda la segunda parte. [keep] son los nombres de los
  /// elementos de la primera parte que pueden volver a aparecer.
  Future<Campaign> create({
    required Campaign source,
    required Set<String> keep,
    int acts = 3,
    String ideas = '',
    String title = '',
    void Function(String step)? onStep,
  }) async {
    final sid = source.id!;
    final keepN = {for (final k in keep) _n(k)};
    final all = candidates(sid);
    final kept = all.where((e) => keepN.contains(_n(e.name))).toList();
    final gone = all.where((e) => e.fallen && !keepN.contains(_n(e.name))).toList();
    final players = db.campaignPlayers(sid);

    onStep?.call('Repasando la primera parte…');
    final previous = await _previousPart(source, kept, gone);

    final mix = StoryMix.roll(acts: acts);
    onStep?.call('Inventando la segunda parte con lo que pasó en la primera…');
    final bible = Map<String, dynamic>.of(await llm.json(
      [
        const LlmMessage.system(
          'Eres un diseñador de campañas de rol premiado. Escribes continuaciones que respetan lo que ya pasó, '
          'recuperan personajes y lugares queridos y abren conflictos nuevos con giros que se pueden anticipar.',
        ),
        LlmMessage.user(Prompts.sequelRequest(
          previous: previous,
          theme: source.theme,
          tone: source.tone,
          acts: acts,
          ideas: ideas,
          players: players,
          title: title,
          keep: [for (final e in kept) '${e.name} (${e.kind})'],
          mix: mix,
        )),
      ],
      schema: Prompts.campaignSchema,
      maxTokens: 7000,
      temperature: 0.85,
    ));
    if (bible.isEmpty) throw StateError('La IA no devolvió una campaña válida. Prueba otra vez o usa un modelo mayor.');
    bible['parte_anterior'] = {'id': sid, 'title': source.title};
    bible['mezcla'] = mix.toJson();

    onStep?.call('Guardando la segunda parte…');
    final c = await builder.import(
      bible,
      theme: source.theme,
      tone: source.tone,
      players: players,
      fallbackTitle: title.isNotEmpty ? title : '${source.title}: segunda parte',
      onStep: onStep,
    );

    onStep?.call('Trayendo personajes, escenarios y recuerdos de la primera parte…');
    await carryOver(source, c, kept);
    return c;
  }

  /// Resumen de la primera parte para el prompt (y para la memoria de la nueva).
  Future<String> _previousPart(Campaign s, List<SequelElement> kept, List<SequelElement> gone) async {
    final sid = s.id!;
    final b = StringBuffer()
      ..writeln('Título: ${s.title}')
      ..writeln('Tema: ${s.theme}. Tono: ${s.tone}.');
    if (s.setting.isNotEmpty) b.writeln('Ambientación: ${s.setting}');
    if (s.premise.isNotEmpty) b.writeln('Premisa: ${s.premise}');
    final villain = s.bible['villain'];
    if (villain is Map) b.writeln('Antagonista: ${villain['name']} (${villain['motivation']}). Plan: ${villain['plan']}');
    final acts = s.acts;
    for (var i = 0; i < acts.length; i++) {
      b.writeln('Acto ${i + 1}${i < s.currentAct ? ' (jugado)' : (i == s.currentAct ? ' (donde se quedó)' : ' (sin jugar)')}: '
          '${acts[i]['title']}. ${acts[i]['summary']}');
    }
    final endings = s.bible['endings'];
    if (endings is List && endings.isNotEmpty) b.writeln('Finales previstos: ${endings.join(' | ')}');
    if (s.location.isNotEmpty) b.writeln('Último lugar: ${s.location}');

    final sessions = db.sessions(sid).where((x) => x.summary.trim().isNotEmpty).toList();
    if (sessions.isNotEmpty) {
      b.writeln('\nLO QUE SE JUGÓ:');
      for (final x in sessions.length > 4 ? sessions.sublist(sessions.length - 4) : sessions) {
        b.writeln('Sesión ${x.number}: ${_cut(x.summary, 900)}');
      }
    }
    if (s.memory.isNotEmpty) b.writeln('\nMemoria del director: ${_cut(s.memory, 1200)}');
    final pins = db.pins(sid);
    if (pins.isNotEmpty) b.writeln('Recuerdos fijados: ${pins.map((x) => x.text).join(' | ')}');
    final threads = db.plotThreads(sid, open: true);
    if (threads.isNotEmpty) b.writeln('Cabos sueltos: ${threads.take(12).map((t) => '[${t.kind}] ${t.text}').join(' | ')}');
    final facts = db.relations(sid, ended: false);
    if (facts.isNotEmpty) {
      b.writeln('Hechos vigentes: ${facts.take(40).map((r) => '${r.sourceName} ${r.relation} ${r.targetName}').join('; ')}');
    }

    try {
      final hits = await rag.search(sid, '${s.title} desenlace final situación actual ${s.location}', k: 5);
      if (hits.isNotEmpty) {
        b.writeln('\nRecuerdos de la partida:');
        for (final h in hits) {
          b.writeln('· ${_cut(h.chunk.text.replaceAll('\n', ' '), 400)}');
        }
      }
    } catch (_) {}

    if (kept.isNotEmpty) {
      b.writeln('\nELEMENTOS QUE PUEDEN VOLVER:');
      for (final e in kept) {
        final npc = e.kind == 'pnj' ? db.npcByName(sid, e.name) : null;
        final extra = npc == null
            ? ''
            : ' Actitud con el grupo: ${npc.attitudeName}.${npc.goal.isEmpty ? '' : ' Quería: ${npc.goal}.'}';
        b.writeln('- ${e.name} (${e.kind}${e.fallen ? ', murió o desapareció' : ''}): ${_cut(e.description, 220)}$extra');
      }
    }
    if (gone.isNotEmpty) b.writeln('Murieron o desaparecieron: ${gone.map((e) => e.name).join(', ')}');
    return _cut(b.toString(), 9000);
  }

  /// Pasa a la campaña nueva lo que conservan los elementos comunes: voces,
  /// actitud y recuerdos de los PNJ, imágenes, fichas de los personajes,
  /// hechos del grafo, cabos sueltos y toda la memoria RAG de la primera parte.
  Future<void> carryOver(Campaign source, Campaign c, List<SequelElement> kept) async {
    final sid = source.id!, id = c.id!;
    final keepN = {for (final e in kept) _n(e.name)};
    final pcNames = [for (final pl in db.campaignPlayers(id)) pl.characterName.isEmpty ? pl.playerName : pl.characterName];
    final common = {...keepN, for (final n in pcNames) _n(n)};

    // PNJ: misma voz, misma actitud y lo que ya sabían.
    for (final old in db.npcs(sid)) {
      if (!keepN.contains(_n(old.name))) continue;
      var npc = db.npcs(id).where((n) => _n(n.name) == _n(old.name)).firstOrNull;
      if (npc == null) {
        // La IA no lo usó, pero el grupo lo quiere disponible.
        npc = db.upsertNpc(Npc(
          campaignId: id,
          name: old.name,
          description: old.description,
          voiceHint: old.voiceHint,
          voice: old.voice,
          goal: old.goal,
        ));
        graph.addEntity(id, old.name, type: 'pnj', description: old.description);
      } else {
        npc
          ..voice = old.voice
          ..voiceHint = old.voiceHint.isEmpty ? npc.voiceHint : old.voiceHint;
        db.upsertNpc(npc);
      }
      npc
        ..attitude = old.attitude
        ..knows = old.knows.length > 12 ? old.knows.sublist(old.knows.length - 12) : List.of(old.knows);
      db.updateNpcState(npc);
    }

    // Grafo: lugares y facciones comunes y los hechos vigentes entre ellos.
    final have = {for (final e in db.entities(id)) _n(e.name)};
    for (final e in db.entities(sid)) {
      if (common.contains(_n(e.name)) && !have.contains(_n(e.name))) {
        graph.addEntity(id, e.name, type: e.type, description: e.description);
      }
    }
    for (final r in db.relations(sid, ended: false)) {
      if (common.contains(_n(r.sourceName)) && common.contains(_n(r.targetName))) {
        graph.addFact(id, r.sourceName, r.relation, r.targetName);
      }
    }

    // Imágenes de los personajes y escenarios comunes (los mismos retratos).
    for (final img in db.images(sid)) {
      if (img.missing || !common.contains(_n(img.subject))) continue;
      if (db.image(id, img.kind, img.subject)?.missing == false) continue;
      final copied = _copyImage(img.path, id);
      if (copied == null) continue;
      db.saveImage(ImageRecord(
        campaignId: id,
        kind: img.kind,
        subject: img.subject,
        description: img.description,
        prompt: img.prompt,
        path: copied,
        origin: img.origin,
        scene: img.scene,
      ));
    }

    // Fichas: los PJ siguen con su equipo, su oro y sus habilidades.
    for (final old in db.charStates(sid)) {
      if (!pcNames.any((n) => _n(n) == _n(old.name))) continue;
      final cur = db.charState(id, old.name);
      db.saveCharState(CharacterState(
        id: cur?.id,
        campaignId: id,
        name: old.name,
        player: old.player,
        hp: old.maxHp,
        maxHp: old.maxHp,
        gold: old.gold,
        inventory: old.inventory,
        mods: old.mods,
        notes: old.notes,
      ));
    }

    // Cabos sueltos que siguen abiertos.
    for (final t in db.plotThreads(sid, open: true)) {
      db.addPlotThread(PlotThread(campaignId: id, kind: t.kind, text: '${t.text} (de la primera parte)'));
    }

    // Memoria RAG: toda la de la primera parte, con sus vectores.
    for (final ch in db.chunks(sid)) {
      db.addChunk(LoreChunk(campaignId: id, source: 'parte 1 · ${ch.source}', text: ch.text, embedding: ch.embedding));
    }
    final sessions = db.sessions(sid).where((x) => x.summary.trim().isNotEmpty).toList();
    final recap = StringBuffer('Primera parte: «${source.title}». ${source.premise}\n');
    for (final x in sessions) {
      recap.writeln('Sesión ${x.number} de la primera parte: ${x.summary}');
    }
    if (source.memory.isNotEmpty) recap.writeln('Memoria del director al terminar la primera parte: ${source.memory}');
    rag.invalidate(id);
    await rag.addText(id, 'parte 1 · resumen', recap.toString());

    // Recuerdo fijado para que el director lo tenga siempre presente.
    final last = sessions.isEmpty ? '' : sessions.last.summary;
    final situation = RegExp(r'Situación actual:(.*)', dotAll: true).firstMatch(last)?.group(1)?.trim() ?? '';
    db.addPin(PinnedMemory(
      campaignId: id,
      text: _cut(
        'Segunda parte de «${source.title}».'
        '${situation.isNotEmpty ? ' Al acabar la primera: $situation' : (last.isNotEmpty ? ' Al acabar la primera: $last' : '')}'
        '${kept.isEmpty ? '' : ' Vuelven: ${kept.map((e) => e.name).join(', ')}.'}',
        700,
      ),
    ));
  }

  String? _copyImage(String path, int campaignId) {
    try {
      final f = File(path);
      if (!f.existsSync()) return null;
      final dir = root == null ? p.dirname(path) : root!.campaignImages(campaignId);
      Directory(dir).createSync(recursive: true);
      var dest = p.join(dir, p.basename(path));
      var i = 1;
      while (File(dest).existsSync() && !p.equals(dest, path)) {
        dest = p.join(dir, '${p.basenameWithoutExtension(path)}_$i${p.extension(path)}');
        i++;
      }
      if (!p.equals(dest, path)) f.copySync(dest);
      return dest;
    } catch (_) {
      return null;
    }
  }

  static String _cut(String s, int n) => s.length <= n ? s : '${s.substring(0, n)}…';
}
