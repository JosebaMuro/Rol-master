import 'dart:io';
import 'dart:math' as math;

import 'package:director_de_rol/avatar/body.dart';
import 'package:director_de_rol/avatar/face.dart';
import 'package:director_de_rol/avatar/avatar_service.dart';
import 'package:director_de_rol/avatar/motion.dart';
import 'package:director_de_rol/voice/voice_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Rgba _square(String path, [int n = 256]) => squareBase(img.decodeImage(File(path).readAsBytesSync())!, n);

int _diff(Rgba a, Rgba b) {
  var d = 0;
  for (var i = 0; i < a.pix.length; i++) {
    if ((a.pix[i] - b.pix[i]).abs() > 8) d++;
  }
  return d;
}

void main() {
  setUpAll(() {
    loadCascades(File('assets/avatar/facefinder').readAsBytesSync(), File('assets/avatar/puploc').readAsBytesSync());
  });

  test('detecta la cara en la mayoría de retratos de la biblioteca base', () {
    final files = Directory('assets/base/imagenes/retratos').listSync().whereType<File>().where((f) => f.path.endsWith('.jpg')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    var found = 0;
    for (final f in files) {
      final face = detectFace(_square(f.path, 512));
      if (face != null) {
        found++;
        expect(face.valid, isTrue);
        // Ojos por encima de la boca y la cara dentro del cuadro.
        expect(face.my, greaterThan(face.ly));
        expect(face.lx, lessThan(face.rx));
      }
    }
    // ignore: avoid_print
    print('caras encontradas: $found de ${files.length}');
    expect(found, greaterThan(files.length * 0.6));
  });

  test('parpadear y abrir la boca cambian solo la zona de la cara', () {
    final base = _square('assets/base/imagenes/retratos/bardo_m.jpg');
    final face = detectFace(base) ?? FaceMarks.typical;
    final out = Rgba(base.n);
    faceFrame(out, base, face, 1, 0);
    expect(_diff(out, base), 0);
    faceFrame(out, base, face, 0, 0);
    final blink = _diff(out, base);
    expect(blink, greaterThan(20));
    faceFrame(out, base, face, 1, .8);
    expect(_diff(out, base), greaterThan(20));
    // Las esquinas no cambian.
    for (final i in [0, (base.n - 1) * 4, base.pix.length - 4]) {
      expect(out.pix[i], base.pix[i]);
    }
  });

  test('al respirar el fondo y los bordes se quedan quietos', () {
    final base = _square('assets/base/imagenes/retratos/guerrero_m.jpg', 160);
    final face = detectFace(base) ?? FaceMarks.typical;
    final bf = BodyField.forImage(base, face);
    final m = bf.mask!;
    final area = m.where((v) => v > .5).length / m.length;
    expect(area, inInclusiveRange(.04, .97));
    final out = Rgba(base.n);
    bf.warp(out, base, const BodyPose(breath: 1, nod: .5, tilt: .03));
    expect(_diff(out, base), greaterThan(50));
    // Fila de arriba y de abajo intactas.
    for (var x = 0; x < base.n; x++) {
      for (final y in [0, base.n - 1]) {
        expect(out.pix[(y * base.n + x) * 4], base.pix[(y * base.n + x) * 4]);
      }
    }
    // Un punto claramente de fondo (silueta ~0) no se mueve.
    var bg = -1;
    for (var i = 0; i < m.length; i++) {
      if (m[i] == 0 && i ~/ base.n > 20 && i ~/ base.n < base.n - 20) {
        bg = i;
        break;
      }
    }
    if (bg >= 0) expect(out.pix[bg * 4], base.pix[bg * 4]);
  });

  test('los estados de ánimo se reconocen por palabras', () {
    expect(guessMood('¡Maldito seas! ¿Cómo te atreves?'), 'enfado');
    expect(guessMood('Ja, ja, ¡qué alegría verte de nuevo!'), 'alegria');
    expect(guessMood('Tengo miedo, algo se mueve ahí abajo'), 'miedo');
    expect(guessMood('Buenos días, viajero.'), isNull);
  });

  test('las expresiones dan valores en rango', () {
    for (final mood in moods.keys) {
      for (var t = 0.0; t < 6; t += .1) {
        final e = moodExpression(mood, t, 4);
        expect(e.open, inInclusiveRange(0, 1));
        expect(e.mouth, inInclusiveRange(0, 1));
        final b = moodBody(mood, t, 4);
        expect(b.breath.abs(), lessThan(2));
        expect(b.tilt.abs(), lessThan(math.pi / 8));
      }
    }
  });
  test('la envolvente del WAV abre la boca con el sonido y la cierra en silencio', () {
    final env = VoiceService.wavEnvelope(VoiceService.toneWav(ms: 400));
    expect(env.length, inInclusiveRange(19, 21));
    expect(env[10], greaterThan(.9));
    expect(VoiceService.wavEnvelope(VoiceService.toneWav(ms: 200, freq: 0)).every((v) => v == 0), isTrue);
  });

  test('los ajustes del avatar se guardan y se leen igual', () {
    final cfg = AvatarConfig(
      face: const FaceMarks(lx: .4, ly: .4, rx: .6, ry: .41, mx: .5, my: .6, source: 'manual'),
      animated: false,
      mood: 'enfado',
      keywords: {'alegria': ['hidromiel']},
    );
    final back = AvatarConfig.fromJson(cfg.toJson());
    expect(back.face, cfg.face);
    expect(back.animated, isFalse);
    expect(back.mood, 'enfado');
    expect(guessMood('¡Más hidromiel!', extra: back.keywords), 'alegria');
    expect(AvatarConfig.fromJson(null).animated, isTrue);
  });
}
