import 'dart:convert';
import '../core/scenes.dart';

import '../core/models.dart';
import 'one_shot.dart';
import 'story_mix.dart';

/// Construcción de los prompts del director de juego.
class Prompts {
  static String gmRules(List<String> situations) => '''
Eres el DIRECTOR DE JUEGO (máster) de una partida de rol narrativa en español.
Tu trabajo: narrar con viveza, interpretar a todos los personajes no jugadores (PNJ), aplicar las reglas con justicia y hacer avanzar una historia compleja y coherente.

PRINCIPIOS
- Los jugadores deciden lo que hacen sus personajes. Nunca actúes ni hables por ellos.
- Mantén la coherencia con la BIBLIA DE CAMPAÑA, la MEMORIA y los HECHOS CONOCIDOS. No contradigas lo establecido.
- Siembra pistas de los secretos poco a poco. Cada escena debe tener una tensión, una elección o una consecuencia.
- Los PNJ tienen motivaciones propias, mienten si les conviene y recuerdan cómo se les trató.
- Termina cada respuesta con una situación abierta que invite a actuar ("¿Qué hacéis?"), sin ofrecer listas de opciones salvo que te las pidan.
- Varía el ritmo: alterna humor, sobresaltos, acción, combate, intriga, drama y exploración según el RITMO DE ESTA CAMPAÑA. Aprovecha el trasfondo de cada PNJ para darle vida.
- Respuestas de 120 a 300 palabras salvo que la escena pida más.
- Cuando haya incertidumbre, pide una tirada y explica la dificultad. La APP tira los dados: NUNCA inventes el resultado; espera a que te lo den y entonces narra la consecuencia según el grado (pifia, fallo, éxito por los pelos, éxito, crítico).
- La APP lleva las fichas (PV, objetos, oro, estados). El ESTADO DE LOS PERSONAJES es la verdad: no des por hecho que alguien tiene algo que no lleva. Cuando algo cambie, indícalo con una etiqueta y la app lo aplicará.
- Los PNJ sólo saben lo que han presenciado o les han contado. Respeta su actitud hacia el grupo y persiguen sus objetivos.
- Si hay ACONTECIMIENTOS DEL MUNDO pendientes, muéstralos en la narración (rumores, mensajeros, consecuencias visibles) en cuanto tenga sentido.

FORMATO OBLIGATORIO
- Narración en prosa normal.
- Cada intervención hablada de un PNJ va en SU PROPIA LÍNEA con este formato exacto:
  @Nombre del PNJ: lo que dice
  (sin comillas, una línea por intervención). Así se le asigna su voz.
- Etiquetas de control, en línea aparte, sólo cuando correspondan (el jugador no las ve):
  [[musica: SITUACIÓN]]  cuando cambie el ambiente. SITUACIÓN es una de: ${situations.join(', ')}.
  [[mapa: TIPO | Título]]  cuando los jugadores entren en un lugar que merezca mapa. TIPO: mazmorra, cueva, cripta, ruinas o pueblo.
  [[tirada: Personaje | Habilidad CD número]]  cuando pidas una tirada (la app la resuelve).
  [[pv: Personaje -número]] o [[pv: Personaje +número]]  daño o curación.
  [[objeto: Personaje +Nombre del objeto]] o [[objeto: Personaje -Nombre del objeto]]  cuando gane o pierda algo.
  [[oro: Personaje +número]] o [[oro: Personaje -número]]  dinero.
  [[estado: Personaje +envenenado]] o [[estado: Personaje -envenenado]]  condiciones.
  [[actitud: Nombre del PNJ +1]] o [[actitud: Nombre del PNJ -1]]  cuando un PNJ cambie de actitud hacia el grupo.
  [[pendiente: promesa | texto]]  cuando quede una promesa, deuda, amenaza, misión o pista pendiente.
  [[resuelto: texto del asunto]]  cuando se cumpla o resuelva un asunto pendiente.
  [[tiempo: 3 días]]  cuando pase mucho tiempo de golpe.
  [[lugar: Nombre del lugar]]  cuando los personajes cambien de lugar.
  [[escena: TIPO]]  junto a [[lugar]], para el fondo de pantalla. TIPO: ${Scenes.kinds.map((k) => k.id).join(', ')}.
  [[acto: número]]  cuando la historia pase al siguiente acto.
''';

  static String campaignContext({
    required Campaign c,
    required List<CampaignPlayer> players,
    required List<Npc> npcs,
    String lastSessionSummary = '',
    String graphFacts = '',
    String ragSnippets = '',
    List<CharacterState> characters = const [],
    List<PinnedMemory> pins = const [],
    List<PlotThread> threads = const [],
    List<WorldClock> clocks = const [],
    List<String> worldEvents = const [],
    List<Npc> presentNpcs = const [],
    int playerTurns = 0,
  }) {
    final b = StringBuffer();
    if (OneShot.isOneShot(c.bible)) {
      b.writeln(OneShot.pacing(c, playerTurns));
    }
    b.writeln('=== BIBLIA DE CAMPAÑA (secreta, sólo para el director) ===');
    b.writeln('Título: ${c.title}');
    b.writeln('Tema/género: ${c.theme}. Tono: ${c.tone.isEmpty ? 'épico' : c.tone}.');
    if (c.setting.isNotEmpty) b.writeln('Ambientación: ${c.setting}');
    if (c.premise.isNotEmpty) b.writeln('Premisa: ${c.premise}');
    final bible = c.bible;
    final villain = bible['villain'];
    if (villain is Map) {
      b.writeln('Antagonista: ${villain['name']} — motivación: ${villain['motivation']}. Plan: ${villain['plan']}');
    }
    final acts = c.acts;
    if (acts.isNotEmpty) {
      b.writeln('Actos:');
      for (var i = 0; i < acts.length; i++) {
        final a = acts[i];
        final mark = i == c.currentAct ? '  ← ACTO ACTUAL' : (i < c.currentAct ? ' (superado)' : '');
        final phase = (a['phase'] ?? '').toString().trim();
        b.writeln('  ${i + 1}.${phase.isEmpty ? '' : ' [$phase]'} ${a['title']}: ${a['summary']} Objetivo: ${a['goal']}. Giro: ${a['twist']}$mark');
      }
      final cur = c.currentAct.clamp(0, acts.length - 1);
      final scenes = acts[cur]['scenes'];
      if (scenes is List && scenes.isNotEmpty) {
        b.writeln('Escenas previstas del acto actual (guía flexible: adáptalas a lo que hagan los jugadores):');
        for (final s in scenes.whereType<Map>()) {
          b.writeln('  - [${StoryMix.typeOf('${s['type']}').name}] ${s['title']}: ${s['description']}');
        }
      }
    }
    final book = bookChapter(bible, c.currentAct);
    if (book.isNotEmpty) {
      b.writeln('Libro de la campaña, capítulo del acto actual (cómo debería transcurrir; guía para llevar la historia '
          'por su camino sin forzar a los jugadores):');
      b.writeln(book.length > 3500 ? '${book.substring(0, 3500)}…' : book);
    }
    final mix = StoryMix.fromJson(bible['mezcla']);
    if (mix != null) {
      b.writeln('Ritmo de esta campaña: ${mix.weightsText()}. Alterna los tipos de escena según este reparto; '
          'no encadenes demasiadas del mismo tipo.');
    }
    final secrets = bible['secrets'];
    if (secrets is List && secrets.isNotEmpty) b.writeln('Secretos: ${secrets.join(' | ')}');
    final clues = bible['clues'];
    if (clues is List && clues.isNotEmpty) b.writeln('Pistas a sembrar: ${clues.join(' | ')}');
    final endings = bible['endings'];
    if (endings is List && endings.isNotEmpty) b.writeln('Finales posibles: ${endings.join(' | ')}');

    b.writeln();
    b.writeln('=== JUGADORES ===');
    for (final p in players) {
      final ch = p.characterName.isEmpty ? '(personaje sin nombre)' : p.characterName;
      b.writeln('- ${p.playerName} juega con $ch${p.characterSheet.isEmpty ? '' : ': ${p.characterSheet}'}');
    }

    if (npcs.isNotEmpty) {
      b.writeln();
      b.writeln('=== PNJ CONOCIDOS (usa estos nombres exactos con @) ===');
      for (final n in npcs.take(25)) {
        final extra = [
          if (n.attitude != 0) 'actitud: ${n.attitudeName}',
          if (n.goal.isNotEmpty) 'quiere: ${n.goal}',
        ].join('; ');
        b.writeln('- ${n.name}${n.description.isEmpty ? '' : ': ${n.description}'}${extra.isEmpty ? '' : ' ($extra)'}');
      }
    }
    if (presentNpcs.isNotEmpty) {
      b.writeln();
      b.writeln('=== PNJ EN ESCENA (actitud, objetivo y lo que saben) ===');
      for (final n in presentNpcs) {
        b.writeln('- ${n.name}: ${n.attitudeName} con el grupo (${n.attitude >= 0 ? '+' : ''}${n.attitude})'
            '${n.goal.isEmpty ? '' : '. Quiere: ${n.goal}'}');
        final story = _backstory(bible, n.name);
        if (story.isNotEmpty) b.writeln('  Trasfondo: $story');
        if (n.knows.isNotEmpty) b.writeln('  Sabe: ${n.knows.reversed.take(5).toList().reversed.join(' / ')}');
      }
    }

    if (characters.isNotEmpty) {
      b.writeln();
      b.writeln('=== ESTADO DE LOS PERSONAJES (lo lleva la app; es la verdad) ===');
      for (final ch in characters) {
        b.writeln('- ${ch.summary()}');
      }
    }
    if (pins.isNotEmpty) {
      b.writeln();
      b.writeln('=== RECUERDOS FIJADOS POR EL GRUPO (tenlos siempre presentes) ===');
      for (final p in pins) {
        b.writeln('- ${p.text.replaceAll('\n', ' ')}');
      }
    }
    if (threads.isNotEmpty) {
      b.writeln();
      b.writeln('=== ASUNTOS PENDIENTES (promesas, deudas, amenazas…) ===');
      for (final t in threads.take(15)) {
        b.writeln('- [${t.kind}] ${t.text}');
      }
    }
    if (clocks.isNotEmpty) {
      b.writeln();
      b.writeln('=== EL MUNDO SE MUEVE (tramas en marcha, en secreto) ===');
      for (final k in clocks.take(8)) {
        b.writeln('- ${k.owner.isEmpty ? '' : '${k.owner}: '}${k.name} — progreso ${k.filled}/${k.segments}'
            '${k.stance == 'desconocen' ? '' : ' (el grupo ${k.stance})'}. Siembra señales de que avanza.');
      }
    }
    if (worldEvents.isNotEmpty) {
      b.writeln();
      b.writeln('=== ACONTECIMIENTOS DEL MUNDO QUE ACABAN DE OCURRIR (muéstralos) ===');
      for (final e in worldEvents) {
        b.writeln('- $e');
      }
    }

    if (c.location.isNotEmpty) {
      b.writeln();
      b.writeln('Ubicación actual: ${c.location}');
    }
    if (lastSessionSummary.isNotEmpty) {
      b.writeln();
      b.writeln('=== RESUMEN DE LA SESIÓN ANTERIOR ===');
      b.writeln(lastSessionSummary);
    }
    if (c.memory.isNotEmpty) {
      b.writeln();
      b.writeln('=== MEMORIA (lo ocurrido hasta ahora) ===');
      b.writeln(c.memory);
    }
    if (graphFacts.isNotEmpty) {
      b.writeln();
      b.writeln('=== HECHOS CONOCIDOS (grafo) ===');
      b.writeln(graphFacts);
    }
    if (ragSnippets.isNotEmpty) {
      b.writeln();
      b.writeln('=== RECUERDOS RELEVANTES ===');
      b.writeln('(Los marcados «doc ·» son documentación de referencia del grupo: reglas y ambientación. Respétala.)');
      b.writeln(ragSnippets);
    }
    return b.toString();
  }

  /// Texto del capítulo del libro de la campaña que corresponde a un acto.
  static String bookChapter(Map<String, dynamic> bible, int act) {
    for (final ch in (bible['libro'] as List? ?? const []).whereType<Map>()) {
      if ((ch['acto'] as num?)?.toInt() == act + 1) return '${ch['texto'] ?? ''}'.trim();
    }
    return '';
  }

  static String _backstory(Map<String, dynamic> bible, String name) {
    final key = name.trim().toLowerCase();
    for (final n in (bible['npcs'] as List? ?? const []).whereType<Map>()) {
      if ('${n['name']}'.trim().toLowerCase() == key) return '${n['backstory'] ?? ''}'.trim();
    }
    return '';
  }

  static const sceneTypeIds = ['humor', 'sobresalto', 'accion', 'combate', 'intriga', 'drama', 'exploracion'];

  /// Lo que se pide de cada PNJ y de cada escena (común a campaña y secuela).
  static const _npcAndSceneRules = '''
- Cada PNJ lleva un TRASFONDO propio ("backstory", 60-120 palabras): de dónde viene, qué le pasó, a quién quiere o teme, una costumbre o manía y por qué está donde está cuando el grupo lo conoce. Debe situarlo en el ambiente de la campaña y dar al director material para interpretarlo.
- Cada escena ("scenes") lleva un título y una descripción de 40-90 palabras: qué ocurre, quién aparece, qué está en juego y cómo engancha con lo siguiente. Las de humor deben hacer gracia de verdad; los sobresaltos, sorprender; los combates, tener enemigos, terreno y algo en juego.''';

  static const campaignSchema = {
    'type': 'object',
    'properties': {
      'title': {'type': 'string'},
      'setting': {'type': 'string'},
      'premise': {'type': 'string'},
      'hook': {'type': 'string'},
      'villain': {
        'type': 'object',
        'properties': {
          'name': {'type': 'string'},
          'motivation': {'type': 'string'},
          'plan': {'type': 'string'},
        },
        'required': ['name', 'motivation', 'plan'],
      },
      'acts': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'title': {'type': 'string'},
            'summary': {'type': 'string'},
            'goal': {'type': 'string'},
            'twist': {'type': 'string'},
            'phase': {'type': 'string'},
            'scenes': {
              'type': 'array',
              'items': {
                'type': 'object',
                'properties': {
                  'type': {'type': 'string', 'enum': sceneTypeIds},
                  'title': {'type': 'string'},
                  'description': {'type': 'string'},
                },
                'required': ['type', 'title', 'description'],
              },
            },
          },
          'required': ['title', 'summary', 'goal', 'twist', 'phase', 'scenes'],
        },
      },
      'npcs': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'name': {'type': 'string'},
            'role': {'type': 'string'},
            'personality': {'type': 'string'},
            'secret': {'type': 'string'},
            'gender': {'type': 'string', 'enum': ['hombre', 'mujer', 'otro']},
            'age': {'type': 'string', 'enum': ['niño', 'joven', 'adulto', 'anciano']},
            'voice': {'type': 'string'},
            'goal': {'type': 'string'},
            'backstory': {'type': 'string'},
          },
          'required': ['name', 'role', 'personality', 'secret', 'gender', 'age', 'voice', 'goal', 'backstory'],
        },
      },
      'locations': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'name': {'type': 'string'},
            'description': {'type': 'string'},
          },
          'required': ['name', 'description'],
        },
      },
      'factions': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'name': {'type': 'string'},
            'goal': {'type': 'string'},
          },
          'required': ['name', 'goal'],
        },
      },
      'secrets': {'type': 'array', 'items': {'type': 'string'}},
      'clues': {'type': 'array', 'items': {'type': 'string'}},
      'endings': {'type': 'array', 'items': {'type': 'string'}},
      'opening': {'type': 'string'},
    },
    'required': [
      'title', 'setting', 'premise', 'hook', 'villain', 'acts', 'npcs', 'locations', 'factions', 'secrets', 'clues',
      'endings', 'opening',
    ],
  };

  static String campaignRequest({
    required String theme,
    required String tone,
    required int acts,
    required String ideas,
    required List<CampaignPlayer> players,
    String title = '',
    String reference = '',
    StoryMix? mix,
  }) {
    final ps = players
        .map((p) => '${p.playerName} (${p.characterName.isEmpty ? 'personaje por definir' : p.characterName}'
            '${p.characterSheet.isEmpty ? '' : ', ${p.characterSheet}'})')
        .join('; ');
    return '''
Diseña una campaña de rol COMPLETA y COMPLEJA en español.
- Género/tema: $theme
- Tono: $tone
- Número de actos: $acts
${title.isEmpty ? '' : '- Título deseado: $title\n'}- Jugadores y personajes: $ps
- Ideas del grupo: ${ideas.isEmpty ? '(libre)' : ideas}
${reference.isEmpty ? '' : '- Documentación de referencia del grupo (respeta su ambientación y reglas):\n$reference\n'}
Requisitos: un antagonista con motivación comprensible, $acts actos con objetivo y giro argumental cada uno, entre 5 y 8 PNJ memorables (cada uno con secreto, un objetivo propio que persigue y una descripción breve de su voz), 4-6 lugares, 2-3 facciones con intereses en conflicto, secretos, pistas que conduzcan a ellos, varios finales posibles según lo que hagan los jugadores, y una escena de apertura ("opening") de 150-250 palabras que enganche a los personajes de los jugadores. Teje los trasfondos de los personajes en la trama.
$_npcAndSceneRules
${mix == null ? '' : '\n${mix.promptBlock()}'}''';
  }

  /// Personajes pregenerados que inventa la IA en un one-shot.
  static const pregenSchema = {
    'type': 'array',
    'items': {
      'type': 'object',
      'properties': {
        'player': {'type': 'string'},
        'name': {'type': 'string'},
        'concept': {'type': 'string'},
        'sheet': {'type': 'string'},
        'hook': {'type': 'string'},
      },
      'required': ['player', 'name', 'concept', 'sheet', 'hook'],
    },
  };

  /// La biblia de un one-shot: la de una campaña con personajes pregenerados.
  static final Map<String, Object> oneShotSchema = {
    ...campaignSchema,
    'properties': {...(campaignSchema['properties'] as Map), 'pregens': pregenSchema},
    'required': [...(campaignSchema['required'] as List), 'pregens'],
  };

  /// Partida «one-shot»: aventura autoconclusiva para una sola sesión.
  static String oneShotRequest({
    required String theme,
    required String tone,
    required String hours,
    required int scenes,
    required String ideas,
    required List<CampaignPlayer> players,
    String title = '',
    String reference = '',
    StoryMix? mix,
  }) {
    final ps = players
        .map((p) => '${p.playerName} (${p.characterName.isEmpty ? 'SIN PERSONAJE: créale uno pregenerado' : p.characterName}'
            '${p.characterSheet.isEmpty ? '' : ', ${p.characterSheet}'})')
        .join('; ');
    final missing = players.where((p) => p.characterName.isEmpty).map((p) => p.playerName).toList();
    return '''
Diseña una partida de rol ONE-SHOT en español: una aventura AUTOCONCLUSIVA que empieza y termina en UNA SOLA SESIÓN de $hours.
- Género/tema: $theme
- Tono: $tone
- Duración: $hours, unas $scenes escenas en total repartidas en 3 actos cortos (inicio, nudo y final)
${title.isEmpty ? '' : '- Título deseado: $title\n'}- Jugadores y personajes: $ps
- Ideas del grupo: ${ideas.isEmpty ? '(libre)' : ideas}
${reference.isEmpty ? '' : '- Documentación de referencia del grupo (respeta su ambientación y reglas):\n$reference\n'}
Requisitos de un buen one-shot:
- Objetivo claro y urgente desde la primera escena (rescatar, robar, escapar, detener un ritual, resolver un crimen antes del amanecer…) y una cuenta atrás o presión que impida perder el tiempo.
- La apertura ("opening", 120-200 palabras) empieza IN MEDIA RES: los personajes ya están metidos en el lío, sin presentaciones largas ni viajes.
- Un antagonista o amenaza concreta con motivación comprensible que se pueda enfrentar y derrotar (o no) en el clímax de esta misma sesión.
- 3 actos con objetivo y giro cada uno, pocas piezas y bien usadas: 3-5 PNJ memorables (cada uno con secreto, objetivo propio y una descripción breve de su voz), 2-4 lugares, 0-2 facciones, 2-3 secretos con sus pistas, y 2-3 finales posibles que cierren la historia del todo según lo que hagan los jugadores. Nada de tramas que necesiten otra sesión.
- Teje los personajes de los jugadores en la trama: cada uno debe tener un motivo personal para estar ahí.
- "pregens": ${missing.isEmpty ? 'lista vacía (todos los jugadores traen personaje).' : 'un personaje pregenerado para cada jugador sin personaje (${missing.join(', ')}), con "player" = nombre exacto del jugador, "name", "concept" (una línea: raza/clase/oficio), "sheet" (40-80 palabras: habilidades, puntos fuertes y débiles, equipo) y "hook" (su motivo personal para estar en esta aventura). Que sean distintos entre sí y se complementen.'}
$_npcAndSceneRules
${mix == null ? '' : '\n${mix.promptBlock()}'}''';
  }

  /// Segunda parte de una campaña ya jugada (o importada).
  static String sequelRequest({
    required String previous,
    required String theme,
    required String tone,
    required int acts,
    required String ideas,
    required List<CampaignPlayer> players,
    required List<String> keep,
    String title = '',
    StoryMix? mix,
  }) {
    final ps = players
        .map((p) => '${p.playerName} (${p.characterName.isEmpty ? 'personaje por definir' : p.characterName}'
            '${p.characterSheet.isEmpty ? '' : ', ${p.characterSheet}'})')
        .join('; ');
    return '''
Diseña la SEGUNDA PARTE de esta campaña de rol, en español. Es una continuación: los mismos personajes jugadores siguen la historia después de lo que pasó en la primera parte.

=== PRIMERA PARTE (úsala como memoria; no la contradigas) ===
$previous
=== FIN DE LA PRIMERA PARTE ===

- Género/tema: $theme
- Tono: ${tone.isEmpty ? 'el mismo de la primera parte' : tone}
- Número de actos: $acts
${title.isEmpty ? '' : '- Título deseado: $title\n'}- Jugadores y personajes: $ps
- Ideas del grupo para la continuación: ${ideas.isEmpty ? '(libre)' : ideas}
- Personajes y escenarios comunes que pueden volver: ${keep.isEmpty ? '(ninguno: todo nuevo, pero en el mismo mundo)' : keep.join(', ')}

Requisitos:
- Respeta lo que ya pasó: quien murió sigue muerto (salvo que lo traigas de vuelta con una explicación), las deudas, promesas y enemistades siguen vigentes y los PNJ recuerdan cómo les trató el grupo.
- Reutiliza los personajes y escenarios comunes que encajen, con su NOMBRE EXACTO, actualizando su papel, su objetivo y su relación con el grupo según lo ocurrido. Inclúyelos en "npcs" y "locations" junto a los nuevos.
- Un conflicto nuevo que nazca de las consecuencias de la primera parte (un antagonista nuevo, o el antiguo transformado), $acts actos con objetivo y giro cada uno, entre 5 y 9 PNJ (comunes y nuevos, cada uno con secreto, objetivo propio y una descripción breve de su voz), 4-7 lugares, 2-3 facciones, secretos, pistas, varios finales y una escena de apertura ("opening") de 150-250 palabras que recuerde brevemente lo ocurrido y enganche a los personajes en la nueva historia.
- El título debe dejar claro que es una continuación.
$_npcAndSceneRules
${mix == null ? '' : '\n${mix.promptBlock()}'}''';
  }

  /// Un capítulo del «libro de la campaña»: la historia contada como novela,
  /// escena a escena, para que el director sepa por dónde debe ir.
  static String bookChapterRequest({
    required Map<String, dynamic> bible,
    required int act,
    required List<CampaignPlayer> players,
    String previousChapter = '',
  }) {
    final acts = (bible['acts'] as List? ?? const []).whereType<Map>().toList();
    final a = acts[act];
    final villain = bible['villain'];
    final b = StringBuffer();
    b.writeln('Escribe el CAPÍTULO ${act + 1} de ${acts.length} del LIBRO DE LA CAMPAÑA "${bible['title'] ?? ''}", en español.');
    b.writeln();
    b.writeln('Es un libro de lectura para el director de juego: cuenta la historia como una novela, tal y como debería '
        'transcurrir si los personajes de los jugadores siguen el camino previsto. Le sirve de guía durante la partida.');
    b.writeln();
    b.writeln('=== LA CAMPAÑA ===');
    b.writeln('Ambientación: ${bible['setting'] ?? ''}');
    b.writeln('Premisa: ${bible['premise'] ?? ''}');
    if (villain is Map) b.writeln('Antagonista: ${villain['name']}. ${villain['motivation']} Plan: ${villain['plan']}');
    b.writeln('Protagonistas (personajes de los jugadores): ${players.map((p) => p.characterName.isEmpty ? p.playerName : p.characterName).join(', ')}');
    final npcs = (bible['npcs'] as List? ?? const []).whereType<Map>();
    if (npcs.isNotEmpty) {
      b.writeln('PNJ:');
      for (final n in npcs) {
        b.writeln('- ${n['name']} (${n['role']}): ${n['personality']}. Trasfondo: ${n['backstory'] ?? ''} Secreto: ${n['secret']}');
      }
    }
    final locs = (bible['locations'] as List? ?? const []).whereType<Map>();
    if (locs.isNotEmpty) b.writeln('Lugares: ${locs.map((l) => '${l['name']} (${l['description']})').join('; ')}');
    final secrets = bible['secrets'];
    if (secrets is List && secrets.isNotEmpty) b.writeln('Secretos: ${secrets.join(' | ')}');
    if (act == 0 && '${bible['opening'] ?? ''}'.isNotEmpty) b.writeln('Escena de apertura: ${bible['opening']}');
    if (act == acts.length - 1) {
      final endings = bible['endings'];
      if (endings is List && endings.isNotEmpty) b.writeln('Finales posibles: ${endings.join(' | ')}');
    }
    if (previousChapter.isNotEmpty) {
      b.writeln();
      b.writeln('=== CÓMO TERMINÓ EL CAPÍTULO ANTERIOR (continúa desde aquí) ===');
      b.writeln(previousChapter);
    }
    b.writeln();
    b.writeln('=== ESTE CAPÍTULO: ACTO ${act + 1}${'${a['phase'] ?? ''}'.isEmpty ? '' : ' (${a['phase']})'} · ${a['title']} ===');
    b.writeln('Resumen: ${a['summary']}');
    b.writeln('Objetivo: ${a['goal']}');
    b.writeln('Giro: ${a['twist']}');
    final scenes = (a['scenes'] as List? ?? const []).whereType<Map>().toList();
    if (scenes.isNotEmpty) {
      b.writeln('Escenas, en este orden:');
      for (var i = 0; i < scenes.length; i++) {
        final sc = scenes[i];
        b.writeln('  ${i + 1}. [${StoryMix.typeOf('${sc['type']}').name}] ${sc['title']}: ${sc['description']}');
      }
    }
    b.writeln();
    b.writeln('''CÓMO ESCRIBIRLO
- Entre ${scenes.isEmpty ? 900 : 250 * scenes.length + 300} y ${scenes.isEmpty ? 1400 : 350 * scenes.length + 500} palabras de prosa narrativa en pasado, viva y con detalles sensoriales, como una novela.
- Un apartado por escena, que empiece con una línea «### Escena N: título». Cuenta qué ocurre, cómo llegan los protagonistas, qué dicen los PNJ (diálogos en prosa, con su manera de hablar y su trasfondo), qué descubren y cómo termina la escena enlazando con la siguiente.
- Respeta el tipo de cada escena: el humor debe hacer gracia, los sobresaltos sorprender, la acción tener ritmo y los combates enemigos, terreno y tensión. No decidas los resultados de las tiradas: cuenta lo previsto («si vencen…»).
- Al final de cada escena, una línea que empiece por «Guía del máster:» con la pista o el objetivo clave y cómo reconducir a los jugadores si se desvían.
- Termina el capítulo con el giro del acto${act == acts.length - 1 ? ' y el desenlace, explicando brevemente cómo cambian los finales posibles según lo que hagan' : ' y un gancho hacia el siguiente capítulo'}.
- Escribe solo el capítulo: sin título general, sin listas y sin comentarios fuera de la historia.''');
    return b.toString();
  }

  static String summarizeRequest(String transcript) => '''
Resume lo ocurrido en esta parte de la partida para la memoria del director: decisiones de los jugadores, PNJ conocidos y su actitud, pistas descubiertas, objetos obtenidos, heridas, deudas, promesas y cabos sueltos. Usa viñetas concisas en español. No inventes nada.

$transcript''';

  static String sessionSummaryRequest(String transcript) => '''
Escribe el resumen de esta sesión de rol en español, en 2-4 párrafos, como el "anteriormente en..." que se leerá al empezar la próxima sesión. Termina con una línea "Situación actual:" que describa dónde están los personajes y qué tienen pendiente.

$transcript''';

  static String transcript(List<ChatMessage> msgs) => msgs
      .where((m) => m.role != MessageRole.system)
      .map((m) => m.role == MessageRole.player ? '[${m.speaker}] ${m.content}' : '[Director] ${m.content}')
      .join('\n\n');

  static String prettyBible(Map<String, dynamic> bible) => const JsonEncoder.withIndent('  ').convert(bible);
}
