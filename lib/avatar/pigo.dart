// Detector de caras y de pupilas de pigo (github.com/esimov/pigo v1.5.1, MIT,
// ver assets/avatar/PIGO-LICENSE.txt), traducido a Dart desde la copia del
// proyecto 9000 tokens (third_party/pigo), con sus mismos arreglos: las
// perturbaciones de puploc son reproducibles y la mediana se toma solo de las
// de cada llamada.

import 'dart:math' as math;
import 'dart:typed_data';

/// Imagen en grises (un byte por punto), [rows] × [cols].
class GrayImage {
  GrayImage(this.pixels, this.rows, this.cols) : dim = cols;
  final Uint8List pixels;
  final int rows;
  final int cols;
  final int dim;
}

class Detection {
  Detection(this.row, this.col, this.scale, this.q);
  final int row;
  final int col;
  final int scale;
  final double q;
}

/// Cascada de caras (fichero facefinder).
class FaceFinder {
  FaceFinder._(this._codes, this._pred, this._thr, this._depth, this._num);

  final Int8List _codes;
  final Float32List _pred;
  final Float32List _thr;
  final int _depth;
  final int _num;

  factory FaceFinder.unpack(Uint8List cascade) {
    final bd = ByteData.sublistView(cascade);
    var pos = 8; // los 8 primeros bytes no se usan
    final depth = bd.getUint32(pos, Endian.little);
    pos += 4;
    final num = bd.getUint32(pos, Endian.little);
    pos += 4;
    final leaves = 1 << depth;
    final codes = <int>[];
    final pred = <double>[];
    final thr = <double>[];
    for (var t = 0; t < num; t++) {
      codes.addAll(const [0, 0, 0, 0]);
      final len = 4 * leaves - 4;
      for (var i = 0; i < len; i++) {
        codes.add(bd.getInt8(pos + i));
      }
      pos += len;
      for (var i = 0; i < leaves; i++) {
        pred.add(bd.getFloat32(pos, Endian.little));
        pos += 4;
      }
      thr.add(bd.getFloat32(pos, Endian.little));
      pos += 4;
    }
    return FaceFinder._(Int8List.fromList(codes), Float32List.fromList(pred), Float32List.fromList(thr), depth, num);
  }

  double _classify(int r, int c, int s, int leaves, Uint8List px, int dim) {
    var root = 0;
    var out = 0.0;
    r *= 256;
    c *= 256;
    if (_num == 0) return 0;
    for (var i = 0; i < _num; i++) {
      var idx = 1;
      for (var j = 0; j < _depth; j++) {
        final b = root + 4 * idx;
        final x1 = ((r + _codes[b] * s) >> 8) * dim + ((c + _codes[b + 1] * s) >> 8);
        final x2 = ((r + _codes[b + 2] * s) >> 8) * dim + ((c + _codes[b + 3] * s) >> 8);
        idx = 2 * idx + (px[x1] <= px[x2] ? 1 : 0);
      }
      out += _pred[leaves * i + idx - leaves];
      if (out <= _thr[i]) return -1;
      root += 4 * leaves;
    }
    return out - _thr[_num - 1];
  }

  List<Detection> run(GrayImage img, {required int minSize, required int maxSize, double shift = .1, double scaleFactor = 1.1}) {
    final out = <Detection>[];
    final leaves = 1 << _depth;
    var scale = minSize;
    while (scale <= maxSize) {
      final step = math.max(shift * scale, 1).toInt();
      final offset = scale ~/ 2 + 1;
      for (var row = offset; row <= img.rows - offset; row += step) {
        for (var col = offset; col <= img.cols - offset; col += step) {
          final q = _classify(row, col, scale, leaves, img.pixels, img.dim);
          if (q > 0) out.add(Detection(row, col, scale, q));
        }
      }
      scale = (scale + math.max(2, scale * scaleFactor - scale)).toInt();
    }
    return out;
  }

  /// Une las detecciones que se solapan (intersección sobre unión).
  static List<Detection> cluster(List<Detection> dets, double iouThreshold) {
    dets.sort((a, b) => a.q.compareTo(b.q));
    double iou(Detection a, Detection b) {
      final r1 = a.row.toDouble(), c1 = a.col.toDouble(), s1 = a.scale.toDouble();
      final r2 = b.row.toDouble(), c2 = b.col.toDouble(), s2 = b.scale.toDouble();
      final oR = math.max(0.0, math.min(r1 + s1 / 2, r2 + s2 / 2) - math.max(r1 - s1 / 2, r2 - s2 / 2));
      final oC = math.max(0.0, math.min(c1 + s1 / 2, c2 + s2 / 2) - math.max(c1 - s1 / 2, c2 - s2 / 2));
      return oR * oC / (s1 * s1 + s2 * s2 - oR * oC);
    }

    final assigned = List<bool>.filled(dets.length, false);
    final clusters = <Detection>[];
    for (var i = 0; i < dets.length; i++) {
      if (assigned[i]) continue;
      var r = 0, c = 0, s = 0, n = 0;
      var q = 0.0;
      for (var j = 0; j < dets.length; j++) {
        if (iou(dets[i], dets[j]) > iouThreshold) {
          assigned[j] = true;
          r += dets[j].row;
          c += dets[j].col;
          s += dets[j].scale;
          q += dets[j].q;
          n++;
        }
      }
      if (n > 0) clusters.add(Detection(r ~/ n, c ~/ n, s ~/ n, q));
    }
    return clusters;
  }
}

/// Resultado del localizador de pupilas.
class Pupil {
  Pupil(this.row, this.col, this.scale);
  final int row;
  final int col;
  final double scale;
}

/// Cascada de pupilas (fichero puploc).
class PupilFinder {
  PupilFinder._(this._codes, this._preds, this._scales, this._stages, this._trees, this._depth);

  final Int8List _codes;
  final Float32List _preds;
  final double _scales;
  final int _stages;
  final int _trees;
  final int _depth;

  factory PupilFinder.unpack(Uint8List cascade) {
    final bd = ByteData.sublistView(cascade);
    var pos = 0;
    final stages = bd.getUint32(pos, Endian.little);
    pos += 4;
    final scales = bd.getFloat32(pos, Endian.little);
    pos += 4;
    final trees = bd.getUint32(pos, Endian.little);
    pos += 4;
    final depth = bd.getUint32(pos, Endian.little);
    pos += 4;
    final leaves = 1 << depth;
    final codes = <int>[];
    final preds = <double>[];
    for (var s = 0; s < stages; s++) {
      for (var t = 0; t < trees; t++) {
        final len = 4 * leaves - 4;
        for (var i = 0; i < len; i++) {
          codes.add(bd.getInt8(pos + i));
        }
        pos += len;
        for (var i = 0; i < leaves * 2; i++) {
          preds.add(bd.getFloat32(pos, Endian.little));
          pos += 4;
        }
      }
    }
    return PupilFinder._(Int8List.fromList(codes), Float32List.fromList(preds), scales, stages, trees, depth);
  }

  List<double> _classify(double r, double c, double s, int leaves, GrayImage img, bool flipV) {
    var root = 0;
    final rows = img.rows, cols = img.cols, px = img.pixels, dim = img.dim;
    for (var i = 0; i < _stages; i++) {
      var dr = 0.0, dc = 0.0;
      for (var j = 0; j < _trees; j++) {
        var idx = 0;
        final sr = s.round();
        for (var k = 0; k < _depth; k++) {
          final b = root + 4 * idx;
          final r1 = math.min(rows - 1, math.max(0, (256 * r.toInt() + _codes[b] * sr) >> 8));
          final r2 = math.min(rows - 1, math.max(0, (256 * r.toInt() + _codes[b + 2] * sr) >> 8));
          final k1 = flipV ? -_codes[b + 1] : _codes[b + 1];
          final k3 = flipV ? -_codes[b + 3] : _codes[b + 3];
          final c1 = math.min(cols - 1, math.max(0, (256 * c.toInt() + k1 * sr) >> 8));
          final c2 = math.min(cols - 1, math.max(0, (256 * c.toInt() + k3 * sr) >> 8));
          idx = 2 * idx + 1 + (px[r1 * dim + c1] > px[r2 * dim + c2] ? 1 : 0);
        }
        final lut = 2 * (_trees * leaves * i + leaves * j + idx - (leaves - 1));
        dr += _preds[lut];
        dc += flipV ? -_preds[lut + 1] : _preds[lut + 1];
        root += 4 * leaves - 4;
      }
      r += dr * s;
      c += dc * s;
      s *= _scales;
    }
    return [r, c, s];
  }

  Pupil run(int row, int col, double scale, GrayImage img, {int perturbs = 63}) {
    final leaves = 1 << _depth;
    perturbs = perturbs.clamp(1, 100);
    final rnd = math.Random(row * 7919 + col);
    final rs = <double>[], cs = <double>[], ss = <double>[];
    for (var i = 0; i < perturbs; i++) {
      final r0 = row + scale * .15 * (.5 - rnd.nextDouble());
      final c0 = col + scale * .15 * (.5 - rnd.nextDouble());
      final s0 = scale * (.925 + .15 * rnd.nextDouble());
      final res = _classify(r0, c0, s0, leaves, img, false);
      rs.add(res[0]);
      cs.add(res[1]);
      ss.add(res[2]);
    }
    rs.sort();
    cs.sort();
    ss.sort();
    final m = perturbs ~/ 2;
    return Pupil(rs[m].toInt(), cs[m].toInt(), ss[m]);
  }
}
