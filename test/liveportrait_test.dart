import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:director_de_rol/avatar/face.dart';
import 'package:director_de_rol/avatar/liveportrait.dart';
import 'package:director_de_rol/avatar/lp_service.dart';
import 'package:director_de_rol/avatar/ort.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// La librería de ONNX Runtime que trae sherpa-onnx (la misma que usa la app).
String? _sherpaOrt() {
  if (!Platform.isLinux) return null;
  final cfg = File(p.join('.dart_tool', 'package_config.json'));
  if (!cfg.existsSync()) return null;
  final pkgs = (jsonDecode(cfg.readAsStringSync()) as Map)['packages'] as List;
  for (final pk in pkgs.cast<Map>()) {
    if (pk['name'] != 'sherpa_onnx_linux') continue;
    final root = Uri.parse(pk['rootUri'] as String);
    final dir = root.isAbsolute ? root.toFilePath() : p.normalize(p.join('.dart_tool', root.toFilePath()));
    final f = p.join(dir, 'linux', 'x64', 'libonnxruntime.so');
    return File(f).existsSync() ? f : null;
  }
  return null;
}

Rgba _solid(int v) {
  final r = Rgba(lpSize);
  r.pix.fillRange(0, r.pix.length, v);
  return r;
}

void main() {
  test('el plan empieza por la cara de reposo y los ojos cerrados', () {
    final basic = lpPlan(moods: false);
    expect(basic.map((f) => f.id), ['neutral', 'neutral_ojos', 'neutral_boca20', 'neutral_boca40', 'neutral_boca65']);
    final all = lpPlan();
    expect(all.length, 5 + (lpExpressions.length - 1) * (2 + lpMoodMouths.length));
    expect(all.map((f) => f.id).toSet().length, all.length);
  });

  test('sin giro, la matriz de rotación es la identidad', () {
    final r = LivePortrait.rotation(0, 0, 0);
    expect(r, [1, 0, 0, 0, 1, 0, 0, 0, 1]);
    // Traspuesta de Rz·Ry·Rx: un giro de 90° de roll.
    final z = LivePortrait.rotation(0, 0, 90);
    expect(z[1], closeTo(1, 1e-9));
    expect(z[3], closeTo(-1, 1e-9));
  });

  test('el recorte rodea la cara', () {
    final c = lpCrop(FaceMarks.typical);
    expect(c.x0, lessThan(FaceMarks.typical.lx));
    expect(c.x0 + c.size, greaterThan(FaceMarks.typical.rx));
    expect(c.y0, lessThan(FaceMarks.typical.ly));
    expect(c.y0 + c.size, greaterThan(FaceMarks.typical.my));
  });

  test('mezcla bocas y parpadeo', () {
    final frames = <String, Rgba>{
      'neutral': _solid(0),
      'neutral_ojos': _solid(200),
      'neutral_boca20': _solid(20),
      'neutral_boca40': _solid(40),
      'neutral_boca65': _solid(65),
    };
    final atlas = LpAtlas(frames, eyeMask(lpSize, FaceMarks.typical));
    final out = Rgba(lpSize);
    atlas.compose(out, null, 0, 1);
    expect(out.pix[0], 0);
    atlas.compose(out, null, 1, 1);
    expect(out.pix[0], 65);
    atlas.compose(out, 'alegria', .3 / .65, 1); // sin caras de ánimo: la de reposo
    expect(out.pix[0], 30);
    // Ojos cerrados: cambia la zona del ojo y no la esquina.
    atlas.compose(out, null, 0, 0);
    expect(out.pix[0], 0);
    final f = FaceMarks.typical;
    final eye = ((f.ly * lpSize).floor() * lpSize + (f.lx * lpSize).floor()) * 4;
    expect(out.pix[eye], greaterThan(150));
  });

  test('pegar la cara funde los bordes', () {
    final base = _solid(0);
    final face = Float32List(3 * 512 * 512)..fillRange(0, 3 * 512 * 512, 1);
    final out = pasteFace(base, face, .25, .25, .5);
    expect(out.pix[0], 0); // fuera del recorte
    expect(out.pix[(128 * lpSize + 128) * 4], 255); // en el centro
    final edge = out.pix[(128 * lpSize + 66) * 4];
    expect(edge, inInclusiveRange(1, 254)); // en el borde, a medias
  });

  final ort = _sherpaOrt();
  test('el ONNX Runtime de la app hace GridSample en 5D (lo usa LivePortrait)', () {
    final o = Ort.open(libraryPath: ort);
    final v = o.version.split('.').map(int.parse).toList();
    expect(v[0] * 100 + v[1], greaterThanOrEqualTo(118));
    final s = o.load(p.join('test', 'fixtures', 'gridsample5d.onnx'), threads: 1);
    final out = s.run({
      'x': OrtTensor(Float32List.fromList([0, 1, 2, 3, 4, 5, 6, 7]), [1, 1, 2, 2, 2]),
      'grid': OrtTensor(Float32List(3), [1, 1, 1, 1, 3]),
    }, ['y']);
    s.close();
    expect(out.single.single, closeTo(3.5, 1e-5));
  }, skip: ort == null ? 'sin la librería de sherpa-onnx para Linux' : false);

  // Prueba completa con los modelos de verdad (540 MB): LP_MODELS=carpeta.
  final models = Platform.environment['LP_MODELS'];
  test('prepara la cara de reposo de un retrato en segundo plano', () async {
    final cache = Directory.systemTemp.createTempSync('lp');
    var changes = 0;
    final lp = LpAvatars(modelDir: models!, cacheDir: cache.path, onChange: () => changes++);
    expect(lp.modelsReady, isTrue);
    final src = File('assets/base/imagenes/retratos/mercader_m.jpg');
    const face = FaceMarks(lx: .50, ly: .37, rx: .645, ry: .36, mx: .585, my: .55);
    final dir = lp.atlasDir(1, 'mercader', src, face, false);
    expect(await lp.atlas(dir, src, face, moods: false), isNull); // aún nada
    while (!lp.isComplete(dir)) {
      expect(lp.progressOf(dir)?.error, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    final atlas = await lp.atlas(dir, src, face, moods: false);
    expect(atlas!.frames.length, 5);
    expect(changes, greaterThan(5));
  }, skip: models == null || ort == null ? 'sin LP_MODELS' : false, timeout: const Timeout(Duration(minutes: 10)));
}
