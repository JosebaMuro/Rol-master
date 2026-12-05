import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Zona de la cabeza y los hombros dentro de una imagen de cuerpo entero.
///
/// Se busca la figura comparando cada píxel con el color del fondo (el de
/// las esquinas: el cuerpo entero se pide «sobre fondo liso»). La cabeza es
/// lo más alto de la figura; el recorte es un cuadrado de algo más de un
/// tercio de su altura, centrado en la cabeza. Si no se distingue la figura
/// se supone que ocupa toda la imagen, de pie y centrada.
///
/// [rgba] son los píxeles de la imagen (4 bytes por píxel, fila a fila).
/// Devuelve (x, y, lado) en píxeles de la imagen.
(int, int, int) headBox(Uint8List rgba, int w, int h) {
  if (w < 16 || h < 16 || rgba.length < w * h * 4) return (0, 0, min(w, h));
  int at(int x, int y) => (y * w + x) * 4;

  // Color del fondo: media de las cuatro esquinas.
  final patch = max(2, min(w, h) ~/ 32);
  var r = 0, g = 0, b = 0, n = 0;
  for (final (cx, cy) in [(0, 0), (w - patch, 0), (0, h - patch), (w - patch, h - patch)]) {
    for (var y = cy; y < cy + patch; y++) {
      for (var x = cx; x < cx + patch; x++) {
        final i = at(x, y);
        r += rgba[i];
        g += rgba[i + 1];
        b += rgba[i + 2];
        n++;
      }
    }
  }
  r ~/= n;
  g ~/= n;
  b ~/= n;
  bool figure(int x, int y) {
    final i = at(x, y);
    return (rgba[i] - r).abs() + (rgba[i + 1] - g).abs() + (rgba[i + 2] - b).abs() > 60;
  }

  // Filas con figura (descontando ruido: al menos un 2 % del ancho).
  final minCount = max(3, w ~/ 50);
  final counts = List<int>.filled(h, 0);
  for (var y = 0; y < h; y++) {
    var c = 0;
    for (var x = 0; x < w; x++) {
      if (figure(x, y)) c++;
    }
    counts[y] = c;
  }
  var top = counts.indexWhere((c) => c >= minCount && c < w * 0.95);
  var bottom = counts.lastIndexWhere((c) => c >= minCount && c < w * 0.95);
  if (top < 0 || bottom - top < h * 0.35) {
    // No se ve la figura: de pie, ocupando casi toda la altura.
    top = (h * 0.03).round();
    bottom = (h * 0.97).round();
  }
  final height = bottom - top;

  // Centro de la cabeza: centro de los píxeles de figura de la parte alta.
  var sumX = 0, cnt = 0;
  final headEnd = min(h, top + max(4, (height * 0.12).round()));
  for (var y = top; y < headEnd; y++) {
    for (var x = 0; x < w; x++) {
      if (figure(x, y)) {
        sumX += x;
        cnt++;
      }
    }
  }
  final cx = cnt == 0 ? w ~/ 2 : sumX ~/ cnt;

  final side = (height * 0.36).round().clamp(min(w, h) ~/ 4, min(w, h)).toInt();
  final x0 = (cx - side ~/ 2).clamp(0, w - side).toInt();
  final y0 = (top - (side * 0.08).round()).clamp(0, h - side).toInt();
  return (x0, y0, side);
}

/// Recorta la cabeza y los hombros de una imagen de cuerpo entero ([bytes],
/// PNG/JPEG/WebP) y la devuelve como PNG de [outW]×[outH], para usarla como
/// punto de partida del retrato. null si no se puede leer la imagen.
Future<Uint8List?> headCrop(Uint8List bytes, int outW, int outH) async {
  ui.Image? src;
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    src = (await codec.getNextFrame()).image;
    codec.dispose();
    final data = await src.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return null;
    final (x, y, side) = headBox(data.buffer.asUint8List(), src.width, src.height);
    // Para un retrato no cuadrado se recorta con su misma forma.
    final cropW = outW >= outH ? side : (side * outW / outH).round();
    final cropH = outW >= outH ? (side * outH / outW).round() : side;
    final rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec);
    canvas.drawImageRect(
      src,
      ui.Rect.fromLTWH(x.toDouble(), y.toDouble(), cropW.toDouble(), cropH.toDouble()),
      ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    final out = await rec.endRecording().toImage(outW, outH);
    final png = await out.toByteData(format: ui.ImageByteFormat.png);
    out.dispose();
    return png?.buffer.asUint8List();
  } catch (_) {
    return null;
  } finally {
    src?.dispose();
  }
}
