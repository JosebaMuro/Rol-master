// Avatares con IA local: LivePortrait (KwaiVGI, licencia MIT) exportado a
// ONNX y ejecutado con el ONNX Runtime que ya trae la app (ver ort.dart).
//
// LivePortrait anima una foto copiando los gestos de un vídeo, pero también
// trae unos «módulos de reajuste» que abren o cierran los ojos y la boca a la
// medida que se le pida, y deja girar la cabeza o cambiar la expresión
// moviendo sus puntos clave. Eso es lo que se usa aquí: no hace falta vídeo
// ni un modelo de audio a movimiento.
//
// En un PC sin gráfica cada fotograma tarda unos segundos (más en el móvil),
// así que no se anima en directo: la primera vez se prepara un «atlas» de
// cada personaje (boca en varias aperturas, ojos cerrados y la cara de cada
// estado de ánimo) y se guarda en la carpeta de datos. Al hablar, la app
// mezcla esos fotogramas siguiendo el volumen de la voz, igual que hace el
// avatar clásico, y el cuerpo respira y cabecea con body.dart.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'face.dart';
import 'ort.dart';

/// Un fichero de los modelos de LivePortrait.
class LpModelFile {
  const LpModelFile(this.name, this.bytes);
  final String name;
  final int bytes;

  String get url => 'https://huggingface.co/warmshao/FasterLivePortrait/resolve/main/liveportrait_onnx/$name';
}

/// Modelos que hacen falta (unos 540 MB en total). Se descargan aparte: no van
/// dentro del APK ni del instalador.
const lpModelFiles = <LpModelFile>[
  LpModelFile('appearance_feature_extractor.onnx', 3355896),
  LpModelFile('motion_extractor.onnx', 112648514),
  LpModelFile('stitching.onnx', 182363),
  LpModelFile('stitching_eye.onnx', 580926),
  LpModelFile('stitching_lip.onnx', 150609),
  LpModelFile('warping_spade.onnx', 421233096),
];

int get lpModelBytes => lpModelFiles.fold(0, (a, f) => a + f.bytes);

/// Si los modelos están completos en [dir].
bool lpModelsReady(String dir) {
  for (final f in lpModelFiles) {
    final file = File(p.join(dir, f.name));
    if (!file.existsSync() || file.lengthSync() != f.bytes) return false;
  }
  return true;
}

/// Cambia cuando cambia la forma de preparar el atlas (para rehacerlos).
const lpAtlasVersion = 1;

/// Tamaño del avatar (el mismo que el del avatar clásico).
const lpSize = 256;

/// Expresión de la cara: sonrisa, cejas (+ arriba, − fruncidas), apertura
/// de ojos (null = la del retrato), boca entreabierta y giro de cabeza en
/// grados. Los gestos son los del editor de expresiones de LivePortrait.
class LpExpression {
  const LpExpression({this.smile = 0, this.brow = 0, this.eye, this.lip, this.pitch = 0, this.yaw = 0, this.roll = 0});
  final double smile, brow;
  final double? eye, lip;
  final double pitch, yaw, roll;
}

/// La cara de cada estado de ánimo (los de motion.dart). 'neutral' es la de
/// reposo, la que se prepara primero.
const lpExpressions = <String, LpExpression>{
  'neutral': LpExpression(),
  'alegria': LpExpression(smile: 1.3),
  'fiesta': LpExpression(smile: 1.3, lip: .2),
  'amor': LpExpression(smile: .8, eye: .3),
  'orgullo': LpExpression(smile: .3, pitch: -5),
  'enfado': LpExpression(brow: -28, smile: -.3),
  'miedo': LpExpression(brow: 16, eye: .5, smile: -.3),
  'tristeza': LpExpression(brow: 8, smile: -.3, eye: .28, pitch: 5),
  'sorpresa': LpExpression(brow: 20, eye: .55, lip: .3),
  'cansancio': LpExpression(eye: .2, smile: -.2, pitch: 4),
  'pensativo': LpExpression(brow: -6, eye: .3, roll: 4),
  'calma': LpExpression(smile: .3, eye: .3),
};

/// Un fotograma del atlas: [mood] con la boca en [mouth] (0 = la de la
/// expresión) o con los ojos cerrados ([blink]).
class LpFrame {
  const LpFrame(this.mood, this.mouth, {this.blink = false});
  final String mood;
  final double mouth;
  final bool blink;

  String get id => blink ? '${mood}_ojos' : (mouth == 0 ? mood : '${mood}_boca${(mouth * 100).round()}');
}

/// Aperturas de boca de cada expresión (además de la de reposo).
const lpNeutralMouths = [.2, .4, .65];
const lpMoodMouths = [.35, .65];

/// Fotogramas a preparar, en orden: primero la cara de reposo (en cuanto
/// está, el avatar ya habla y parpadea) y luego cada ánimo.
List<LpFrame> lpPlan({bool moods = true}) => [
      for (final e in lpExpressions.keys)
        if (e == 'neutral' || moods) ...[
          LpFrame(e, 0),
          LpFrame(e, 0, blink: true),
          for (final m in e == 'neutral' ? lpNeutralMouths : lpMoodMouths) LpFrame(e, m),
        ],
    ];

/// Recorte de la cara (en fracciones del retrato cuadrado) que se le da a
/// LivePortrait: centrado entre ojos y boca, como el de su detector.
({double x0, double y0, double size}) lpCrop(FaceMarks f) {
  final ex = (f.lx + f.rx) / 2, ey = (f.ly + f.ry) / 2;
  final cx = (ex + f.mx) / 2, cy = (ey + f.my) / 2;
  final mouthDrop = math.sqrt((f.mx - ex) * (f.mx - ex) + (f.my - ey) * (f.my - ey));
  final size = math.max(4.6 * f.iod, 3.6 * mouthDrop).clamp(.18, 1.6);
  return (x0: cx - size / 2, y0: cy - size / 2, size: size);
}

// ------------------------------------------------------------ el modelo

/// Lo que se saca una vez del retrato.
class LpSource {
  LpSource(this.feature, this.kp, this.exp, this.t, this.scale, this.pitch, this.yaw, this.roll, this.xs);

  /// Volumen de apariencia (1×32×16×64×64).
  final Float32List feature;

  /// Puntos clave canónicos, expresión (21×3) y traslación.
  final Float64List kp, exp, t;
  final double scale, pitch, yaw, roll;

  /// Puntos clave del retrato ya colocados (21×3).
  final Float32List xs;
}

class LivePortrait {
  LivePortrait(this.ort, this.dir, {this.threads = 0});

  final Ort ort;
  final String dir;
  final int threads;
  final Map<String, OrtSession> _s = {};

  OrtSession _m(String name) => _s.putIfAbsent(name, () => ort.load(p.join(dir, '$name.onnx'), threads: threads));

  void close() {
    for (final s in _s.values) {
      s.close();
    }
    _s.clear();
  }

  static double _degrees(Float32List bins) {
    var mx = -double.infinity;
    for (final v in bins) {
      mx = math.max(mx, v);
    }
    var sum = 0.0, acc = 0.0;
    for (var i = 0; i < bins.length; i++) {
      final e = math.exp(bins[i] - mx);
      sum += e;
      acc += e * i;
    }
    return acc / sum * 3 - 97.5;
  }

  /// Matriz de giro (ya traspuesta, como la usa LivePortrait) en grados.
  static List<double> rotation(double pitch, double yaw, double roll) {
    final x = pitch * math.pi / 180, y = yaw * math.pi / 180, z = roll * math.pi / 180;
    final cx = math.cos(x), sx = math.sin(x), cy = math.cos(y), sy = math.sin(y), cz = math.cos(z), sz = math.sin(z);
    final rx = [1.0, 0.0, 0.0, 0.0, cx, -sx, 0.0, sx, cx];
    final ry = [cy, 0.0, sy, 0.0, 1.0, 0.0, -sy, 0.0, cy];
    final rz = [cz, -sz, 0.0, sz, cz, 0.0, 0.0, 0.0, 1.0];
    List<double> mul(List<double> a, List<double> b) => [
          for (var i = 0; i < 3; i++)
            for (var j = 0; j < 3; j++) a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j],
        ];
    final r = mul(mul(rz, ry), rx);
    return [for (var i = 0; i < 3; i++) for (var j = 0; j < 3; j++) r[j * 3 + i]];
  }

  static Float32List _place(Float64List kp, Float64List exp, Float64List t, double scale, List<double> r) {
    final out = Float32List(63);
    for (var i = 0; i < 21; i++) {
      for (var j = 0; j < 3; j++) {
        var v = kp[i * 3] * r[j] + kp[i * 3 + 1] * r[3 + j] + kp[i * 3 + 2] * r[6 + j] + exp[i * 3 + j];
        v *= scale;
        if (j < 2) v += t[j];
        out[i * 3 + j] = v;
      }
    }
    return out;
  }

  /// [rgb]: cara recortada de 256×256, RGB intercalado (0–255).
  LpSource prepare(Uint8List rgb) {
    const n = 256 * 256;
    final chw = Float32List(3 * n);
    for (var i = 0; i < n; i++) {
      chw[i] = rgb[i * 3] / 255;
      chw[n + i] = rgb[i * 3 + 1] / 255;
      chw[2 * n + i] = rgb[i * 3 + 2] / 255;
    }
    final input = {'img': OrtTensor(chw, [1, 3, 256, 256])};
    final feature = _m('appearance_feature_extractor').run(input, ['output'])[0];
    final m = _m('motion_extractor').run(input, ['pitch', 'yaw', 'roll', 't', 'exp', 'scale', 'kp']);
    final pitch = _degrees(m[0]), yaw = _degrees(m[1]), roll = _degrees(m[2]);
    final t = Float64List.fromList(m[3]);
    final exp = Float64List.fromList(m[4]);
    final scale = m[5][0].toDouble();
    final kp = Float64List.fromList(m[6]);
    final xs = _place(kp, exp, t, scale, rotation(pitch, yaw, roll));
    return LpSource(feature, kp, exp, t, scale, pitch, yaw, roll, xs);
  }

  /// Gestos del editor de expresiones de LivePortrait sobre los puntos 0–20.
  static Float64List expressionDelta(Float64List exp, LpExpression e) {
    final d = Float64List.fromList(exp);
    void add(int k, int axis, double v) => d[k * 3 + axis] += v;
    final s = e.smile;
    if (s != 0) {
      add(20, 1, s * -0.01);
      add(14, 1, s * -0.02);
      add(17, 1, s * 0.0065);
      add(17, 2, s * 0.003);
      add(13, 1, s * -0.00275);
      add(16, 1, s * -0.00275);
      add(3, 1, s * -0.0035);
      add(7, 1, s * -0.0035);
    }
    final b = e.brow;
    if (b > 0) {
      add(1, 1, b * 0.001);
      add(2, 1, b * -0.001);
    } else if (b < 0) {
      add(1, 0, b * -0.001);
      add(2, 0, b * 0.001);
      add(1, 1, b * 0.0003);
      add(2, 1, b * -0.0003);
    }
    return d;
  }

  /// Dibuja la cara con la expresión [e], la boca abierta a [lip] y los ojos
  /// a [eye] (null = los de la expresión). Devuelve 3×512×512 (0–1).
  Float32List render(LpSource s, LpExpression e, {double? lip, double? eye}) {
    final r = rotation(s.pitch + e.pitch, s.yaw + e.yaw, s.roll + e.roll);
    final xd = _place(s.kp, expressionDelta(s.exp, e), s.t, s.scale, r);
    final eyeTarget = eye ?? e.eye;
    if (eyeTarget != null) {
      final input = Float32List(66)
        ..setAll(0, s.xs)
        ..[63] = .35
        ..[64] = .35
        ..[65] = eyeTarget;
      final d = _m('stitching_eye').run({'input': OrtTensor(input, [1, 66])}, ['output'])[0];
      for (var i = 0; i < 63; i++) {
        xd[i] += d[i];
      }
    }
    final lipTarget = lip ?? e.lip;
    if (lipTarget != null) {
      final input = Float32List(65)
        ..setAll(0, s.xs)
        ..[63] = .05
        ..[64] = lipTarget;
      final d = _m('stitching_lip').run({'input': OrtTensor(input, [1, 65])}, ['output'])[0];
      for (var i = 0; i < 63; i++) {
        xd[i] += d[i];
      }
    }
    // Costura: que la cabeza encaje con los hombros y el fondo del retrato.
    final st = Float32List(126)
      ..setAll(0, s.xs)
      ..setAll(63, xd);
    final d = _m('stitching').run({'input': OrtTensor(st, [1, 126])}, ['output'])[0];
    for (var i = 0; i < 21; i++) {
      xd[i * 3] += d[i * 3] + d[63];
      xd[i * 3 + 1] += d[i * 3 + 1] + d[64];
      xd[i * 3 + 2] += d[i * 3 + 2];
    }
    return _m('warping_spade').run({
      'feature_3d': OrtTensor(s.feature, [1, 32, 16, 64, 64]),
      'kp_driving': OrtTensor(xd, [1, 21, 3]),
      'kp_source': OrtTensor(s.xs, [1, 21, 3]),
    }, ['out'])[0];
  }
}

// ------------------------------------------------------------ recortes

/// Muestra [src] (cuadrado RGBA) en la ventana [x0,y0,size] (fracciones) a
/// [n]×[n] RGB, repitiendo el borde si se sale.
Uint8List cropRgb(Rgba src, double x0, double y0, double size, int n) {
  final out = Uint8List(n * n * 3);
  final px = Float64List(4);
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      final fx = (x0 + (x + .5) / n * size) * src.n - .5;
      final fy = (y0 + (y + .5) / n * size) * src.n - .5;
      sample(src, fx, fy, px, clampEdges: true);
      final o = (y * n + x) * 3;
      out[o] = px[0].round().clamp(0, 255);
      out[o + 1] = px[1].round().clamp(0, 255);
      out[o + 2] = px[2].round().clamp(0, 255);
    }
  }
  return out;
}

/// Pega la cara animada ([face]: 3×512×512 de 0 a 1) en una copia de [base]
/// en la ventana [x0,y0,size], fundiendo los bordes.
Rgba pasteFace(Rgba base, Float32List face, double x0, double y0, double size) {
  // 512 → 256 promediando 2×2 (menos dientes de sierra al reducir).
  const fn = 512, hn = 256;
  final half = Rgba(hn);
  for (var y = 0; y < hn; y++) {
    for (var x = 0; x < hn; x++) {
      for (var c = 0; c < 3; c++) {
        final o = c * fn * fn;
        final v = face[o + (2 * y) * fn + 2 * x] + face[o + (2 * y) * fn + 2 * x + 1] + face[o + (2 * y + 1) * fn + 2 * x] + face[o + (2 * y + 1) * fn + 2 * x + 1];
        half.pix[(y * hn + x) * 4 + c] = (v * 255 / 4).round().clamp(0, 255);
      }
      half.pix[(y * hn + x) * 4 + 3] = 255;
    }
  }
  final out = base.clone();
  final n = base.n;
  final px = Float64List(4);
  const feather = .12;
  for (var y = 0; y < n; y++) {
    final v = ((y + .5) / n - y0) / size;
    if (v <= 0 || v >= 1) continue;
    for (var x = 0; x < n; x++) {
      final u = ((x + .5) / n - x0) / size;
      if (u <= 0 || u >= 1) continue;
      final edge = math.min(math.min(u, 1 - u), math.min(v, 1 - v));
      final w = smoothstep(0, feather, edge);
      if (w <= 0) continue;
      sample(half, u * hn - .5, v * hn - .5, px, clampEdges: true);
      final o = (y * n + x) * 4;
      for (var c = 0; c < 3; c++) {
        out.pix[o + c] = (out.pix[o + c] * (1 - w) + px[c] * w).round().clamp(0, 255);
      }
    }
  }
  return out;
}

/// Zona de los ojos (para mezclar el parpadeo sobre cualquier boca).
Float32List eyeMask(int n, FaceMarks f) {
  final m = Float32List(n * n);
  final rx = .55 * f.iod, ry = .36 * f.iod;
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      final u = (x + .5) / n, v = (y + .5) / n;
      var best = 0.0;
      for (final (ex, ey) in [(f.lx, f.ly), (f.rx, f.ry)]) {
        final dx = (u - ex) / rx, dy = (v - ey) / ry;
        final d = math.sqrt(dx * dx + dy * dy);
        best = math.max(best, 1 - smoothstep(.6, 1, d));
      }
      m[y * n + x] = best;
    }
  }
  return m;
}

// ------------------------------------------------------------ el atlas

/// Encargo de preparar el atlas de un personaje (se hace en otro isolate).
class LpJob {
  LpJob({
    required this.imageBytes,
    required this.face,
    required this.outDir,
    required this.modelDir,
    this.moods = true,
    this.threads = 0,
    this.ortLibrary,
  });
  final Uint8List imageBytes;
  final FaceMarks face;
  final String outDir;
  final String modelDir;
  final bool moods;
  final int threads;
  final String? ortLibrary;
}

/// Prepara (o termina) el atlas: deja cada fotograma como PNG en
/// [LpJob.outDir] según sale, y `atlas.json` al acabar. [progress] recibe
/// (hechos, total, id del último). Los fotogramas que ya estén se saltan,
/// así que si se corta sigue donde iba.
void lpBuildAtlas(LpJob job, void Function(int done, int total, String? id) progress) {
  final plan = lpPlan(moods: job.moods);
  Directory(job.outDir).createSync(recursive: true);
  final pending = [for (final f in plan) if (!File(p.join(job.outDir, '${f.id}.png')).existsSync()) f];
  var done = plan.length - pending.length;
  progress(done, plan.length, null);
  if (pending.isNotEmpty) {
    final decoded = img.decodeImage(job.imageBytes);
    if (decoded == null) throw const FormatException('no se puede leer la imagen');
    final big = squareBase(decoded, 512);
    final base = squareBase(decoded, lpSize);
    final c = lpCrop(job.face);
    final lp = LivePortrait(Ort.open(libraryPath: job.ortLibrary), job.modelDir, threads: job.threads);
    try {
      final src = lp.prepare(cropRgb(big, c.x0, c.y0, c.size, 256));
      for (final f in pending) {
        final e = lpExpressions[f.mood]!;
        final out = lp.render(src, e, lip: f.mouth > 0 ? f.mouth : null, eye: f.blink ? 0 : null);
        final frame = pasteFace(base, out, c.x0, c.y0, c.size);
        final png = img.encodePng(img.Image.fromBytes(width: lpSize, height: lpSize, bytes: frame.pix.buffer, numChannels: 4));
        final file = File(p.join(job.outDir, '${f.id}.png'));
        File('${file.path}.tmp')
          ..writeAsBytesSync(png)
          ..renameSync(file.path);
        done++;
        progress(done, plan.length, f.id);
      }
    } finally {
      lp.close();
    }
  }
  File(p.join(job.outDir, 'atlas.json')).writeAsStringSync(jsonEncode({
    'version': lpAtlasVersion,
    'moods': job.moods,
    'frames': [for (final f in plan) f.id],
    'face': job.face.toJson(),
  }));
}

/// Los fotogramas de un personaje, ya en memoria, y cómo mezclarlos.
class LpAtlas {
  LpAtlas(this.frames, this.eyes);

  final Map<String, Rgba> frames;

  /// Zona de los ojos (0–1 por píxel).
  final Float32List eyes;

  int get n => lpSize;

  bool hasMood(String mood) => frames.containsKey(mood) && frames.containsKey('${mood}_ojos');

  /// Compone en [dst] la cara de [mood] con la boca abierta a [mouth] (0–1) y
  /// los ojos abiertos a [open] (0–1).
  void compose(Rgba dst, String? mood, double mouth, double open) {
    final m = mood != null && hasMood(mood) ? mood : 'neutral';
    final levels = <(double, Rgba)>[(0, frames[m]!)];
    for (final l in m == 'neutral' ? lpNeutralMouths : lpMoodMouths) {
      final f = frames[LpFrame(m, l).id];
      if (f != null) levels.add((l, f));
    }
    // Boca: las dos aperturas preparadas más cercanas, mezcladas.
    final want = mouth.clamp(0.0, 1.0) * levels.last.$1;
    var a = levels.last, b = levels.last;
    for (var i = 0; i + 1 < levels.length; i++) {
      if (want <= levels[i + 1].$1) {
        a = levels[i];
        b = levels[i + 1];
        break;
      }
    }
    final span = b.$1 - a.$1;
    final k = span <= 0 ? 0.0 : (want - a.$1) / span;
    final pa = a.$2.pix, pb = b.$2.pix, out = dst.pix;
    if (k <= .01) {
      out.setAll(0, pa);
    } else if (k >= .99) {
      out.setAll(0, pb);
    } else {
      for (var i = 0; i < out.length; i++) {
        out[i] = (pa[i] + (pb[i] - pa[i]) * k).round();
      }
    }
    // Ojos: el fotograma con los ojos cerrados, sólo en la zona de los ojos.
    final shut = 1 - open.clamp(0.0, 1.0);
    if (shut > .02) {
      final pc = frames['${m}_ojos']!.pix;
      final e = eyes;
      for (var j = 0; j < e.length; j++) {
        final w = e[j] * shut;
        if (w <= .004) continue;
        final o = j * 4;
        out[o] = (out[o] + (pc[o] - out[o]) * w).round();
        out[o + 1] = (out[o + 1] + (pc[o + 1] - out[o + 1]) * w).round();
        out[o + 2] = (out[o + 2] + (pc[o + 2] - out[o + 2]) * w).round();
      }
    }
  }

  /// Lee el atlas de [dir] (lo que haya: puede estar a medias). null si aún
  /// no está la cara de reposo.
  static LpAtlas? load(String dir, FaceMarks face) {
    final frames = <String, Rgba>{};
    for (final f in lpPlan()) {
      final file = File(p.join(dir, '${f.id}.png'));
      if (!file.existsSync()) continue;
      final im = img.decodePng(file.readAsBytesSync());
      if (im == null || im.width != lpSize || im.height != lpSize) continue;
      final rgba = im.numChannels == 4 ? im : im.convert(numChannels: 4);
      frames[f.id] = Rgba.from(lpSize, Uint8List.fromList(rgba.getBytes(order: img.ChannelOrder.rgba)));
    }
    if (!frames.containsKey('neutral') || !frames.containsKey('neutral_ojos')) return null;
    return LpAtlas(frames, eyeMask(lpSize, face));
  }
}
