import '../core/models.dart';

/// Duración prevista de un one-shot: cuántas escenas se planean y cuántos
/// turnos de los jugadores caben, más o menos, en la sesión.
class OneShotLength {
  const OneShotLength(this.id, this.name, this.hours, this.scenes, this.turns);
  final String id;
  final String name;
  final String hours;
  final int scenes;
  final int turns;
}

/// Partidas «one-shot»: aventuras autoconclusivas que empiezan y terminan en
/// una sola sesión. Se guardan como una campaña normal con
/// bible['formato'] = 'oneshot' y bible['duracion'] = id de [OneShotLength].
class OneShot {
  static const formatKey = 'formato';
  static const formatValue = 'oneshot';
  static const lengthKey = 'duracion';
  static const pregensKey = 'pregens';

  /// Siempre tres actos cortos: inicio, nudo y final.
  static const acts = 3;

  static const lengths = [
    OneShotLength('corta', 'Corta', '≈ 2 horas', 5, 25),
    OneShotLength('normal', 'Normal', '3–4 horas', 7, 40),
    OneShotLength('larga', 'Larga', '5–6 horas', 9, 60),
  ];

  static OneShotLength lengthOf(Object? id) => lengths.firstWhere((l) => l.id == '$id', orElse: () => lengths[1]);

  static bool isOneShot(Map<String, dynamic> bible) => bible[formatKey] == formatValue;

  /// Marca la biblia como one-shot.
  static void mark(Map<String, dynamic> bible, OneShotLength length) {
    bible[formatKey] = formatValue;
    bible[lengthKey] = length.id;
  }

  /// Rellena el personaje de los jugadores que no traían uno con los
  /// pregenerados que inventó la IA (por nombre de jugador o, si no, en orden).
  /// Devuelve true si cambió algún jugador.
  static bool applyPregens(Map<String, dynamic> bible, List<CampaignPlayer> players) {
    final pregens = [
      for (final p in (bible[pregensKey] as List? ?? const []).whereType<Map>())
        if ('${p['name'] ?? ''}'.trim().isNotEmpty) p,
    ];
    if (pregens.isEmpty) return false;
    final used = <Map>{};
    var changed = false;
    String norm(Object? s) => '${s ?? ''}'.trim().toLowerCase();
    for (final pl in players) {
      if (pl.characterName.trim().isNotEmpty) {
        // Si ya tiene personaje, se aparta el pregenerado que fuera para él.
        used.addAll(pregens.where((g) => norm(g['player']) == norm(pl.playerName)));
        continue;
      }
      final mine = pregens.where((g) => !used.contains(g) && norm(g['player']) == norm(pl.playerName));
      final g = mine.isNotEmpty ? mine.first : pregens.where((g) => !used.contains(g)).firstOrNull;
      if (g == null) continue;
      used.add(g);
      pl.characterName = '${g['name']}'.trim();
      if (pl.characterSheet.trim().isEmpty) {
        pl.characterSheet = [
          '${g['concept'] ?? ''}'.trim(),
          '${g['sheet'] ?? ''}'.trim(),
          if ('${g['hook'] ?? ''}'.trim().isNotEmpty) 'Por qué está aquí: ${'${g['hook']}'.trim()}',
        ].where((e) => e.isNotEmpty).join('. ');
      }
      changed = true;
    }
    return changed;
  }

  /// Instrucciones de ritmo para el director según lo que llevan jugado.
  static String pacing(Campaign c, int playerTurns) {
    final l = lengthOf(c.bible[lengthKey]);
    final b = StringBuffer();
    b.writeln('=== FORMATO ONE-SHOT (aventura autoconclusiva) ===');
    b.writeln('Esta partida se juega ENTERA en una sola sesión de ${l.hours} (unos ${l.turns} turnos de los jugadores). '
        'Debe terminar hoy con un final completo: clímax, desenlace y un breve epílogo de cada personaje. '
        'No dejes tramas abiertas para «otra sesión».');
    b.writeln('Turnos jugados: $playerTurns de unos ${l.turns}. Acto actual: ${c.currentAct + 1} de ${c.acts.isEmpty ? acts : c.acts.length}.');
    final f = playerTurns / l.turns;
    if (f < 0.35) {
      b.writeln('Ritmo: arranque. Ve al grano, deja claro el objetivo y las primeras pistas; nada de rodeos.');
    } else if (f < 0.7) {
      b.writeln('Ritmo: nudo. Complica, revela el giro y empuja hacia el final; resume los viajes y las esperas.');
    } else if (f < 0.9) {
      b.writeln('Ritmo: hay que llegar al CLÍMAX ya. Si aún no estáis en el último acto, haz que los acontecimientos '
          'precipiten la confrontación final ([[acto: ${c.acts.isEmpty ? acts : c.acts.length}]]).');
    } else {
      b.writeln('Ritmo: TIEMPO CASI AGOTADO. Resuelve el clímax en esta respuesta o la siguiente y cierra la '
          'historia con el desenlace y el epílogo de cada personaje. Cuando termine, dilo claramente: «FIN».');
    }
    return b.toString();
  }
}
