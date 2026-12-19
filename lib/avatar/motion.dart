// Movimientos del avatar: cómo se mueven ojos, boca y cuerpo en cada estado
// (en reposo, hablando, pensando) y con cada estado de ánimo. Son los mismos
// movimientos de los estados propios de 9000 tokens (avatar_custom.go,
// customExpression y customBody), con palabras clave en español para
// reconocer el ánimo de lo que dice el personaje.

import 'dart:math' as math;

import 'body.dart';
import 'face.dart';

class Mood {
  const Mood(this.label, this.emoji, this.keywords);
  final String label;
  final String emoji;
  final List<String> keywords;
}

/// Estados de ánimo (id → nombre y palabras clave). El orden importa: gana
/// el primero que encaja.
const moods = <String, Mood>{
  'enfado': Mood('Enfado', '😠', ['maldit', 'te atreves', 'basta', 'furia', 'furios', 'rabia', 'idiota', 'estúpid', 'imbécil', 'cállate', 'largo de aquí', 'enfad', 'ira', 'malnacid', 'pagarás', 'traidor']),
  'miedo': Mood('Miedo', '😨', ['miedo', 'socorro', 'auxilio', 'huid', 'corred', 'no me mates', 'piedad', 'aterr', 'tiembl', 'horror', 'espanto', 'temo', 'temor', 'por favor, no']),
  'tristeza': Mood('Tristeza', '😢', ['triste', 'lloro', 'llorar', 'lágrimas', 'pena', 'lo siento', 'murió', 'muerto', 'perdí', 'perdido', 'desgracia', 'luto', 'ay de mí', 'echo de menos']),
  'sorpresa': Mood('Sorpresa', '😮', ['¿qué?', 'no puede ser', 'increíble', 'imposible', '¡cómo!', 'sorpres', 'vaya', 'cielos', 'por todos los dioses', 'asombr']),
  'alegria': Mood('Alegría', '😄', ['ja, ja', 'jaja', 'alegr', 'feliz', 'magnífico', 'estupendo', 'genial', 'maravillos', 'bienvenid', 'qué bien', 'excelente', 'gracias']),
  'fiesta': Mood('Fiesta', '🎉', ['fiesta', 'brindemos', 'brindis', 'salud', 'celebr', 'victoria', 'hurra', 'a beber', 'cerveza para todos']),
  'amor': Mood('Cariño', '🥰', ['te quiero', 'amor', 'cariño', 'querid', 'mi vida', 'te amo', 'corazón']),
  'orgullo': Mood('Orgullo', '😤', ['soy el mejor', 'nadie como yo', 'mi linaje', 'honor', 'orgull', 'inclinaos', 'arrodíll', 'soy el rey', 'soy la reina']),
  'cansancio': Mood('Cansancio', '😩', ['cansad', 'agotad', 'exhaust', 'sueño', 'no puedo más', 'bostez', 'rendid']),
  'pensativo': Mood('Pensativo', '🤔', ['hmm', 'mmm', 'quizá', 'tal vez', 'déjame pensar', 'me pregunto', 'curioso', 'interesante', 'veamos']),
  'calma': Mood('Calma', '😌', ['tranquil', 'calma', 'paz', 'sosiego', 'respira', 'descansa']),
};

/// Ánimo que encaja con lo que dice el personaje ([extra]: palabras clave
/// propias del personaje, id → lista), o null.
String? guessMood(String text, {Map<String, List<String>> extra = const {}}) {
  final t = ' ${text.toLowerCase()} ';
  for (final e in extra.entries) {
    if (!moods.containsKey(e.key)) continue;
    for (final k in e.value) {
      final kk = k.trim().toLowerCase();
      if (kk.isNotEmpty && t.contains(kk)) return e.key;
    }
  }
  for (final e in moods.entries) {
    for (final k in e.value.keywords) {
      if (t.contains(k)) return e.key;
    }
  }
  return null;
}

double _wave(double t, double dur, double k, double ph) => math.sin(2 * math.pi * k * t / dur + ph);

/// Ojos y boca con un estado de ánimo, en el segundo [t] de un ciclo de [dur].
({double open, double mouth}) moodExpression(String? mood, double t, double dur) {
  var open = blinkAt(t, [.8, dur * .68]);
  var mouth = 0.0;
  switch (mood) {
    case 'alegria':
      mouth = .3 + .15 * (math.sin(2 * math.pi * t / dur * 2)).abs();
    case 'fiesta':
      mouth = .25 + talkAt(t, .6) * .5;
    case 'tristeza':
      open = .55 * blinkAt(t, [1.4, dur * .75]);
    case 'calma':
      open = blinkAt(t, [dur * .5]);
    case 'amor':
      open = .85 * blinkAt(t, [.9, dur * .6]);
      mouth = .18;
    case 'miedo':
      open = blinkAt(t, [.3, .7, 1.2, 1.6]);
    case 'orgullo':
      open = .85 * blinkAt(t, [1.2]);
      mouth = .15;
    case 'sorpresa':
      mouth = .7 * smoothstep(.05, .25, t) * (1 - smoothstep(dur - .5, dur - .1, t));
      open = 1;
    case 'cansancio':
      open = .45 + .2 * math.sin(2 * math.pi * t / dur);
      if (t > dur * .4 && t < dur * .6) open = .1;
    case 'enfado':
      open = .8;
  }
  return (open: open.clamp(0.0, 1.0), mouth: mouth.clamp(0.0, 1.0));
}

/// Cuerpo con un estado de ánimo (sin ánimo: respirar).
BodyPose moodBody(String? mood, double t, double dur) {
  switch (mood) {
    case 'alegria':
      return BodyPose(breath: _wave(t, dur, 2, 0), sway: .6 * _wave(t, dur, 2, 0), tilt: .02 * _wave(t, dur, 2, 1));
    case 'tristeza':
      return BodyPose(breath: .6 * _wave(t, dur, 1, 0), nod: .8, tilt: -.02);
    case 'enfado':
      return BodyPose(breath: 1.5 * _wave(t, dur, 3, 0));
    case 'sorpresa':
      final k = smoothstep(0, .25, t) * (1 - smoothstep(dur - .6, dur, t));
      return BodyPose(breath: 1.2 * k, nod: -.7 * smoothstep(0, .2, t) * (1 - smoothstep(dur - .6, dur, t)));
    case 'calma':
      return BodyPose(breath: 1.2 * _wave(t, dur, 1, 0));
    case 'amor':
      return BodyPose(breath: .7 * _wave(t, dur, 1, 0), tilt: .04, nod: .15);
    case 'miedo':
      return BodyPose(breath: .9 * _wave(t, dur, 4, 0), tilt: .008 * _wave(t, dur, 15, 0), nod: .3);
    case 'orgullo':
      return BodyPose(breath: 1.1 * _wave(t, dur, 1, 0), nod: -.45);
    case 'cansancio':
      return BodyPose(breath: .9 * _wave(t, dur, 1, 0), nod: .5 + .35 * _wave(t, dur, 1, -math.pi / 2), tilt: .03);
    case 'fiesta':
      return BodyPose(breath: _wave(t, dur, 2, 0), sway: _wave(t, dur, 1, 0), tilt: .04 * _wave(t, dur, 1, 0), nod: .2 * _wave(t, dur, 4, 0));
    case 'pensativo':
      return BodyPose(breath: .7 * _wave(t, dur, 1, 0), tilt: .05, nod: -.15);
  }
  return BodyPose(breath: _wave(t, dur, 1, 0), tilt: .012 * _wave(t, dur, 1, 1));
}

/// Parpadeos naturales al azar (cada 2–6 s, a veces dos seguidos).
class Blinker {
  Blinker([math.Random? rnd]) : _rnd = rnd ?? math.Random() {
    _next = .6 + _rnd.nextDouble() * 1.5;
  }
  final math.Random _rnd;
  double _next = 1;
  final List<double> _blinks = [];

  double openAt(double t) {
    if (t > _next) {
      _blinks.add(t);
      if (_rnd.nextDouble() < .2) _blinks.add(t + .32);
      _next = t + 2 + _rnd.nextDouble() * 4;
    }
    _blinks.removeWhere((b) => t - b >= .5);
    var o = 1.0;
    for (final b in _blinks) {
      final dt = (t - b - .09).abs();
      if (dt < .09) o = math.min(o, smoothstep(0, .09, dt));
    }
    return o;
  }
}
