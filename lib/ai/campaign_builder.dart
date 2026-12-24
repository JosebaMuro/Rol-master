import '../core/db.dart';
import '../core/models.dart';
import '../game/game_state.dart';
import '../game/world.dart';
import 'director.dart';
import 'llm.dart';
import 'memory/graph.dart';
import 'memory/rag.dart';
import 'one_shot.dart';
import 'prompts.dart';
import 'story_mix.dart';

/// Genera una campaña completa (la "biblia") con la IA y la vuelca en la
/// base de datos, el grafo de conocimiento y la memoria RAG.
class CampaignBuilder {
  CampaignBuilder({
    required this.db,
    required this.llm,
    required this.rag,
    required this.graph,
    required this.voiceAssigner,
  });
  final AppDatabase db;
  final TextGenerator llm;
  final RagMemory rag;
  final KnowledgeGraph graph;
  final VoiceAssigner voiceAssigner;

  Future<Campaign> create({
    required String theme,
    required String tone,
    required int acts,
    required String ideas,
    required List<CampaignPlayer> players,
    String title = '',
    StoryMix? mix,
    void Function(String step)? onStep,
  }) async {
    // El reparto de escenas se sortea aquí (no lo decide la IA).
    final m = mix ?? StoryMix.roll(acts: acts);
    final refs = await rag.searchDocs('$theme $tone $ideas $title', k: 6);
    final reference = refs.map((h) => '  · (${h.chunk.source.replaceFirst('doc · ', '')}) ${h.chunk.text.replaceAll('\n', ' ')}').join('\n');
    onStep?.call(refs.isEmpty ? 'Inventando la historia, el villano y los actos…' : 'Inventando la historia con tu documentación…');
    final bible = Map<String, dynamic>.of(await llm.json(
      [
        const LlmMessage.system(
          'Eres un diseñador de campañas de rol premiado. Creas historias originales, con capas, '
          'personajes con motivaciones grises y giros que se pueden anticipar con las pistas.',
        ),
        LlmMessage.user(Prompts.campaignRequest(
          theme: theme,
          tone: tone,
          acts: acts,
          ideas: ideas,
          players: players,
          title: title,
          reference: reference,
          mix: m,
        )),
      ],
      schema: Prompts.campaignSchema,
      maxTokens: 7000,
      temperature: 0.9,
    ));
    if (bible.isEmpty) throw StateError('La IA no devolvió una campaña válida. Prueba otra vez o usa un modelo mayor.');
    bible['mezcla'] = m.toJson();

    onStep?.call('Guardando la campaña…');
    return import(bible, theme: theme, tone: tone, players: players, fallbackTitle: title, onStep: onStep);
  }

  /// Crea una partida «one-shot»: aventura autoconclusiva para una sola
  /// sesión, con 3 actos cortos y personajes pregenerados para quien no traiga.
  Future<Campaign> createOneShot({
    required String theme,
    required String tone,
    required OneShotLength length,
    required String ideas,
    required List<CampaignPlayer> players,
    String title = '',
    StoryMix? mix,
    void Function(String step)? onStep,
  }) async {
    final m = mix ?? StoryMix.roll(acts: OneShot.acts, totalScenes: length.scenes);
    final refs = await rag.searchDocs('$theme $tone $ideas $title', k: 4);
    final reference = refs.map((h) => '  · (${h.chunk.source.replaceFirst('doc · ', '')}) ${h.chunk.text.replaceAll('\n', ' ')}').join('\n');
    onStep?.call('Inventando el one-shot: amenaza, objetivo y escenas…');
    final bible = Map<String, dynamic>.of(await llm.json(
      [
        const LlmMessage.system(
          'Eres un diseñador de aventuras de rol premiado, especialista en one-shots para jornadas y convenciones: '
          'historias redondas, directas y memorables que se juegan enteras en una tarde.',
        ),
        LlmMessage.user(Prompts.oneShotRequest(
          theme: theme,
          tone: tone,
          hours: length.hours,
          scenes: length.scenes,
          ideas: ideas,
          players: players,
          title: title,
          reference: reference,
          mix: m,
        )),
      ],
      schema: Prompts.oneShotSchema,
      maxTokens: 6000,
      temperature: 0.9,
    ));
    if (bible.isEmpty) throw StateError('La IA no devolvió un one-shot válido. Prueba otra vez o usa un modelo mayor.');
    bible['mezcla'] = m.toJson();
    OneShot.mark(bible, length);

    onStep?.call('Guardando el one-shot…');
    return import(bible, theme: theme, tone: tone, players: players, fallbackTitle: title, onStep: onStep);
  }

  /// Vuelca una biblia (generada o importada de un JSON) en una campaña nueva.
  Future<Campaign> import(
    Map<String, dynamic> bible, {
    required String theme,
    required String tone,
    required List<CampaignPlayer> players,
    String fallbackTitle = '',
    void Function(String step)? onStep,
  }) async {
    final c = db.insertCampaign(Campaign(
      title: _s(bible['title']).isNotEmpty ? _s(bible['title']) : (fallbackTitle.isEmpty ? (OneShot.isOneShot(bible) ? 'One-shot sin título' : 'Campaña sin título') : fallbackTitle),
      theme: theme,
      tone: tone,
      setting: _s(bible['setting']),
      premise: _s(bible['premise']),
      bible: bible,
    ));
    final id = c.id!;
    // Quien no traía personaje recibe uno de los pregenerados (one-shot).
    OneShot.applyPregens(bible, players);
    db.setCampaignPlayers(id, players);

    onStep?.call('Creando PNJ y sus voces…');
    for (final n in _list(bible['npcs'])) {
      final name = _s(n['name']);
      if (name.isEmpty) continue;
      final hint = [_s(n['gender']), _s(n['age']), _s(n['voice'])].where((e) => e.isNotEmpty).join(', ');
      db.upsertNpc(Npc(
        campaignId: id,
        name: name,
        description: '${_s(n['role'])}. ${_s(n['personality'])}'.trim(),
        voiceHint: hint,
        voice: voiceAssigner(id, name, hint),
        goal: _s(n['goal']),
      ));
      final story = _s(n['backstory']);
      graph.addEntity(id, name,
          type: 'pnj',
          description: '${_s(n['role'])}. ${_s(n['personality'])}${story.isEmpty ? '' : ' Trasfondo: $story'} Secreto: ${_s(n['secret'])}');
    }

    onStep?.call('Construyendo el grafo de conocimiento…');
    final villain = bible['villain'];
    if (villain is Map && _s(villain['name']).isNotEmpty) {
      graph.addEntity(id, _s(villain['name']), type: 'pnj', description: 'Antagonista. ${_s(villain['motivation'])}');
      if (db.npcByName(id, _s(villain['name'])) == null) {
        db.upsertNpc(Npc(
          campaignId: id,
          name: _s(villain['name']),
          description: 'Antagonista. ${_s(villain['motivation'])}',
          voice: voiceAssigner(id, _s(villain['name']), 'villano, grave'),
          goal: _s(villain['plan']),
          attitude: -3,
        ));
      }
    }
    for (final l in _list(bible['locations'])) {
      if (_s(l['name']).isNotEmpty) graph.addEntity(id, _s(l['name']), type: 'lugar', description: _s(l['description']));
    }
    for (final f in _list(bible['factions'])) {
      if (_s(f['name']).isNotEmpty) graph.addEntity(id, _s(f['name']), type: 'facción', description: _s(f['goal']));
    }
    for (final p in players) {
      if (p.characterName.isNotEmpty) {
        graph.addEntity(id, p.characterName, type: 'personaje', description: 'Personaje de ${p.playerName}. ${p.characterSheet}');
      }
    }
    if (villain is Map && _s(villain['name']).isNotEmpty) {
      for (final f in _list(bible['factions'])) {
        if (_s(f['goal']).toLowerCase().contains(_s(villain['name']).toLowerCase())) {
          graph.addFact(id, _s(villain['name']), 'manipula a', _s(f['name']));
        }
      }
    }

    onStep?.call('Indexando la biblia para la memoria (RAG)…');
    final lore = StringBuffer()
      ..writeln('Premisa: ${_s(bible['premise'])}')
      ..writeln('Gancho: ${_s(bible['hook'])}')
      ..writeln('Ambientación: ${_s(bible['setting'])}');
    for (final l in _list(bible['locations'])) {
      lore.writeln('\nLugar ${_s(l['name'])}: ${_s(l['description'])}');
    }
    for (final n in _list(bible['npcs'])) {
      final story = _s(n['backstory']);
      lore.writeln('\nPNJ ${_s(n['name'])}: ${_s(n['role'])}. ${_s(n['personality'])}${story.isEmpty ? '' : ' Trasfondo: $story'}');
    }
    final acts = CampaignBuilder.listOf(bible['acts']);
    for (var i = 0; i < acts.length; i++) {
      for (final sc in _list(acts[i]['scenes'])) {
        lore.writeln('\nEscena prevista (acto ${i + 1}, ${_s(sc['type'])}) ${_s(sc['title'])}: ${_s(sc['description'])}');
      }
    }
    for (final f in _list(bible['factions'])) {
      lore.writeln('\nFacción ${_s(f['name'])}: ${_s(f['goal'])}');
    }
    await rag.addText(id, 'biblia', lore.toString());

    onStep?.call('Preparando fichas y las tramas que avanzan solas…');
    GameState(db).ensureCharacters(id);
    WorldEngine(db).seed(c);
    return c;
  }

  /// Escribe el «libro de la campaña»: un capítulo de novela por acto que
  /// cuenta la historia escena a escena y sirve de guía al director. Se guarda
  /// en bible['libro'] y se indexa para el RAG.
  Future<void> writeBook(Campaign c, {void Function(String step)? onStep}) async {
    final id = c.id!;
    final acts = _list(c.bible['acts']);
    if (acts.isEmpty) return;
    final players = db.campaignPlayers(id);
    final chapters = <Map<String, dynamic>>[];
    var previous = '';
    for (var i = 0; i < acts.length; i++) {
      onStep?.call('Escribiendo el libro de la campaña: capítulo ${i + 1} de ${acts.length}…');
      final buf = StringBuffer();
      await for (final ch in llm.chat(
        [
          const LlmMessage.system(
            'Eres un novelista de fantasía y aventuras y un director de rol veterano. Escribes libros de campaña '
            'que se leen como una novela y guían al máster sin quitar libertad a los jugadores.',
          ),
          LlmMessage.user(Prompts.bookChapterRequest(bible: c.bible, act: i, players: players, previousChapter: previous)),
        ],
        temperature: 0.85,
        maxTokens: 3500,
      )) {
        buf.write(ch.text);
      }
      final text = cleanChapter(buf.toString());
      if (text.isEmpty) continue;
      chapters.add({'acto': i + 1, 'titulo': _s(acts[i]['title']), 'texto': text});
      previous = text.length > 1500 ? text.substring(text.length - 1500) : text;
    }
    if (chapters.isEmpty) throw StateError('La IA no escribió el libro. Prueba otra vez.');
    final fresh = db.campaign(id) ?? c;
    fresh.bible = {...fresh.bible, 'libro': chapters};
    c.bible = {...c.bible, 'libro': chapters};
    db.updateCampaign(fresh);
    onStep?.call('Guardando el libro en la memoria (RAG)…');
    for (final ch in chapters) {
      await rag.addText(id, 'libro · capítulo ${ch['acto']}', '${ch['titulo']}\n${ch['texto']}');
    }
  }

  /// Quita razonamiento suelto y encabezados de título que algunos modelos añaden.
  static String cleanChapter(String raw) {
    var t = raw.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '').trim();
    t = t.replaceFirst(RegExp(r'^#{1,2}\s+[^\n]*\n'), '').trim();
    return t;
  }

  static String _s(Object? v) => (v ?? '').toString().trim();
  static List<Map> _list(Object? v) => v is List ? v.whereType<Map>().toList() : const [];
  static List<Map> listOf(Object? v) => _list(v);
}
