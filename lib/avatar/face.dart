// Cara del avatar: dónde están los ojos y la boca para que el personaje
// parpadee y mueva los labios. Traducido del sistema de avatares de 9000
// tokens (avatar_face.go): se detecta en local, sin IA, con pigo; si no la
// encuentra (dibujos muy estilizados) se marca a mano en el editor.
//
// Las coordenadas van en fracción del lado de la imagen cuadrada que se anima
// (squareBase), así sirven a cualquier tamaño.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'pigo.dart';

/// Imagen cuadrada RGBA (4 bytes por punto, alfa sin premultiplicar).
class Rgba {
  Rgba(this.n) : pix = Uint8List(n * n * 4);
  Rgba.from(this.n, this.pix);
  final int n;
  final Uint8List pix;

  Rgba clone() => Rgba.from(n, Uint8List.fromList(pix));
}

class FaceMarks {
  const FaceMarks({
    required this.lx,
    required this.ly,
    required this.rx,
    required this.ry,
    required this.mx,
    required this.my,
    this.source = 'detectada',
  });

  /// Ojo izquierdo (en la imagen), ojo derecho y centro de la boca.
  final double lx, ly, rx, ry, mx, my;

  /// 'detectada', 'manual' o 'supuesta' (proporciones de un retrato).
  final String source;

  double get iod => math.sqrt((rx - lx) * (rx - lx) + (ry - ly) * (ry - ly));

  bool get valid {
    for (final v in [lx, ly, rx, ry, mx, my]) {
      if (v.isNaN || v < 0 || v > 1) return false;
    }
    final d = iod;
    return d > .03 && d < .8 && my > math.min(ly, ry);
  }

  /// Retrato centrado típico (cuando no se encuentra la cara).
  static const typical = FaceMarks(lx: .41, ly: .40, rx: .59, ry: .40, mx: .5, my: .57, source: 'supuesta');

  FaceMarks copyWith({double? lx, double? ly, double? rx, double? ry, double? mx, double? my, String? source}) => FaceMarks(
        lx: lx ?? this.lx,
        ly: ly ?? this.ly,
        rx: rx ?? this.rx,
        ry: ry ?? this.ry,
        mx: mx ?? this.mx,
        my: my ?? this.my,
        source: source ?? this.source,
      );

  Map<String, dynamic> toJson() => {
        'lx': _r(lx),
        'ly': _r(ly),
        'rx': _r(rx),
        'ry': _r(ry),
        'mx': _r(mx),
        'my': _r(my),
        'source': source,
      };

  static double _r(double v) => (v * 10000).roundToDouble() / 10000;

  static FaceMarks? fromJson(Object? j) {
    if (j is! Map) return null;
    double g(String k) => (j[k] as num?)?.toDouble() ?? double.nan;
    final f = FaceMarks(lx: g('lx'), ly: g('ly'), rx: g('rx'), ry: g('ry'), mx: g('mx'), my: g('my'), source: '${j['source'] ?? 'manual'}');
    return f.valid ? f : null;
  }

  @override
  bool operator ==(Object other) =>
      other is FaceMarks &&
      other.lx == lx &&
      other.ly == ly &&
      other.rx == rx &&
      other.ry == ry &&
      other.mx == mx &&
      other.my == my &&
      other.source == source;

  @override
  int get hashCode => Object.hash(lx, ly, rx, ry, mx, my, source);
}

double smoothstep(double e0, double e1, double x) {
  final t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// Recorta el cuadrado que se anima (en retratos verticales, centrado algo
/// arriba, donde está la cara) y lo escala a [size]×[size].
Rgba squareBase(img.Image src, int size) {
  final w = src.width, h = src.height;
  final side = math.min(w, h);
  final x0 = (w - side) ~/ 2;
  final y0 = h <= w ? 0 : (h - side) ~/ 5;
  final out = Rgba(size);
  final sc = side / size;
  final s = src.numChannels == 4 ? src : src.convert(numChannels: 4);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final fx = ((x + .5) * sc - .5).clamp(0.0, side - 1.0);
      final fy = ((y + .5) * sc - .5).clamp(0.0, side - 1.0);
      final ix = fx.toInt(), iy = fy.toInt();
      final ax = fx - ix, ay = fy - iy;
      final ix2 = math.min(ix + 1, side - 1), iy2 = math.min(iy + 1, side - 1);
      final p00 = s.getPixel(x0 + ix, y0 + iy), p10 = s.getPixel(x0 + ix2, y0 + iy);
      final p01 = s.getPixel(x0 + ix, y0 + iy2), p11 = s.getPixel(x0 + ix2, y0 + iy2);
      final w00 = (1 - ax) * (1 - ay), w10 = ax * (1 - ay), w01 = (1 - ax) * ay, w11 = ax * ay;
      final o = (y * size + x) * 4;
      out.pix[o] = (p00.r * w00 + p10.r * w10 + p01.r * w01 + p11.r * w11).round().clamp(0, 255);
      out.pix[o + 1] = (p00.g * w00 + p10.g * w10 + p01.g * w01 + p11.g * w11).round().clamp(0, 255);
      out.pix[o + 2] = (p00.b * w00 + p10.b * w10 + p01.b * w01 + p11.b * w11).round().clamp(0, 255);
      out.pix[o + 3] = (p00.a * w00 + p10.a * w10 + p01.a * w01 + p11.a * w11).round().clamp(0, 255);
    }
  }
  return out;
}

/// Reescala un cuadrado (bilineal).
Rgba resizeSquare(Rgba src, int size) {
  if (src.n == size) return src.clone();
  final out = Rgba(size);
  final sc = src.n / size;
  final o4 = Float64List(4);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      sample(src, (x + .5) * sc - .5, (y + .5) * sc - .5, o4, clampEdges: true);
      final o = (y * size + x) * 4;
      for (var c = 0; c < 4; c++) {
        out.pix[o + c] = (o4[c] + .5).toInt().clamp(0, 255);
      }
    }
  }
  return out;
}

/// Muestra bilineal (0–255 por canal). Fuera de la imagen cuenta como vacío,
/// salvo con [clampEdges].
void sample(Rgba src, double fx, double fy, Float64List o, {bool clampEdges = false}) {
  final n = src.n;
  final x0 = fx.floor(), y0 = fy.floor();
  final ax = fx - x0, ay = fy - y0;
  o[0] = o[1] = o[2] = o[3] = 0;
  final p = src.pix;
  for (var q = 0; q < 4; q++) {
    final dx = q & 1, dy = q >> 1;
    var x = x0 + dx, y = y0 + dy;
    final w = (dx == 1 ? ax : 1 - ax) * (dy == 1 ? ay : 1 - ay);
    if (clampEdges) {
      x = x.clamp(0, n - 1);
      y = y.clamp(0, n - 1);
    } else if (x < 0 || y < 0 || x >= n || y >= n) {
      continue;
    }
    final i = (y * n + x) * 4;
    o[0] += p[i] * w;
    o[1] += p[i + 1] * w;
    o[2] += p[i + 2] * w;
    o[3] += p[i + 3] * w;
  }
}

void _set(Rgba d, int x, int y, double r, double g, double b, double a) {
  final i = (y * d.n + x) * 4;
  d.pix[i] = (r + .5).toInt().clamp(0, 255);
  d.pix[i + 1] = (g + .5).toInt().clamp(0, 255);
  d.pix[i + 2] = (b + .5).toInt().clamp(0, 255);
  d.pix[i + 3] = (a + .5).toInt().clamp(0, 255);
}

void _mix(Rgba d, int x, int y, double r, double g, double b, double a, double k) {
  if (k <= 0) return;
  final i = (y * d.n + x) * 4;
  final p = d.pix;
  _set(d, x, y, p[i] + (r - p[i]) * k, p[i + 1] + (g - p[i + 1]) * k, p[i + 2] + (b - p[i + 2]) * k, p[i + 3] + (a - p[i + 3]) * k);
}

// ------------------------------------------------------------ detección

FaceFinder? _faceFinder;
PupilFinder? _pupilFinder;

/// Carga las cascadas de pigo (assets/avatar/facefinder y puploc).
void loadCascades(Uint8List facefinder, Uint8List puploc) {
  _faceFinder ??= FaceFinder.unpack(facefinder);
  _pupilFinder ??= PupilFinder.unpack(puploc);
}

bool get cascadesLoaded => _faceFinder != null;

/// Busca la cara más grande del cuadrado (cualquier tamaño; se trabaja a 512).
FaceMarks? detectFace(Rgba square) {
  final ff = _faceFinder;
  if (ff == null) return null;
  const n = 512;
  final sq = resizeSquare(square, n);
  final px = Uint8List(n * n);
  for (var i = 0; i < n * n; i++) {
    // Sobre fondo blanco donde sea transparente.
    final a = sq.pix[i * 4 + 3] / 255;
    final r = sq.pix[i * 4] * a + 255 * (1 - a);
    final g = sq.pix[i * 4 + 1] * a + 255 * (1 - a);
    final b = sq.pix[i * 4 + 2] * a + 255 * (1 - a);
    px[i] = math.min(255, .299 * r + .587 * g + .114 * b).toInt();
  }
  final gray = GrayImage(px, n, n);
  final dets = FaceFinder.cluster(ff.run(gray, minSize: 48, maxSize: n, shift: .08, scaleFactor: 1.08), .2);
  Detection? best;
  for (final d in dets) {
    if (d.q < 4) continue;
    if (best == null || d.q * d.scale > best.q * best.scale) best = d;
  }
  if (best == null) return null;
  final s = best.scale.toDouble();
  // Posición típica de los ojos en la caja de la cara (como en pigo).
  var elx = best.col - .175 * s, ely = best.row - .075 * s;
  var erx = best.col + .185 * s, ery = ely;
  final pf = _pupilFinder;
  if (pf != null) {
    final l = pf.run(ely.toInt(), elx.toInt(), s * .25, gray);
    final r = pf.run(ery.toInt(), erx.toInt(), s * .25, gray);
    bool near(double px, double py, double ex, double ey) => math.sqrt((px - ex) * (px - ex) + (py - ey) * (py - ey)) < .12 * s;
    if (near(l.col.toDouble(), l.row.toDouble(), elx, ely) && near(r.col.toDouble(), r.row.toDouble(), erx, ery)) {
      elx = l.col.toDouble();
      ely = l.row.toDouble();
      erx = r.col.toDouble();
      ery = r.row.toDouble();
    }
  }
  var f = FaceMarks(lx: elx / n, ly: ely / n, rx: erx / n, ry: ery / n, mx: 0, my: 0);
  // La boca, por proporciones: una distancia entre ojos por debajo del punto
  // medio, en perpendicular a la línea de los ojos.
  final dx = f.rx - f.lx, dy = f.ry - f.ly;
  final iod = f.iod;
  final nx = -dy / iod, ny = dx / iod;
  f = f.copyWith(mx: (f.lx + f.rx) / 2 + nx * iod, my: (f.ly + f.ry) / 2 + ny * iod);
  if (nx.abs() < .2) f = _mouthLine(sq, f);
  return f.valid ? f : null;
}

/// Busca la línea de los labios (la fila más oscura) cerca de donde la ponen
/// las proporciones; las caras dibujadas varían mucho.
FaceMarks _mouthLine(Rgba sq, FaceMarks f) {
  final n = sq.n.toDouble();
  final d = f.iod * n;
  final cx = (f.lx + f.rx) / 2 * n, ey = (f.ly + f.ry) / 2 * n;
  final o = Float64List(4);
  double row(double y) {
    var sum = 0.0, cnt = 0.0;
    for (var x = cx - .2 * d; x <= cx + .2 * d; x++) {
      sample(sq, x, y, o);
      if (o[3] < 10) continue;
      sum += .299 * o[0] + .587 * o[1] + .114 * o[2];
      cnt++;
    }
    return cnt == 0 ? 255 : sum / cnt;
  }

  var best = double.infinity, bestY = f.my * n;
  for (var y = ey + .65 * d; y <= ey + 1.35 * d && y < n - 1; y++) {
    final v = row(y) + 25 * ((y - ey) / d - 1).abs();
    if (v < best) {
      best = v;
      bestY = y;
    }
  }
  // Si los labios son una banda oscura (pintados), la boca se abre por el medio.
  final lum = row(bestY);
  var top = bestY, bot = bestY;
  while (top > bestY - .25 * d && row(top - 1) < lum + 18) {
    top--;
  }
  while (bot < bestY + .25 * d && row(bot + 1) < lum + 18) {
    bot++;
  }
  return f.copyWith(my: (top + bot) / 2 / n, mx: cx / n);
}

// ------------------------------------------------------ deformación de la cara

/// Copia [base] en [dst] con los ojos abiertos en la fracción [open]
/// (1 = abiertos) y la boca abierta en la fracción [mouth].
void faceFrame(Rgba dst, Rgba base, FaceMarks f, double open, double mouth) {
  dst.pix.setAll(0, base.pix);
  if (!f.valid) return;
  final n = base.n.toDouble();
  final d = f.iod * n;
  if (open < .98) {
    blinkEye(dst, base, f.lx * n, f.ly * n, d, open);
    blinkEye(dst, base, f.rx * n, f.ry * n, d, open);
  }
  if (mouth > .02) openMouth(dst, base, f.mx * n, f.my * n, d, mouth);
}

/// El párpado (la piel de encima del ojo) se estira hacia abajo: conserva su
/// textura y su maquillaje; con pestañas cuando está casi cerrado.
void blinkEye(Rgba dst, Rgba base, double cx, double cy, double d, double open) {
  final ew = .26 * d, eh = .115 * d;
  final up = .35 * eh;
  final w = dst.n;
  final o = Float64List(4);
  for (var x = (cx - ew - 1).toInt(); x <= (cx + ew + 1).toInt(); x++) {
    if (x < 0 || x >= w) continue;
    final u = (x + .5 - cx) / ew;
    if (u.abs() >= 1) continue;
    final prof = math.sqrt(1 - u * u);
    final top = cy - eh * prof;
    final bot = cy + eh * .75 * prof;
    final lid = top + (1 - open) * (bot - top);
    final a0 = top - up;
    final edge = smoothstep(1, .7, u.abs());
    for (var y = a0.toInt(); y <= (lid + 2).toInt(); y++) {
      if (y < 0 || y >= w) continue;
      final fy = y + .5;
      if (fy > lid + 1) break;
      final sy = a0 + (fy - a0) * (top - a0) / math.max(1, lid - a0);
      sample(base, x.toDouble(), sy - .5, o);
      final sh = 1 - .18 * smoothstep(top - up * .3, lid, fy) * (1 - open);
      final k = edge * (1 - smoothstep(lid - .3, lid + 1, fy));
      _mix(dst, x, y, o[0] * sh, o[1] * sh, o[2] * sh, o[3], k);
      if (open < .8) {
        final lash = (1 - smoothstep(0, math.max(1, .035 * d), (fy - lid).abs())) * edge * smoothstep(.8, .3, open);
        _mix(dst, x, y, o[0] * .2, o[1] * .18, o[2] * .18, o[3], lash * .8);
      }
    }
  }
}

/// Baja el labio inferior y la mandíbula, sube un poco el superior y pinta el
/// hueco de la boca (con dientes si se abre mucho).
void openMouth(Rgba dst, Rgba base, double mx, double my, double d, double m) {
  final mw = .32 * d;
  final drop = m * .17 * d;
  final lift = m * .04 * d;
  final reach = 1.1 * d;
  final w = dst.n;
  final o = Float64List(4);
  for (var x = (mx - mw * 1.9).toInt(); x <= (mx + mw * 1.9).toInt(); x++) {
    if (x < 0 || x >= w) continue;
    final u = (x + .5 - mx) / mw;
    final au = u.abs();
    final lip = au < 1 ? math.pow(1 - u * u, .8).toDouble() : 0.0;
    final jaw = smoothstep(1.9, .8, au);
    final cav = drop * .7 * lip;
    final low = cav + drop * .3 * jaw;
    final upm = lift * lip;
    for (var y = (my - .3 * d).toInt(); y <= (my + reach).toInt(); y++) {
      if (y < 0 || y >= w) continue;
      final fy = y + .5;
      if (fy < my) {
        if (upm <= 0) continue;
        final sy = math.min(my, fy + upm * (1 - smoothstep(0, .3 * d, my - fy)));
        sample(base, x.toDouble(), sy - .5, o);
        _set(dst, x, y, o[0], o[1], o[2], o[3]);
        continue;
      }
      if (cav > .5 && fy < my + cav) {
        final t = (fy - my) / cav;
        var r = 26.0, g = 12.0, b = 13.0;
        if (m > .45 && t < .28 && au < .6) {
          final k = smoothstep(.28, .1, t) * smoothstep(.6, .3, au) * .45;
          r += (225 - r) * k;
          g += (220 - g) * k;
          b += (215 - b) * k;
        }
        sample(base, x.toDouble(), t > .5 ? my + .5 : my - .5, o);
        _set(dst, x, y, o[0], o[1], o[2], o[3]);
        _mix(dst, x, y, r, g, b, o[3], smoothstep(0, .2, lip) * smoothstep(0, .08, t) * smoothstep(1, .85, t));
        continue;
      }
      final sy = math.max(my, fy - low * (1 - smoothstep(0, reach, fy - my - low)));
      if (sy == fy) continue;
      sample(base, x.toDouble(), sy - .5, o);
      _set(dst, x, y, o[0], o[1], o[2], o[3]);
    }
  }
}

// ------------------------------------------------------------ expresiones

/// Apertura de los ojos en el segundo [t] con parpadeos en [times].
double blinkAt(double t, List<double> times) {
  var o = 1.0;
  for (final c in times) {
    final dt = (t - c).abs();
    if (dt < .09) o = math.min(o, smoothstep(0, .09, dt));
  }
  return o;
}

/// Boca al hablar sin audio: sílabas irregulares con pausas.
double talkAt(double t, double level) {
  final s = (math.sin(2 * math.pi * 3.7 * t)).abs() * .6 + (math.sin(2 * math.pi * 5.3 * t + 1.3)).abs() * .4;
  final pause = smoothstep(.15, .35, (math.sin(2 * math.pi * .45 * t + .4)).abs());
  return level * s * pause;
}
