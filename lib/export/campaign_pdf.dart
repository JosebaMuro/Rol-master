import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'package:image/image.dart' as img;
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// Imagen ya preparada para el PDF (JPEG reducido) con su tamaño.
class PdfPicture {
  const PdfPicture(this.bytes, this.width, this.height);
  final Uint8List bytes;
  final int width;
  final int height;

  double get aspect => height == 0 ? 1 : width / height;

  /// Decodifica cualquier formato habitual (PNG, JPEG, WebP, GIF, BMP), lo
  /// reduce a [maxSide] píxeles y lo vuelve a codificar en JPEG para que el
  /// PDF no pese cientos de megas. null si no es una imagen válida.
  static Future<PdfPicture?> prepare(Uint8List raw, {int maxSide = 1200}) async {
    if (raw.isEmpty) return null;
    try {
      return await Isolate.run(() => prepareSync(raw, maxSide: maxSide));
    } catch (_) {
      return null;
    }
  }

  static PdfPicture? prepareSync(Uint8List raw, {int maxSide = 1200}) {
    var im = img.decodeImage(raw);
    if (im == null) return null;
    if (im.width > maxSide || im.height > maxSide) {
      im = im.width >= im.height
          ? img.copyResize(im, width: maxSide, interpolation: img.Interpolation.average)
          : img.copyResize(im, height: maxSide, interpolation: img.Interpolation.average);
    }
    if (im.hasAlpha) {
      // JPEG no tiene transparencia: se pone sobre fondo blanco.
      final bg = img.Image(width: im.width, height: im.height)..clear(img.ColorRgb8(255, 255, 255));
      im = img.compositeImage(bg, im);
    }
    return PdfPicture(Uint8List.fromList(img.encodeJpg(im, quality: 82)), im.width, im.height);
  }
}

/// Personaje (PJ, PNJ o antagonista) con su ficha y sus imágenes.
class PdfCharacter {
  PdfCharacter({
    required this.name,
    this.subtitle = '',
    this.fields = const [],
    this.masterFields = const [],
    this.portrait,
    this.fullBody,
  });
  final String name;
  final String subtitle;

  /// Etiqueta → texto.
  final List<(String, String)> fields;

  /// Lo que sólo debe leer el máster (secretos).
  final List<(String, String)> masterFields;
  final PdfPicture? portrait;
  final PdfPicture? fullBody;
}

class PdfPlace {
  PdfPlace({required this.name, this.description = '', this.picture});
  final String name;
  final String description;
  final PdfPicture? picture;
}

class PdfMapPage {
  PdfMapPage({required this.title, required this.picture, this.rooms = const []});
  final String title;
  final PdfPicture picture;

  /// (número, título, texto) de cada sala.
  final List<(String, String, String)> rooms;
}

/// Todo lo que va en el PDF de una campaña.
class CampaignPdfData {
  CampaignPdfData({
    required this.title,
    this.subtitle = '',
    this.previousPart = '',
    this.premise = '',
    this.hook = '',
    this.setting = '',
    this.acts = const [],
    this.actPhases = const [],
    this.actScenes = const [],
    this.rhythm = '',
    this.book = const [],
    this.villain,
    this.players = const [],
    this.npcs = const [],
    this.places = const [],
    this.factions = const [],
    this.maps = const [],
    this.chronicle = const [],
    this.memory = '',
    this.secrets = const [],
    this.clues = const [],
    this.endings = const [],
    this.cover,
    DateTime? date,
  }) : date = date ?? DateTime.now();

  final String title;
  final String subtitle;
  final String previousPart;
  final String premise;
  final String hook;
  final String setting;

  /// (título, resumen, objetivo, giro, imagen) de cada acto.
  final List<(String, String, String, String, PdfPicture?)> acts;

  /// Parte de la historia de cada acto (inicio, nudo, final), en el mismo orden.
  final List<String> actPhases;

  /// (tipo, título, descripción) de las escenas previstas de cada acto.
  final List<List<(String, String, String)>> actScenes;

  /// Reparto sorteado de tipos de escena («Intriga 24 %, Humor 18 %…»).
  final String rhythm;

  /// (título del capítulo, texto) del libro de la campaña.
  final List<(String, String)> book;
  final PdfCharacter? villain;
  final List<PdfCharacter> players;
  final List<PdfCharacter> npcs;
  final List<PdfPlace> places;

  /// (nombre, objetivo).
  final List<(String, String)> factions;
  final List<PdfMapPage> maps;

  /// (título de la sesión, resumen).
  final List<(String, String)> chronicle;
  final String memory;
  final List<String> secrets;
  final List<String> clues;
  final List<String> endings;
  final PdfPicture? cover;
  final DateTime date;
}

/// Maqueta el PDF ilustrado de una campaña: portada, historia, actos,
/// personajes con retrato y cuerpo entero, lugares con su escena, mapas,
/// crónica de lo jugado y un apartado final sólo para el máster.
class CampaignPdf {
  CampaignPdf._(this.data);
  final CampaignPdfData data;

  static List<int> render(CampaignPdfData data) => CampaignPdf._(data)._render();

  // ------------------------------------------------------------- estilo
  static const _margin = 50.0;
  static const _footer = 26.0;
  static final _ink = PdfColor(38, 32, 28);
  static final _accent = PdfColor(122, 46, 31);
  static final _muted = PdfColor(110, 100, 92);
  static final _rule = PdfColor(205, 190, 170);
  static final _paperDark = PdfColor(27, 23, 20);
  static final _master = PdfColor(250, 240, 230);

  final _body = PdfStandardFont(PdfFontFamily.timesRoman, 11);
  final _italic = PdfStandardFont(PdfFontFamily.timesRoman, 11, style: PdfFontStyle.italic);
  final _label = PdfStandardFont(PdfFontFamily.helvetica, 8.5, style: PdfFontStyle.bold);
  final _h1 = PdfStandardFont(PdfFontFamily.helvetica, 22, style: PdfFontStyle.bold);
  final _h2 = PdfStandardFont(PdfFontFamily.helvetica, 15, style: PdfFontStyle.bold);
  final _h3 = PdfStandardFont(PdfFontFamily.helvetica, 12, style: PdfFontStyle.bold);
  final _small = PdfStandardFont(PdfFontFamily.helvetica, 8);

  late PdfDocument _doc;
  late PdfSection _section;
  late PdfPage _page;
  double _y = 0;
  late double _w;
  late double _h;

  List<int> _render() {
    _doc = PdfDocument();
    _doc.documentInformation
      ..title = clean(data.title)
      ..subject = 'Campaña de rol'
      ..creator = 'Amo del Calabozo';
    _doc.pageSettings.size = PdfPageSize.a4;

    _cover();

    _section = _doc.sections!.add();
    _section.pageSettings.size = PdfPageSize.a4;
    _section.pageSettings.margins.all = _margin;
    _newPage();
    _story();
    _bookChapter();
    _actsChapter();
    _villainChapter();
    _charactersChapter('Personajes jugadores', data.players);
    _charactersChapter('Personajes no jugadores', data.npcs);
    _placesChapter();
    _factionsChapter();
    _mapsChapter();
    _chronicleChapter();
    _masterChapter();
    _footers();

    final bytes = _doc.saveSync();
    _doc.dispose();
    return bytes;
  }

  // ------------------------------------------------------------- portada
  void _cover() {
    final section = _doc.sections!.add();
    section.pageSettings.size = PdfPageSize.a4;
    section.pageSettings.margins.all = 0;
    final page = section.pages.add();
    final g = page.graphics;
    final size = page.getClientSize();
    g.drawRectangle(brush: PdfSolidBrush(_paperDark), bounds: Rect.fromLTWH(0, 0, size.width, size.height));
    var top = 70.0;
    final cover = data.cover;
    if (cover != null) {
      var w = size.width;
      var h = w / cover.aspect;
      if (h > size.height * 0.58) {
        h = size.height * 0.58;
        w = h * cover.aspect;
      }
      g.drawImage(PdfBitmap(cover.bytes), Rect.fromLTWH((size.width - w) / 2, 0, w, h));
      g.drawRectangle(brush: PdfSolidBrush(_accent), bounds: Rect.fromLTWH(0, h, size.width, 4));
      top = h + 44;
    }
    final white = PdfSolidBrush(PdfColor(245, 238, 228));
    final soft = PdfSolidBrush(PdfColor(200, 188, 172));
    final center = PdfStringFormat(alignment: PdfTextAlignment.center, lineSpacing: 2);
    final titleFont = PdfStandardFont(PdfFontFamily.helvetica, 30, style: PdfFontStyle.bold);
    final boxW = size.width - 120;
    final title = clean(data.title).toUpperCase();
    final th = titleFont.measureString(title, layoutArea: Size(boxW, 0), format: center).height;
    g.drawString(title, titleFont, brush: white, bounds: Rect.fromLTWH(60, top, boxW, th + 4), format: center);
    top += th + 14;
    final sub = [data.subtitle, if (data.previousPart.isNotEmpty) 'Segunda parte de «${data.previousPart}»']
        .where((e) => e.trim().isNotEmpty)
        .join('\n');
    if (sub.isNotEmpty) {
      final f = PdfStandardFont(PdfFontFamily.helvetica, 11);
      final sh = f.measureString(clean(sub), layoutArea: Size(boxW, 0), format: center).height;
      g.drawString(clean(sub), f, brush: soft, bounds: Rect.fromLTWH(60, top, boxW, sh + 4), format: center);
      top += sh + 18;
    }
    if (data.premise.isNotEmpty) {
      final f = PdfStandardFont(PdfFontFamily.timesRoman, 12.5, style: PdfFontStyle.italic);
      final avail = size.height - 60 - top;
      if (avail > 40) {
        g.drawString(clean(data.premise), f,
            brush: soft,
            bounds: Rect.fromLTWH(70, top, size.width - 140, avail),
            format: PdfStringFormat(alignment: PdfTextAlignment.center, lineSpacing: 3));
      }
    }
    final d = data.date;
    g.drawString(
      'Amo del Calabozo  ·  ${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}',
      _small,
      brush: soft,
      bounds: Rect.fromLTWH(0, size.height - 34, size.width, 12),
      format: PdfStringFormat(alignment: PdfTextAlignment.center),
    );
  }

  // ------------------------------------------------------------- capítulos
  void _story() {
    _chapter('La historia');
    _field('Premisa', data.premise);
    _field('Gancho', data.hook);
    _field('Ambientación', data.setting);
    _field('Ritmo de la historia', data.rhythm);
  }

  void _bookChapter() {
    if (data.book.isEmpty) return;
    _chapter('El libro de la campaña');
    for (var i = 0; i < data.book.length; i++) {
      final (title, text) = data.book[i];
      _ensure(90);
      _heading2('Capítulo ${i + 1}${title.trim().isEmpty ? '' : ' · $title'}');
      for (final raw in text.split('\n')) {
        final line = raw.trim();
        if (line.isEmpty) continue;
        if (line.startsWith('#')) {
          _ensure(60);
          _heading3(line.replaceFirst(RegExp(r'^#+\s*'), ''));
        } else if (line.toLowerCase().startsWith('guía del máster')) {
          _field('Guía del máster', line.replaceFirst(RegExp(r'^[^:]*:\s*'), ''), master: true);
        } else {
          _paragraph(line.replaceAll('**', ''));
        }
      }
      _y += 8;
    }
  }

  void _actsChapter() {
    if (data.acts.isEmpty) return;
    _chapter('Actos');
    for (var i = 0; i < data.acts.length; i++) {
      final (title, summary, goal, twist, pic) = data.acts[i];
      _ensure(90);
      final phase = i < data.actPhases.length ? data.actPhases[i].trim() : '';
      _heading3('Acto ${i + 1}${title.trim().isEmpty ? '' : ' · $title'}${phase.isEmpty ? '' : ' ($phase)'}');
      if (pic != null) _picture(pic, maxH: 210);
      _paragraph(summary);
      _field('Objetivo', goal);
      _field('Giro', twist, master: true);
      final scenes = i < data.actScenes.length ? data.actScenes[i] : const <(String, String, String)>[];
      if (scenes.isNotEmpty) {
        _field(
          'Escenas previstas',
          [for (final (type, t, d) in scenes) '·  $type — $t${d.trim().isEmpty ? '' : ': $d'}'].join('\n'),
          master: true,
        );
      }
      _y += 6;
    }
  }

  void _villainChapter() {
    final v = data.villain;
    if (v == null) return;
    _chapter('El antagonista', need: _cardHeight(v));
    _character(v);
  }

  void _charactersChapter(String title, List<PdfCharacter> list) {
    if (list.isEmpty) return;
    _chapter(title, need: _cardHeight(list.first));
    for (final c in list) {
      _character(c);
    }
  }

  void _placesChapter() {
    if (data.places.isEmpty) return;
    _chapter('Lugares y escenas');
    for (final pl in data.places) {
      _ensure(pl.picture == null ? 70 : 240);
      _heading3(pl.name);
      if (pl.picture != null) _picture(pl.picture!, maxH: 260);
      _paragraph(pl.description);
      _y += 8;
    }
  }

  void _factionsChapter() {
    if (data.factions.isEmpty) return;
    _chapter('Facciones');
    for (final (name, goal) in data.factions) {
      _ensure(50);
      _heading3(name);
      _paragraph(goal);
    }
  }

  void _mapsChapter() {
    for (final m in data.maps) {
      _newPage();
      _bookmark('Mapa · ${m.title}');
      _heading2('Mapa · ${m.title}');
      final maxH = m.rooms.isEmpty ? _h - _footer - _y : (_h - _footer - _y) * 0.62;
      _picture(m.picture, maxH: maxH);
      for (final (n, t, text) in m.rooms) {
        final line = text.trim().isEmpty ? '$n. $t' : '$n. $t: $text';
        _paragraph(line, font: _body, after: 2);
      }
    }
  }

  void _chronicleChapter() {
    if (data.chronicle.isEmpty && data.memory.trim().isEmpty) return;
    _chapter('Crónica de lo jugado');
    for (final (title, summary) in data.chronicle) {
      _ensure(60);
      _heading3(title);
      _paragraph(summary);
    }
    if (data.memory.trim().isNotEmpty) _field('Dónde se quedó la historia', data.memory);
  }

  void _masterChapter() {
    if (data.secrets.isEmpty && data.clues.isEmpty && data.endings.isEmpty) return;
    _chapter('Sólo para el máster');
    _paragraph('Lo que los jugadores no deberían leer antes de tiempo.', font: _italic);
    _list('Secretos', data.secrets);
    _list('Pistas', data.clues);
    _list('Finales posibles', data.endings);
  }

  // ------------------------------------------------------------- piezas
  /// Ficha de un personaje: cuerpo entero a la izquierda, retrato y datos a
  /// la derecha. Sin imágenes, la ficha ocupa todo el ancho.
  void _character(PdfCharacter c) {
    final body = c.fullBody;
    final portrait = c.portrait;
    const imgW = 150.0;
    const gap = 16.0;
    final hasBody = body != null;
    final x = hasBody ? imgW + gap : 0.0;
    final colW = _w - x;
    final bodyH = hasBody ? (imgW / body.aspect).clamp(120.0, 300.0) : 0.0;
    _ensure(hasBody ? bodyH + 10 : 90);
    final startPage = _page;
    final top = _y;

    if (hasBody) {
      final w = bodyH * body.aspect > imgW ? imgW : bodyH * body.aspect;
      _page.graphics.drawImage(PdfBitmap(body.bytes), Rect.fromLTWH((imgW - w) / 2, top, w, bodyH));
      _page.graphics.drawRectangle(pen: PdfPen(_rule, width: 0.6), bounds: Rect.fromLTWH((imgW - w) / 2, top, w, bodyH));
    }

    // Cabecera: nombre y subtítulo, con el retrato a la derecha.
    const pSize = 84.0;
    final headW = portrait != null ? colW - pSize - 12 : colW;
    var y = top;
    if (portrait != null) {
      final ph = pSize;
      final pw = (ph * portrait.aspect).clamp(40.0, pSize);
      _page.graphics.drawImage(PdfBitmap(portrait.bytes), Rect.fromLTWH(_w - pw, top, pw, ph));
      _page.graphics.drawRectangle(pen: PdfPen(_rule, width: 0.6), bounds: Rect.fromLTWH(_w - pw, top, pw, ph));
    }
    y = _drawAt(clean(c.name), _h2, x, y, headW, color: _accent) + 2;
    if (c.subtitle.isNotEmpty) y = _drawAt(clean(c.subtitle), _italic, x, y, headW, color: _muted) + 4;
    if (portrait != null && y < top + pSize + 6) y = top + pSize + 6;

    _y = y;
    for (final (label, text) in c.fields) {
      _field(label, text, x: x, width: colW);
    }
    for (final (label, text) in c.masterFields) {
      _field(label, text, x: x, width: colW, master: true);
    }
    if (identical(_page, startPage) && hasBody && _y < top + bodyH) _y = top + bodyH;
    _y += 10;
    _rule_();
  }

  /// Título de capítulo; [need] es lo que ocupa lo primero que va detrás,
  /// para no dejar el título solo al pie de una página.
  double _cardHeight(PdfCharacter c) {
    final body = c.fullBody;
    return body == null ? 110 : (150 / body.aspect).clamp(120.0, 300.0) + 10;
  }

  void _chapter(String title, {double need = 0}) {
    _ensure(need > 0 ? need + 60 : _h * 0.35);
    if (_y > 1) _y += 10;
    _bookmark(title);
    _heading1(title);
  }

  void _bookmark(String title) {
    final b = _doc.bookmarks.add(clean(title));
    b.destination = PdfDestination(_page, Offset(0, _y));
  }

  void _heading1(String text) {
    _y = _drawAt(clean(text), _h1, 0, _y, _w, color: _accent) + 4;
    _page.graphics.drawLine(PdfPen(_accent, width: 1.4), Offset(0, _y), Offset(_w, _y));
    _y += 14;
  }

  void _heading2(String text) {
    _y = _drawAt(clean(text), _h2, 0, _y, _w, color: _accent) + 8;
  }

  void _heading3(String text) {
    _y = _drawAt(clean(text), _h3, 0, _y, _w, color: _ink) + 4;
  }

  void _rule_() {
    if (_y + 4 > _h - _footer) return;
    _page.graphics.drawLine(PdfPen(_rule, width: 0.5), Offset(0, _y), Offset(_w, _y));
    _y += 12;
  }

  void _field(String label, String text, {double x = 0, double? width, bool master = false}) {
    final t = text.trim();
    if (t.isEmpty) return;
    final w = width ?? _w - x;
    _ensure(34);
    if (master) {
      // Fondo suave para lo que es sólo del máster (si cabe en esta página).
      final lh = _label.measureString(clean(label).toUpperCase(), layoutArea: Size(w, 0)).height;
      final h = lh + 6 + _measure(t, _body, w - 12) + 8;
      if (_y + h < _h - _footer) {
        _page.graphics.drawRectangle(brush: PdfSolidBrush(_master), bounds: Rect.fromLTWH(x, _y, w, h));
      }
      _y = _drawAt(clean(label).toUpperCase(), _label, x + 6, _y + 4, w - 12, color: _accent) + 2;
      _paragraph(t, x: x + 6, width: w - 12, after: 10);
    } else {
      _y = _drawAt(clean(label).toUpperCase(), _label, x, _y, w, color: _muted) + 2;
      _paragraph(t, x: x, width: w, after: 6);
    }
  }

  void _list(String label, List<String> items) {
    final list = items.where((e) => e.trim().isNotEmpty).toList();
    if (list.isEmpty) return;
    _ensure(50);
    _heading3(label);
    for (final e in list) {
      _paragraph('·  ${e.trim()}', after: 3, x: 8);
    }
    _y += 6;
  }

  /// Texto que puede saltar de página. Deja [_y] y [_page] al final.
  void _paragraph(String text, {PdfFont? font, double x = 0, double? width, double after = 6}) {
    final t = clean(text.trim());
    if (t.isEmpty) return;
    final f = font ?? _body;
    final w = width ?? _w - x;
    _ensure(f.height * 2);
    final el = PdfTextElement(
      text: t,
      font: f,
      brush: PdfSolidBrush(_ink),
      format: PdfStringFormat(lineSpacing: 2.5, alignment: PdfTextAlignment.justify),
    );
    final res = el.draw(
      page: _page,
      bounds: Rect.fromLTWH(x, _y, w, _h - _footer - _y),
      format: PdfLayoutFormat(
        layoutType: PdfLayoutType.paginate,
        breakType: PdfLayoutBreakType.fitPage,
        paginateBounds: Rect.fromLTWH(x, 0, w, _h - _footer),
      ),
    );
    if (res != null) {
      _page = res.page;
      _y = res.bounds.bottom + after;
    }
  }

  /// Texto corto en una sola página (títulos, etiquetas). Devuelve dónde acaba.
  double _drawAt(String text, PdfFont font, double x, double y, double w, {PdfColor? color}) {
    final h = font.measureString(text, layoutArea: Size(w, 0)).height;
    _page.graphics.drawString(text, font, brush: PdfSolidBrush(color ?? _ink), bounds: Rect.fromLTWH(x, y, w, h + 2));
    return y + h;
  }

  double _measure(String text, PdfFont font, double w) =>
      font.measureString(clean(text), layoutArea: Size(w, 0), format: PdfStringFormat(lineSpacing: 2.5)).height;

  void _picture(PdfPicture pic, {double? maxH}) {
    var w = _w;
    var h = w / pic.aspect;
    final limit = maxH ?? (_h - _footer) * 0.5;
    if (h > limit) {
      h = limit;
      w = h * pic.aspect;
    }
    _ensure(h + 8);
    final x = (_w - w) / 2;
    _page.graphics.drawImage(PdfBitmap(pic.bytes), Rect.fromLTWH(x, _y, w, h));
    _page.graphics.drawRectangle(pen: PdfPen(_rule, width: 0.6), bounds: Rect.fromLTWH(x, _y, w, h));
    _y += h + 10;
  }

  void _ensure(double needed) {
    if (_y + needed > _h - _footer) _newPage();
  }

  void _newPage() {
    _page = _section.pages.add();
    final s = _page.getClientSize();
    _w = s.width;
    _h = s.height;
    _y = 0;
  }

  void _footers() {
    final pages = _section.pages;
    final n = pages.count;
    final title = clean(data.title);
    for (var i = 0; i < n; i++) {
      final pg = pages[i];
      final g = pg.graphics;
      final y = _h - 12;
      g.drawLine(PdfPen(_rule, width: 0.5), Offset(0, y - 6), Offset(_w, y - 6));
      g.drawString(title, _small, brush: PdfSolidBrush(_muted), bounds: Rect.fromLTWH(0, y, _w * 0.75, 12));
      g.drawString('${i + 2}', _small,
          brush: PdfSolidBrush(_muted),
          bounds: Rect.fromLTWH(_w * 0.75, y, _w * 0.25, 12),
          format: PdfStringFormat(alignment: PdfTextAlignment.right));
    }
  }

  // ------------------------------------------------------------- texto
  static const _replacements = {
    '•': '·', '–': '-', '—': '-', '“': '"', '”': '"', '„': '"', '‘': "'", '’': "'", '‚': "'", '…': '...', '€': 'EUR',
    '‹': '<', '›': '>', '™': '(TM)', 'Œ': 'OE', 'œ': 'oe', 'Š': 'S', 'š': 's', 'Ž': 'Z', 'ž': 'z', 'Ÿ': 'Y',
    '→': '->', '←': '<-', '⇒': '=>', '≈': '~', '≠': '!=', '≤': '<=', '≥': '>=', '′': "'", '″': '"',
    '‐': '-', '‑': '-', '‒': '-', '−': '-', '⁄': '/', '✓': 'v', '✔': 'v', '✗': 'x', '★': '*', '☆': '*',
    ' ': ' ', ' ': ' ', ' ': ' ', ' ': ' ', ' ': ' ', ' ': ' ',
  };

  /// Las fuentes estándar del PDF sólo pintan Latin-1 (todo el español cabe;
  /// los extras de Windows-1252 como «•» o «—» salen mal): se cambia o se
  /// quita lo demás (rayas, comillas curvas, emojis, flechas…).
  static String clean(String s) {
    final out = StringBuffer();
    for (final r in s.runes) {
      final ch = String.fromCharCode(r);
      if (r == 10 || (r >= 0x20 && r <= 0x7e) || (r >= 0xa1 && r <= 0xff)) {
        out.write(ch);
      } else if (r == 9) {
        out.write('  ');
      } else if (_replacements.containsKey(ch)) {
        out.write(_replacements[ch]);
      }
    }
    return out.toString().replaceAll(RegExp(r'[ ]{3,}'), '  ').replaceAll(RegExp(r'\n{3,}'), '\n\n');
  }
}
