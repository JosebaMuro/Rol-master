// Cuerpo vivo y silueta del personaje, traducido de 9000 tokens
// (avatar_body.go y avatar_mask.go). El personaje respira, asiente, inclina
// la cabeza y mece los hombros; solo se mueve el personaje (su silueta,
// separada del fondo sin IA) y el fondo queda quieto detrás. Los bordes del
// encuadre no se mueven nunca y no se añade nada que no esté en la imagen.

import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'face.dart';

/// Cuánto respira (−1…1), asiente (+ baja la cabeza), inclina la cabeza
/// (radianes) y mece los hombros (−1…1) en un instante.
class BodyPose {
  const BodyPose({this.breath = 0, this.nod = 0, this.tilt = 0, this.sway = 0});
  final double breath, nod, tilt, sway;
  bool get isZero => breath == 0 && nod == 0 && tilt == 0 && sway == 0;
}

const _bodyBreath = .008;
const _bodyChest = .012;
const _bodyNod = .14;
const _bodySway = .010;

/// Dónde están la cabeza, el cuello y los hombros (fracciones del lado).
({double hx, double hy, double d, double ny, double sy}) bodyGeom(FaceMarks? f) {
  var ex = .5, ey = .4, my = .52, d = .2;
  if (f != null && f.valid) {
    ex = (f.lx + f.rx) / 2;
    ey = (f.ly + f.ry) / 2;
    my = f.my;
    d = f.iod;
  }
  final chin = my + .55 * d;
  return (hx: ex, hy: (ey + my) / 2, d: d, ny: chin + .2 * d, sy: math.min(chin + .6 * d, .88));
}

/// Para cada punto, cuánto le afecta cada movimiento, la silueta y el fondo
/// sin el personaje. Se calcula una vez por imagen; cada fotograma solo
/// combina los pesos.
class BodyField {
  BodyField._(this.n, this.d);

  final int n;
  final double d;
  late final Int32List idx;
  late final Float32List up, wide, sway, head, px, py;
  Float32List? mask;
  Rgba? plate;

  factory BodyField.geometry(int n, FaceMarks? f) {
    final g = bodyGeom(f);
    final bf = BodyField._(n, g.d);
    final low = math.min(1.02, g.sy + 2.6 * g.d);
    final idx = <int>[];
    final up = <double>[], wide = <double>[], sway = <double>[], head = <double>[], px = <double>[], py = <double>[];
    for (var y = 0; y < n; y++) {
      final v = (y + .5) / n;
      final edgeY = smoothstep(.02, .1, v) * smoothstep(.02, .1, 1 - v);
      if (edgeY <= 0) continue;
      final lift = smoothstep(low, g.sy, v);
      final chest = smoothstep(low, g.sy + .4 * g.d, v) * smoothstep(g.hy, g.sy, v);
      final hv = smoothstep(g.ny + .5 * g.d, g.ny - .1 * g.d, v);
      for (var x = 0; x < n; x++) {
        final u = (x + .5) / n;
        final e = edgeY * smoothstep(.02, .1, u) * smoothstep(.02, .1, 1 - u);
        if (e <= 0 || lift <= 0) continue;
        final wh = hv * smoothstep(3.6 * g.d, 2.6 * g.d, (u - g.hx).abs());
        idx.add(y * n + x);
        up.add(_bodyBreath * lift * (1 - .4 * wh) * e);
        wide.add(_bodyChest * (u - g.hx) * chest * (1 - wh) * e);
        sway.add(_bodySway * lift * e);
        head.add(wh * e);
        px.add(u - g.hx);
        py.add(v - g.ny);
      }
    }
    bf.idx = Int32List.fromList(idx);
    bf.up = Float32List.fromList(up);
    bf.wide = Float32List.fromList(wide);
    bf.sway = Float32List.fromList(sway);
    bf.head = Float32List.fromList(head);
    bf.px = Float32List.fromList(px);
    bf.py = Float32List.fromList(py);
    return bf;
  }

  /// El campo más la silueta y el fondo de esta imagen.
  factory BodyField.forImage(Rgba img, FaceMarks? f) {
    final bf = BodyField.geometry(img.n, f);
    final m = figureMask(img, f);
    bf.mask = m;
    bf.plate = backPlate(img, m);
    return bf;
  }

  /// Construye el campo a partir de una silueta y un fondo ya calculados.
  factory BodyField.withMask(int n, FaceMarks? f, Float32List mask, Rgba plate) {
    final bf = BodyField.geometry(n, f);
    bf.mask = mask;
    bf.plate = plate;
    return bf;
  }

  /// Deforma [src] en [dst]: el personaje se mueve y el fondo no.
  void warp(Rgba dst, Rgba src, BodyPose bp) {
    dst.pix.setAll(0, src.pix);
    if (bp.isZero) return;
    final fn = n.toDouble();
    final cosT = math.cos(bp.tilt), sinT = math.sin(bp.tilt);
    final nod = _bodyNod * d * bp.nod;
    final m = mask, pl = plate?.pix, sp = src.pix, dp = dst.pix;
    final acc = Float64List(4);
    final o4 = Float64List(4);
    for (var k = 0; k < idx.length; k++) {
      final id = idx[k];
      final x = id % n, y = id ~/ n;
      final pxk = px[k], pyk = py[k], wh = head[k];
      final dx = wide[k] * bp.breath + sway[k] * bp.sway + wh * (pxk * cosT - pyk * sinT - pxk);
      final dy = -up[k] * bp.breath + wh * (pxk * sinT + pyk * cosT - pyk + nod);
      final fx = x + .5 - dx * fn - .5, fy = y + .5 - dy * fn - .5;
      final o = id * 4;
      if (m == null || pl == null) {
        sample(src, fx, fy, o4);
        for (var c = 0; c < 4; c++) {
          dp[o + c] = (o4[c] + .5).toInt().clamp(0, 255);
        }
        continue;
      }
      // salida = personaje·m movido + fondo·(1 − m movido) + (1 − m)·(src − fondo)
      final x0 = fx.floor(), y0 = fy.floor();
      final ax = fx - x0, ay = fy - y0;
      acc[0] = acc[1] = acc[2] = acc[3] = 0;
      var wm = 0.0;
      for (var q = 0; q < 4; q++) {
        final xx = (x0 + (q & 1)).clamp(0, n - 1), yy = (y0 + (q >> 1)).clamp(0, n - 1);
        final w = ((q & 1) == 1 ? ax : 1 - ax) * ((q >> 1) == 1 ? ay : 1 - ay);
        final mv = m[yy * n + xx];
        if (mv <= 0) continue;
        final i = (yy * n + xx) * 4, ww = w * mv;
        acc[0] += ww * sp[i];
        acc[1] += ww * sp[i + 1];
        acc[2] += ww * sp[i + 2];
        acc[3] += ww * sp[i + 3];
        wm += ww;
      }
      final m0 = m[id];
      if (wm == 0 && m0 == 0) continue;
      for (var c = 0; c < 4; c++) {
        final p = pl[o + c].toDouble(), s = sp[o + c].toDouble();
        dp[o + c] = (acc[c] + p * (1 - wm) + (1 - m0) * (s - p) + .5).toInt().clamp(0, 255);
      }
    }
  }
}

// ---------------------------------------------------------------- silueta

const _maskWork = 160;
const _histN = 20;
const _texN = 8;

/// Para cada punto de [img], cuánto es personaje (0–1).
///  1. Semillas: la cara y el cuello son personaje; franjas del borde lejos
///     del personaje son fondo.
///  2. Histogramas de color y de textura de cada parte con la forma esperada
///     de un retrato, tres pasadas.
///  3. Se queda lo unido a la cara más piezas sueltas muy probables cerca, se
///     rellenan huecos y un filtro guiado ajusta el contorno.
///  4. Si no sale creíble, una silueta de retrato estándar.
Float32List figureMask(Rgba img, FaceMarks? f) {
  final n = img.n;
  final g = bodyGeom(f);
  if (f == null || !f.valid) return geomMask(n, f);
  final alpha = alphaMask(img);
  if (alpha != null) return alpha;
  final W = math.min(n, _maskWork);
  final ds = _downRGB(img, W);
  final r = ds.r, gg = ds.g, b = ds.b, al = ds.a;
  final prior = Float64List(W * W);
  final seed = Int8List(W * W);
  for (var y = 0; y < W; y++) {
    final v = (y + .5) / W;
    for (var x = 0; x < W; x++) {
      final u = (x + .5) / W;
      final i = y * W + x;
      prior[i] = .17 + .68 * geomAt(u, v, g.hx, g.hy, g.d, f);
      final ex = (u - g.hx) / (.75 * g.d), ey = (v - g.hy) / (.95 * g.d);
      if (math.sqrt(ex * ex + ey * ey) < 1 || ((u - g.hx).abs() < .3 * g.d && v > f.my && v < f.my + 2.2 * g.d)) {
        seed[i] = 1;
        continue;
      }
      bool band(double t) => t > .025 && t < .075;
      final above = v < g.hy && (u - g.hx).abs() < 1.7 * g.d;
      if ((band(v) || band(u) || band(1 - u) || band(1 - v)) && prior[i] < .18 && !above) seed[i] = -1;
      if (al[i] < .4) seed[i] = -1;
    }
  }
  final fg = Float64List.fromList(prior);
  final gray = Float64List(W * W);
  for (var i = 0; i < gray.length; i++) {
    gray[i] = (.3 * r[i] + .59 * gg[i] + .11 * b[i]) / 255;
  }
  final mg = boxMean(gray, W, 2);
  final sq = Float64List(W * W);
  for (var i = 0; i < sq.length; i++) {
    sq[i] = gray[i] * gray[i];
  }
  final mg2 = boxMean(sq, W, 2);
  final tex = Int32List(W * W);
  for (var i = 0; i < tex.length; i++) {
    final sd = math.sqrt(math.max(0, mg2[i] - mg[i] * mg[i]));
    tex[i] = math.min(_texN - 1, (math.sqrt(sd / .25) * _texN).toInt());
  }
  var bin = List<bool>.filled(W * W, false);
  for (var it = 0; it < 3; it++) {
    final ch = _colorHists(r, gg, b, seed, fg, prior, it == 0);
    final th = _texHists(tex, seed, fg, prior, it == 0);
    final post = Float64List(W * W);
    for (var i = 0; i < post.length; i++) {
      if (seed[i] != 0) {
        post[i] = (seed[i] + 1) / 2;
        continue;
      }
      final k = _histBin(r[i], gg[i], b[i]);
      final pf = ch.$1[k] * th.$1[tex[i]], pb = ch.$2[k] * th.$2[tex[i]];
      final l = pf / (pf + pb);
      final p = prior[i];
      post[i] = l * p / (l * p + (1 - l) * (1 - p));
    }
    final gp = guidedFilter(gray, post, W, 2, .01);
    bin = _keepFigure(gp, _openMask(gp, W), seed, W, (g.d * W).toInt());
    for (var i = 0; i < fg.length; i++) {
      fg[i] = bin[i] ? 1 : 0;
    }
  }
  final area = bin.where((v) => v).length;
  final fr = area / (W * W);
  if (fr < .04 || fr > .97) return geomMask(n, f);
  final m = Float64List(n * n);
  final gfull = Float64List(n * n);
  final sc = W / n;
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      m[y * n + x] = _bilinearF(fg, W, (x + .5) * sc - .5, (y + .5) * sc - .5);
      final i = (y * n + x) * 4;
      gfull[y * n + x] = (.3 * img.pix[i] + .59 * img.pix[i + 1] + .11 * img.pix[i + 2]) / 255;
    }
  }
  final mm = guidedFilter(gfull, m, n, math.max(2, n ~/ 150), .002);
  final out = Float32List(n * n);
  for (var i = 0; i < out.length; i++) {
    out[i] = smoothstep(.25, .75, mm[i]);
  }
  return out;
}

/// Si la imagen es transparente por dentro, la silueta es el propio alfa.
Float32List? alphaMask(Rgba img) {
  final n = img.n;
  final lo = n ~/ 8, hi = n - n ~/ 8;
  var clear = 0;
  for (var y = lo; y < hi; y++) {
    for (var x = lo; x < hi; x++) {
      if (img.pix[(y * n + x) * 4 + 3] < 40) clear++;
    }
  }
  if (clear < (hi - lo) * (hi - lo) / 20) return null;
  final out = Float32List(n * n);
  for (var i = 0; i < n * n; i++) {
    out[i] = img.pix[i * 4 + 3] / 255;
  }
  return out;
}

({Float64List r, Float64List g, Float64List b, Float64List a}) _downRGB(Rgba img, int W) {
  final n = img.n;
  final r = Float64List(W * W), g = Float64List(W * W), b = Float64List(W * W), a = Float64List(W * W);
  for (var y = 0; y < W; y++) {
    final y0 = y * n ~/ W, y1 = math.max(y * n ~/ W + 1, (y + 1) * n ~/ W);
    for (var x = 0; x < W; x++) {
      final x0 = x * n ~/ W, x1 = math.max(x * n ~/ W + 1, (x + 1) * n ~/ W);
      var sr = 0.0, sg = 0.0, sb = 0.0, sa = 0.0, cnt = 0;
      for (var yy = y0; yy < y1; yy++) {
        for (var xx = x0; xx < x1; xx++) {
          final i = (yy * n + xx) * 4;
          final al = img.pix[i + 3];
          sr += img.pix[i] * al / 255;
          sg += img.pix[i + 1] * al / 255;
          sb += img.pix[i + 2] * al / 255;
          sa += al;
          cnt++;
        }
      }
      final i = y * W + x;
      if (sa > 0) {
        r[i] = sr * 255 / sa;
        g[i] = sg * 255 / sa;
        b[i] = sb * 255 / sa;
      }
      a[i] = math.min(1, sa / 255 / cnt);
    }
  }
  return (r: r, g: g, b: b, a: a);
}

int _histBin(double r, double g, double b) {
  int q(double v) => (v * _histN / 256).toInt().clamp(0, _histN - 1);
  return (q(r) * _histN + q(g)) * _histN + q(b);
}

(Float64List, Float64List) _colorHists(Float64List r, Float64List g, Float64List b, Int8List seed, Float64List fg, Float64List prior, bool first) {
  const K = _histN * _histN * _histN;
  final hf = Float64List(K), hb = Float64List(K);
  for (var i = 0; i < r.length; i++) {
    final k = _histBin(r[i], g[i], b[i]);
    if (seed[i] > 0) {
      hf[k] += 3;
    } else if (seed[i] < 0) {
      hb[k] += 3;
    } else if (!first && fg[i] > .5) {
      hf[k]++;
    } else if (!first && prior[i] < .18) {
      hb[k]++;
    }
  }
  return (_smoothHist(hf, .3), _smoothHist(hb, .05));
}

(Float64List, Float64List) _texHists(Int32List tex, Int8List seed, Float64List fg, Float64List prior, bool first) {
  final tf = Float64List(_texN), tb = Float64List(_texN);
  for (var i = 0; i < tex.length; i++) {
    final t = tex[i];
    if (seed[i] > 0) {
      tf[t] += 3;
    } else if (seed[i] < 0) {
      tb[t] += 3;
    } else if (!first && fg[i] > .5) {
      tf[t]++;
    } else if (!first && prior[i] < .18) {
      tb[t]++;
    }
  }
  Float64List norm(Float64List h, double u) {
    var s = 0.0;
    for (final v in h) {
      s += v;
    }
    for (var i = 0; i < h.length; i++) {
      h[i] = (1 - u) * h[i] / math.max(1, s) + u / _texN;
    }
    return h;
  }

  return (norm(tf, .3), norm(tb, .1));
}

Float64List _smoothHist(Float64List h, double u) {
  var tot = 0.0;
  for (final v in h) {
    tot += v;
  }
  final K = h.length.toDouble();
  final out = Float64List(h.length);
  double at(int a, int b, int c) {
    if (a < 0 || b < 0 || c < 0 || a >= _histN || b >= _histN || c >= _histN) return 0;
    return h[(a * _histN + b) * _histN + c];
  }

  for (var a = 0; a < _histN; a++) {
    for (var b = 0; b < _histN; b++) {
      for (var c = 0; c < _histN; c++) {
        var s = 2 * at(a, b, c);
        s += .5 * (at(a - 1, b, c) + at(a + 1, b, c) + at(a, b - 1, c) + at(a, b + 1, c) + at(a, b, c - 1) + at(a, b, c + 1));
        out[(a * _histN + b) * _histN + c] = (1 - u) * s / 5 / math.max(1, tot) + u / K;
      }
    }
  }
  return out;
}

Float64List _openMask(Float64List post, int W) {
  final b = Float64List(post.length);
  for (var i = 0; i < post.length; i++) {
    if (post[i] > .5) b[i] = 1;
  }
  final er = boxMean(b, W, 1);
  for (var i = 0; i < er.length; i++) {
    er[i] = er[i] > .99 ? 1 : 0;
  }
  final di = boxMean(er, W, 1);
  final out = Float64List(post.length);
  for (var i = 0; i < out.length; i++) {
    out[i] = di[i] > 0 && b[i] > 0 ? post[i] : math.min(post[i], .4);
  }
  return out;
}

List<bool> _keepFigure(Float64List post, Float64List op, Int8List seed, int W, int near) {
  final fgc = List<bool>.filled(W * W, false);
  final q = <int>[];
  for (var i = 0; i < seed.length; i++) {
    if (seed[i] > 0 && op[i] > .5) {
      fgc[i] = true;
      q.add(i);
    }
  }
  const nb = [
    [1, 0],
    [-1, 0],
    [0, 1],
    [0, -1]
  ];
  while (q.isNotEmpty) {
    final i = q.removeLast();
    final x = i % W, y = i ~/ W;
    for (final d in nb) {
      final xx = x + d[0], yy = y + d[1];
      if (xx < 0 || yy < 0 || xx >= W || yy >= W) continue;
      final j = yy * W + xx;
      if (!fgc[j] && op[j] > .5 && seed[j] >= 0) {
        fgc[j] = true;
        q.add(j);
      }
    }
  }
  // Distancia (en puntos) a lo ya elegido, hasta «near».
  final dist = Int32List(W * W)..fillRange(0, W * W, -1);
  final bq = Queue<int>();
  for (var i = 0; i < fgc.length; i++) {
    if (fgc[i]) {
      dist[i] = 0;
      bq.add(i);
    }
  }
  while (bq.isNotEmpty) {
    final i = bq.removeFirst();
    if (dist[i] >= near) continue;
    final x = i % W, y = i ~/ W;
    for (final d in nb) {
      final xx = x + d[0], yy = y + d[1];
      if (xx < 0 || yy < 0 || xx >= W || yy >= W) continue;
      final j = yy * W + xx;
      if (dist[j] < 0) {
        dist[j] = dist[i] + 1;
        bq.add(j);
      }
    }
  }
  // Piezas sueltas claramente del personaje cerca (adornos, borlas).
  final seenP = List<bool>.filled(W * W, false);
  for (var s0 = 0; s0 < post.length; s0++) {
    if (fgc[s0] || seenP[s0] || post[s0] <= .5 || seed[s0] < 0) continue;
    final comp = [s0];
    seenP[s0] = true;
    var close = false;
    var sum = 0.0;
    for (var k = 0; k < comp.length; k++) {
      final i = comp[k];
      sum += post[i];
      if (dist[i] >= 0) close = true;
      final x = i % W, y = i ~/ W;
      for (final d in nb) {
        final xx = x + d[0], yy = y + d[1];
        if (xx < 0 || yy < 0 || xx >= W || yy >= W) continue;
        final j = yy * W + xx;
        if (!seenP[j] && !fgc[j] && post[j] > .5 && seed[j] >= 0) {
          seenP[j] = true;
          comp.add(j);
        }
      }
    }
    if (close && sum / comp.length > .78 && comp.length >= 3) {
      for (final i in comp) {
        fgc[i] = true;
      }
    }
  }
  // Huecos: zonas de fondo pequeñas rodeadas de personaje.
  final seen = List<bool>.filled(W * W, false);
  final limit = W * W ~/ 20;
  for (var s = 0; s < fgc.length; s++) {
    if (fgc[s] || seen[s]) continue;
    final comp = [s];
    seen[s] = true;
    var edge = false;
    for (var k = 0; k < comp.length; k++) {
      final i = comp[k];
      final x = i % W, y = i ~/ W;
      if (x == 0 || y == 0 || x == W - 1 || y == W - 1 || seed[i] < 0) edge = true;
      for (final d in nb) {
        final xx = x + d[0], yy = y + d[1];
        if (xx < 0 || yy < 0 || xx >= W || yy >= W) continue;
        final j = yy * W + xx;
        if (!fgc[j] && !seen[j]) {
          seen[j] = true;
          comp.add(j);
        }
      }
    }
    if (!edge && comp.length < limit) {
      for (final i in comp) {
        fgc[i] = true;
      }
    }
  }
  return fgc;
}

/// Silueta de retrato estándar (cabeza con pelo, cuello y hombros), 0–1.
double geomAt(double u, double v, double hx, double hy, double d, FaceMarks? f) {
  final my = f != null && f.valid ? f.my : hy + .25 * d;
  final ex = (u - hx) / (1.45 * d), ey = (v - hy + .45 * d) / (2.1 * d);
  final head = smoothstep(1.15, .85, math.sqrt(ex * ex + ey * ey));
  final chin = my + .55 * d;
  final t = smoothstep(chin - .1 * d, chin + 1.1 * d, v);
  final half = .45 * d + t * 2.6 * d + .8 * math.max(0, v - chin - 1.1 * d);
  final body = smoothstep(chin - .3 * d, chin, v) * smoothstep(half + .25 * d, half - .25 * d, (u - hx).abs());
  return math.max(head, body);
}

Float32List geomMask(int n, FaceMarks? f) {
  final g = bodyGeom(f);
  final out = Float32List(n * n);
  for (var y = 0; y < n; y++) {
    final v = (y + .5) / n;
    for (var x = 0; x < n; x++) {
      out[y * n + x] = geomAt((x + .5) / n, v, g.hx, g.hy, g.d, f);
    }
  }
  return out;
}

double _bilinearF(Float64List a, int w, double fx, double fy) {
  fx = fx.clamp(0, w - 1.0);
  fy = fy.clamp(0, w - 1.0);
  final x0 = fx.toInt(), y0 = fy.toInt();
  final x1 = math.min(x0 + 1, w - 1), y1 = math.min(y0 + 1, w - 1);
  final ax = fx - x0, ay = fy - y0;
  return a[y0 * w + x0] * (1 - ax) * (1 - ay) + a[y0 * w + x1] * ax * (1 - ay) + a[y1 * w + x0] * (1 - ax) * ay + a[y1 * w + x1] * ax * ay;
}

/// Media en una caja de radio [r] (bordes recortados), en O(n).
Float64List boxMean(Float64List src, int w, int r) {
  final tmp = Float64List(src.length), out = Float64List(src.length);
  for (var y = 0; y < w; y++) {
    final base = y * w;
    var s = 0.0;
    for (var x = 0; x <= r && x < w; x++) {
      s += src[base + x];
    }
    for (var x = 0; x < w; x++) {
      final lo = math.max(0, x - r), hi = math.min(w - 1, x + r);
      tmp[base + x] = s / (hi - lo + 1);
      if (x + r + 1 < w) s += src[base + x + r + 1];
      if (x - r >= 0) s -= src[base + x - r];
    }
  }
  for (var x = 0; x < w; x++) {
    var s = 0.0;
    for (var y = 0; y <= r && y < w; y++) {
      s += tmp[y * w + x];
    }
    for (var y = 0; y < w; y++) {
      final lo = math.max(0, y - r), hi = math.min(w - 1, y + r);
      out[y * w + x] = s / (hi - lo + 1);
      if (y + r + 1 < w) s += tmp[(y + r + 1) * w + x];
      if (y - r >= 0) s -= tmp[(y - r) * w + x];
    }
  }
  return out;
}

/// Filtro guiado (He et al.): suaviza [p] siguiendo los bordes de la guía [I].
Float64List guidedFilter(Float64List I, Float64List p, int w, int r, double eps) {
  final n = I.length;
  final ip = Float64List(n), ii = Float64List(n);
  for (var k = 0; k < n; k++) {
    ip[k] = I[k] * p[k];
    ii[k] = I[k] * I[k];
  }
  final mI = boxMean(I, w, r), mp = boxMean(p, w, r), mIp = boxMean(ip, w, r), mII = boxMean(ii, w, r);
  final a = Float64List(n), b = Float64List(n);
  for (var k = 0; k < n; k++) {
    final v = mII[k] - mI[k] * mI[k];
    a[k] = (mIp[k] - mI[k] * mp[k]) / (v + eps);
    b[k] = mp[k] - a[k] * mI[k];
  }
  final ma = boxMean(a, w, r), mb = boxMean(b, w, r);
  final out = Float64List(n);
  for (var k = 0; k < n; k++) {
    out[k] = (ma[k] * I[k] + mb[k]).clamp(0.0, 1.0);
  }
  return out;
}

/// El fondo sin el personaje: rellena la silueta con los colores de
/// alrededor, de lo grueso a lo fino (push-pull).
Rgba backPlate(Rgba img, Float32List mask) {
  final n = img.n;
  final grow = Float64List(n * n);
  for (var i = 0; i < grow.length; i++) {
    grow[i] = mask[i];
  }
  final gm = boxMean(grow, n, math.max(2, n ~/ 120));
  final levels = <({int w, Float64List c, Float64List wgt})>[];
  var cur = (w: n, c: Float64List(n * n * 4), wgt: Float64List(n * n));
  for (var k = 0; k < n * n; k++) {
    final double wt = 1 - math.min(1.0, 4 * gm[k]);
    cur.wgt[k] = wt;
    for (var c = 0; c < 4; c++) {
      cur.c[k * 4 + c] = img.pix[k * 4 + c] * wt;
    }
  }
  levels.add(cur);
  while (cur.w > 1) {
    final w = (cur.w + 1) ~/ 2;
    final nx = (w: w, c: Float64List(w * w * 4), wgt: Float64List(w * w));
    for (var y = 0; y < cur.w; y++) {
      for (var x = 0; x < cur.w; x++) {
        final k = y * cur.w + x, j = (y ~/ 2) * w + x ~/ 2;
        nx.wgt[j] += cur.wgt[k];
        for (var c = 0; c < 4; c++) {
          nx.c[j * 4 + c] += cur.c[k * 4 + c];
        }
      }
    }
    for (var j = 0; j < nx.wgt.length; j++) {
      if (nx.wgt[j] > 0) {
        final s = math.min(1.0, nx.wgt[j]) / nx.wgt[j];
        for (var c = 0; c < 4; c++) {
          nx.c[j * 4 + c] *= s;
        }
        nx.wgt[j] = math.min(1.0, nx.wgt[j]);
      }
    }
    levels.add(nx);
    cur = nx;
  }
  final top = levels.last;
  if (top.wgt[0] > 0) {
    for (var c = 0; c < 4; c++) {
      top.c[c] /= top.wgt[0];
    }
    top.wgt[0] = 1;
  }
  for (var l = levels.length - 2; l >= 0; l--) {
    final up = levels[l + 1], lv = levels[l];
    for (var y = 0; y < lv.w; y++) {
      for (var x = 0; x < lv.w; x++) {
        final k = y * lv.w + x;
        final wt = lv.wgt[k];
        if (wt >= 1) continue;
        final fx = ((x + .5) / 2 - .5).clamp(0.0, up.w - 1.0), fy = ((y + .5) / 2 - .5).clamp(0.0, up.w - 1.0);
        final x0 = fx.toInt(), y0 = fy.toInt();
        final x1 = math.min(x0 + 1, up.w - 1), y1 = math.min(y0 + 1, up.w - 1);
        final ax = fx - x0, ay = fy - y0;
        for (var c = 0; c < 4; c++) {
          final pc = up.c[(y0 * up.w + x0) * 4 + c] * (1 - ax) * (1 - ay) +
              up.c[(y0 * up.w + x1) * 4 + c] * ax * (1 - ay) +
              up.c[(y1 * up.w + x0) * 4 + c] * (1 - ax) * ay +
              up.c[(y1 * up.w + x1) * 4 + c] * ax * ay;
          lv.c[k * 4 + c] += (1 - wt) * pc;
        }
        lv.wgt[k] = 1;
      }
    }
  }
  final out = Rgba(n);
  final c0 = levels.first.c;
  for (var i = 0; i < out.pix.length; i++) {
    out.pix[i] = (c0[i] + .5).toInt().clamp(0, 255);
  }
  return out;
}
