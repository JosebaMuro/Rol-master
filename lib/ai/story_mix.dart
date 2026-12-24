import 'dart:math';

/// Un tipo de escena que puede aparecer en una historia.
class SceneType {
  const SceneType(this.id, this.name, this.guide);
  final String id;
  final String name;

  /// Qué significa este tipo de escena, para el prompt.
  final String guide;
}

/// Una escena planificada: su tipo y su papel en la estructura.
class PlannedScene {
  const PlannedScene(this.type, {this.climax = false});
  final String type;
  final bool climax;

  Map<String, dynamic> toJson() => {'tipo': type, if (climax) 'climax': true};
}

/// Plan de un acto: en qué parte de la historia cae y qué escenas tiene.
class PlannedAct {
  const PlannedAct(this.phase, this.scenes);

  /// 'inicio', 'nudo', 'final' o una combinación («inicio y nudo»…).
  final String phase;
  final List<PlannedScene> scenes;

  Map<String, dynamic> toJson() => {'fase': phase, 'escenas': [for (final s in scenes) s.toJson()]};
}

/// Mezcla de escenas sorteada para una campaña.
///
/// El reparto se decide aquí, en código y al azar, y no lo deja a la IA: así
/// cada campaña tiene su propio ritmo (unas tiran a la intriga, otras al
/// combate o al humor) sin que el modelo caiga siempre en la misma fórmula.
/// Toda historia lleva al menos una escena de humor, un sobresalto, una de
/// acción y un combate, y su estructura de inicio, nudo y final.
class StoryMix {
  StoryMix({required this.seed, required this.weights, required this.acts, required this.ingredients});

  static const types = [
    SceneType('humor', 'Humor',
        'un momento cómico: un PNJ excéntrico, un malentendido, una situación absurda o un fracaso divertido, sin romper la historia'),
    SceneType('sobresalto', 'Sobresalto',
        'un susto o una sorpresa que corta la respiración: emboscada, aparición, traición o revelación inesperada'),
    SceneType('accion', 'Acción',
        'movimiento y riesgo sin ser una pelea: persecución, huida, carrera contrarreloj, derrumbe, escalada o infiltración'),
    SceneType('combate', 'Combate',
        'un enfrentamiento armado con enemigos concretos, terreno interesante y algo en juego más allá de sobrevivir'),
    SceneType('intriga', 'Intriga',
        'investigar, seguir pistas, descubrir mentiras y atar cabos'),
    SceneType('drama', 'Drama',
        'escena social o emotiva: negociación, dilema moral, confesión, pérdida o vínculo con un PNJ'),
    SceneType('exploracion', 'Exploración',
        'descubrir un lugar: maravillas, peligros naturales, trampas, secretos del escenario'),
  ];

  /// Tipos que toda historia debe contener al menos una vez.
  static const required = ['humor', 'sobresalto', 'accion', 'combate'];

  /// Tipos que pueden cerrar la historia como clímax.
  static const climaxTypes = ['combate', 'accion', 'drama', 'sobresalto'];

  /// Elementos sorpresa: se sortean dos por campaña para que no se parezcan.
  static const ingredientPool = [
    'un aliado que resulta ser un traidor (con pistas previas)',
    'una cuenta atrás: si no actúan a tiempo, algo se pierde para siempre',
    'un PNJ cómico que acaba siendo clave en el desenlace',
    'un objeto maldito o con voluntad propia',
    'un enemigo que pide ayuda al grupo a mitad de la historia',
    'un lugar que cambia o se mueve',
    'una profecía o rumor que es falso, o verdad a medias',
    'un rival que busca lo mismo que el grupo',
    'un inocente al que hay que proteger y que complica todo',
    'una fiesta, mercado o celebración que se tuerce',
    'un duelo de ingenio o de palabras en vez de espadas',
    'una criatura que parece monstruosa pero no es el enemigo',
    'una deuda del pasado de uno de los personajes que vuelve',
    'una elección imposible entre dos cosas valiosas',
    'el villano y el grupo se ven obligados a colaborar un momento',
    'un viaje con un medio de transporte peculiar',
    'un mensaje o mapa incompleto que se va completando',
    'una tormenta, plaga o catástrofe que cambia las reglas',
    'un PNJ que miente por una buena razón',
    'un tesoro que no es lo que parece',
  ];

  static SceneType typeOf(String id) => types.firstWhere((t) => t.id == id, orElse: () => types.first);

  final int seed;

  /// Peso (0–1, suman 1) de cada tipo de escena.
  final Map<String, double> weights;
  final List<PlannedAct> acts;
  final List<String> ingredients;

  /// Peso máximo y mínimo de un tipo: ninguno domina ni desaparece.
  static const maxWeight = 0.27;
  static const minWeight = 0.05;

  /// Acción y combate juntos no pasan de aquí, para que no sea una sucesión de peleas.
  static const maxPhysical = 0.42;

  /// Sortea una mezcla nueva. Con la misma [seed] sale la misma.
  /// [totalScenes] fija el número total de escenas (one-shot); si no, se
  /// sortean 3–5 por acto.
  factory StoryMix.roll({required int acts, int? seed, int? totalScenes}) {
    final s = seed ?? Random().nextInt(1 << 31);
    final r = Random(s);
    final weights = _rollWeights(r);
    final plan = _rollPlan(r, max(1, acts), weights, totalScenes: totalScenes);
    final pool = [...ingredientPool]..shuffle(r);
    return StoryMix(seed: s, weights: weights, acts: plan, ingredients: pool.take(2).toList());
  }

  static bool _ok(Map<String, double> w) =>
      w.values.every((v) => v >= minWeight && v <= maxWeight) && w['accion']! + w['combate']! <= maxPhysical;

  /// Pesos al azar (Dirichlet(2)) dentro de [minWeight]–[maxWeight] y con
  /// acción + combate ≤ [maxPhysical]. Se sortea hasta que cumple; si no,
  /// se recorta.
  static Map<String, double> _rollWeights(Random r) {
    double gamma2() => -log(1 - r.nextDouble()) - log(1 - r.nextDouble());
    var w = <String, double>{};
    for (var i = 0; i < 500; i++) {
      w = _normalize({for (final t in types) t.id: gamma2()});
      if (_ok(w)) return w;
    }
    for (var i = 0; i < 20; i++) {
      final over = w.entries.where((e) => e.value > maxWeight + 1e-9 || e.value < minWeight - 1e-9);
      if (over.isEmpty) break;
      final fixed = {for (final e in w.entries) e.key: e.value.clamp(minWeight, maxWeight)};
      // Reparte lo que sobra o falta entre los que están dentro del rango.
      final free = fixed.entries.where((e) => e.value > minWeight && e.value < maxWeight).map((e) => e.key).toList();
      final total = fixed.values.fold(0.0, (a, b) => a + b);
      final diff = 1 - total;
      if (free.isEmpty) {
        w = _normalize(fixed);
        break;
      }
      final freeSum = free.fold(0.0, (a, k) => a + fixed[k]!);
      w = {for (final e in fixed.entries) e.key: free.contains(e.key) ? e.value + diff * e.value / freeSum : e.value};
    }
    return w;
  }

  static Map<String, double> _normalize(Map<String, double> m) {
    final sum = m.values.fold(0.0, (a, b) => a + b);
    return {for (final e in m.entries) e.key: e.value / sum};
  }

  static List<String> _phases(int acts) {
    if (acts == 1) return ['inicio, nudo y final'];
    if (acts == 2) return ['inicio', 'nudo y final'];
    return [for (var i = 0; i < acts; i++) i == 0 ? 'inicio' : (i == acts - 1 ? 'final' : 'nudo')];
  }

  static String _pick(Random r, Map<String, double> w, {Iterable<String>? only}) {
    final entries = w.entries.where((e) => only == null || only.contains(e.key)).toList();
    final sum = entries.fold(0.0, (a, e) => a + e.value);
    var x = r.nextDouble() * sum;
    for (final e in entries) {
      x -= e.value;
      if (x <= 0) return e.key;
    }
    return entries.last.key;
  }

  /// Reparte [total] escenas entre [acts] actos: lo que sobra va primero a
  /// los actos centrales (el nudo) y luego al final.
  static List<int> splitScenes(int total, int acts) {
    final counts = List<int>.filled(acts, total ~/ acts);
    var rest = total - counts.fold(0, (a, b) => a + b);
    final order = [for (var i = 1; i < acts - 1; i++) i, if (acts > 1) acts - 1, 0];
    for (var k = 0; rest > 0; k++, rest--) {
      counts[order[k % order.length]]++;
    }
    return counts;
  }

  static List<PlannedAct> _rollPlan(Random r, int acts, Map<String, double> w, {int? totalScenes}) {
    final phases = _phases(acts);
    // Escenas por acto: 3–5 (5–7 si sólo hay un acto), o el total pedido.
    final counts = totalScenes != null
        ? splitScenes(max(totalScenes, max(acts, required.length + 1)), acts)
        : [for (var i = 0; i < acts; i++) acts == 1 ? 5 + r.nextInt(3) : 3 + r.nextInt(3)];
    final total = counts.fold(0, (a, b) => a + b);
    final slots = List<String?>.filled(total, null);

    // El clímax cierra el último acto.
    final climax = _pick(r, w, only: climaxTypes);
    slots[total - 1] = climax;

    // Un hueco al azar para cada tipo obligatorio que aún no esté.
    final free = [for (var i = 0; i < total - 1; i++) i]..shuffle(r);
    for (final t in required) {
      if (slots.contains(t)) continue;
      slots[free.removeLast()] = t;
    }

    // El resto según los pesos, sin repetir el mismo tipo tres veces seguidas.
    for (var i = 0; i < total; i++) {
      if (slots[i] != null) continue;
      String t = _pick(r, w);
      for (var tries = 0; tries < 8; tries++) {
        final prev1 = i > 0 ? slots[i - 1] : null;
        final prev2 = i > 1 ? slots[i - 2] : null;
        final next = i + 1 < total ? slots[i + 1] : null;
        if ((t == prev1 && t == prev2) || (t == prev1 && t == next)) {
          t = _pick(r, w);
        } else {
          break;
        }
      }
      slots[i] = t;
    }

    final out = <PlannedAct>[];
    var k = 0;
    for (var a = 0; a < acts; a++) {
      final scenes = <PlannedScene>[];
      for (var j = 0; j < counts[a]; j++, k++) {
        scenes.add(PlannedScene(slots[k]!, climax: k == total - 1));
      }
      out.add(PlannedAct(phases[a], scenes));
    }
    return out;
  }

  /// Porcentajes legibles, del mayor al menor: «Intriga 24 %, Humor 18 %…».
  String weightsText() {
    final sorted = weights.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return sorted.map((e) => '${typeOf(e.key).name} ${(e.value * 100).round()} %').join(', ');
  }

  /// Instrucciones para el creador de campañas.
  String promptBlock() {
    final b = StringBuffer();
    b.writeln('ESTRUCTURA Y RITMO (sorteados para esta campaña; respétalos):');
    b.writeln('- La historia tiene INICIO (presentación, gancho y primer conflicto), NUDO (complicaciones, giros y '
        'escalada) y FINAL (clímax y desenlace con consecuencias). Cada acto indica su "phase".');
    b.writeln('- Reparto de tipos de escena de esta campaña: ${weightsText()}. No conviertas la historia en una '
        'comedia ni en una sucesión de peleas: sigue este reparto.');
    b.writeln('- Escenas que debe tener cada acto, en este orden (en "scenes", con "type" exactamente igual):');
    for (var i = 0; i < acts.length; i++) {
      final a = acts[i];
      final list = [
        for (final s in a.scenes) '${s.type}${s.climax ? ' (CLÍMAX de la historia)' : ''}',
      ].join(', ');
      b.writeln('  Acto ${i + 1} (${a.phase}): $list');
    }
    b.writeln('- Qué es cada tipo:');
    for (final t in types) {
      b.writeln('  · ${t.id}: ${t.guide}.');
    }
    b.writeln('- Incluye estos elementos sorpresa: ${ingredients.join('; ')}.');
    return b.toString();
  }

  Map<String, dynamic> toJson() => {
        'semilla': seed,
        'pesos': {for (final e in weights.entries) e.key: double.parse(e.value.toStringAsFixed(3))},
        'actos': [for (final a in acts) a.toJson()],
        'ingredientes': ingredients,
      };

  static StoryMix? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      final w = (j['pesos'] as Map).map((k, v) => MapEntry('$k', (v as num).toDouble()));
      final acts = [
        for (final a in (j['actos'] as List? ?? const []).whereType<Map>())
          PlannedAct('${a['fase'] ?? ''}', [
            for (final s in (a['escenas'] as List? ?? const []).whereType<Map>())
              PlannedScene('${s['tipo']}', climax: s['climax'] == true),
          ]),
      ];
      return StoryMix(
        seed: (j['semilla'] as num?)?.toInt() ?? 0,
        weights: w,
        acts: acts,
        ingredients: [for (final e in (j['ingredientes'] as List? ?? const [])) '$e'],
      );
    } catch (_) {
      return null;
    }
  }
}
