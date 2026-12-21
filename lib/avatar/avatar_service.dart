// Avatares vivos de los personajes (sistema de avatares de 9000 tokens):
// a partir del retrato de cada PJ o PNJ se detecta la cara (pigo, sin IA),
// se separa el personaje del fondo y se anima en directo: parpadea, mueve los
// labios con su voz, respira y cambia con su estado de ánimo.
//
// Lo que se ajusta de cada personaje (ojos y boca marcados a mano, ánimo
// habitual, palabras clave propias) se guarda en la biblia de la campaña
// (clave `_avatares`), así viaja en los .rolpack y en el PDF no estorba.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import '../core/db.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../images/image_library.dart';
import 'body.dart';
import 'face.dart';
import 'liveportrait.dart';
import 'lp_service.dart';
import 'motion.dart';

/// Ajustes del avatar de un personaje.
class AvatarConfig {
  AvatarConfig({this.face, this.animated = true, this.mood, Map<String, List<String>>? keywords}) : keywords = keywords ?? {};

  /// Ojos y boca guardados (detectados o marcados a mano); null = detectar.
  FaceMarks? face;

  /// false = se ve el retrato quieto.
  bool animated;

  /// Ánimo habitual del personaje cuando no dice nada que lo cambie.
  String? mood;

  /// Palabras clave propias por ánimo (se suman a las de serie).
  Map<String, List<String>> keywords;

  Map<String, dynamic> toJson() => {
        if (face != null) 'cara': face!.toJson(),
        if (!animated) 'animado': false,
        if (mood != null) 'animo': mood,
        if (keywords.values.any((v) => v.isNotEmpty)) 'claves': {for (final e in keywords.entries) if (e.value.isNotEmpty) e.key: e.value},
      };

  static AvatarConfig fromJson(Object? j) {
    if (j is! Map) return AvatarConfig();
    final kw = <String, List<String>>{};
    final k = j['claves'];
    if (k is Map) {
      for (final e in k.entries) {
        if (e.value is List) kw['${e.key}'] = [for (final w in e.value as List) '$w'];
      }
    }
    final mood = j['animo'] as String?;
    return AvatarConfig(
      face: FaceMarks.fromJson(j['cara']),
      animated: j['animado'] != false,
      mood: moods.containsKey(mood) ? mood : null,
      keywords: kw,
    );
  }
}

/// Todo lo que hace falta para animar a un personaje (se calcula una vez).
class AvatarRig {
  AvatarRig({required this.base, required this.face, required this.body, required this.detected});

  /// Retrato recortado en cuadrado (256×256).
  final Rgba base;
  final FaceMarks face;
  final BodyField body;

  /// true si la cara se encontró en la imagen (o se marcó a mano); false si se
  /// supone la de un retrato centrado.
  final bool detected;
}

class AvatarService extends ChangeNotifier {
  AvatarService(this.db, this.images, {this.settings, String? lpModelDir, String? lpCacheDir}) {
    if (lpModelDir != null && lpCacheDir != null) {
      lp = LpAvatars(modelDir: lpModelDir, cacheDir: lpCacheDir, onChange: notifyListeners);
    }
  }

  final AppDatabase db;
  final ImageLibrary images;
  final AppSettings? settings;

  /// Avatares con IA local (LivePortrait); null en las pruebas.
  LpAvatars? lp;

  /// Si se usa LivePortrait (elegido en Ajustes y con los modelos puestos).
  bool get lpActive => lp != null && settings?.avatarEngine == 'liveportrait' && lp!.modelsReady;

  /// Carpeta del atlas de LivePortrait de un personaje con la cara [face].
  String? lpDir(Campaign c, String name, FaceMarks face) {
    final file = sourceFile(c, name);
    final l = lp;
    if (file == null || l == null || c.id == null) return null;
    return l.atlasDir(c.id!, AppDatabase.normalize(name), file, face, settings?.lpMoods ?? true);
  }

  /// Cómo va el atlas de LivePortrait del personaje (null si no se ha pedido).
  LpProgress? lpProgress(Campaign c, String name, FaceMarks face) {
    final dir = lpDir(c, name, face);
    if (dir == null) return null;
    if (lp!.isComplete(dir)) {
      final n = lpPlan(moods: settings?.lpMoods ?? true).length;
      return LpProgress(n, n);
    }
    return lp!.progressOf(dir);
  }

  /// Los fotogramas de LivePortrait del personaje (los que ya estén); si
  /// faltan y [start], se empiezan a preparar en segundo plano.
  Future<LpAtlas?> lpAtlas(Campaign c, String name, FaceMarks face, {bool start = true}) {
    final dir = lpDir(c, name, face);
    final file = sourceFile(c, name);
    if (!lpActive || dir == null || file == null) return Future.value(null);
    return lp!.atlas(dir, file, face, moods: settings?.lpMoods ?? true, start: start);
  }

  /// Vuelve a preparar el atlas (tras un fallo).
  void lpRetry(Campaign c, String name, FaceMarks face) {
    final dir = lpDir(c, name, face);
    final file = sourceFile(c, name);
    if (dir == null || file == null) return;
    lp!.retry(dir, file, face, moods: settings?.lpMoods ?? true);
  }

  static const bibleKey = '_avatares';
  static const size = 256;

  Uint8List? _faceCascade, _pupilCascade;
  final Map<String, Future<AvatarRig?>> _rigs = {};

  Future<(Uint8List, Uint8List)> _cascades() async {
    _faceCascade ??= (await rootBundle.load('assets/avatar/facefinder')).buffer.asUint8List();
    _pupilCascade ??= (await rootBundle.load('assets/avatar/puploc')).buffer.asUint8List();
    return (_faceCascade!, _pupilCascade!);
  }

  // ------------------------------------------------------------ ajustes

  Campaign _fresh(Campaign c) => (c.id == null ? null : db.campaign(c.id!)) ?? c;

  AvatarConfig config(Campaign c, String name) {
    final all = _fresh(c).bible[bibleKey];
    return AvatarConfig.fromJson(all is Map ? all[AppDatabase.normalize(name)] : null);
  }

  void save(Campaign c, String name, AvatarConfig cfg) {
    final fresh = _fresh(c);
    final all = fresh.bible[bibleKey] is Map ? Map<String, dynamic>.from(fresh.bible[bibleKey] as Map) : <String, dynamic>{};
    final j = cfg.toJson();
    if (j.isEmpty) {
      all.remove(AppDatabase.normalize(name));
    } else {
      all[AppDatabase.normalize(name)] = j;
    }
    fresh.bible[bibleKey] = all;
    // La copia que tenga la pantalla también, para que no lo pise al guardar.
    c.bible[bibleKey] = all;
    db.updateCampaign(fresh);
    _rigs.removeWhere((k, _) => k.startsWith('${c.id}|${AppDatabase.normalize(name)}|'));
    notifyListeners();
  }

  /// Ánimo con el que aparece el personaje al decir [text].
  String? moodFor(Campaign c, String name, String? text) {
    final cfg = config(c, name);
    final m = text == null ? null : guessMood(text, extra: cfg.keywords);
    return m ?? cfg.mood;
  }

  // ------------------------------------------------------------ animación

  /// Imagen de la que sale el avatar: el retrato o, si no hay, el cuerpo entero.
  File? sourceFile(Campaign c, String name) =>
      images.fileOf(c.id!, ImageRecord.portrait, name) ?? images.fileOf(c.id!, ImageRecord.fullBody, name);

  /// Prepara el avatar del personaje (con [face] para probar unas marcas sin
  /// guardarlas). Pesado: se hace en otro hilo y se recuerda.
  Future<AvatarRig?> rig(Campaign c, String name, {FaceMarks? face}) {
    final file = sourceFile(c, name);
    if (file == null) return Future.value(null);
    final cfg = config(c, name);
    final marks = face ?? cfg.face;
    final stamp = file.statSync().modified.millisecondsSinceEpoch;
    final key = '${c.id}|${AppDatabase.normalize(name)}|${file.path}|$stamp|${marks?.toJson()}';
    final known = _rigs[key];
    if (known != null) return known;
    if (_rigs.length > 24) _rigs.remove(_rigs.keys.first);
    final fut = _build(file, marks).then((r) {
      // La cara detectada se guarda para no volver a buscarla.
      if (r != null && marks == null && r.detected) {
        final now = config(c, name);
        if (now.face == null) {
          now.face = r.face;
          final fresh = _fresh(c);
          final all = fresh.bible[bibleKey] is Map ? Map<String, dynamic>.from(fresh.bible[bibleKey] as Map) : <String, dynamic>{};
          all[AppDatabase.normalize(name)] = now.toJson();
          fresh.bible[bibleKey] = all;
          c.bible[bibleKey] = all;
          db.updateCampaign(fresh);
        }
      }
      return r;
    }, onError: (Object e) {
      debugPrint('Avatar de $name: $e');
      return null;
    });
    _rigs[key] = fut;
    return fut;
  }

  /// Busca otra vez la cara en el retrato (descarta lo marcado a mano).
  Future<FaceMarks?> detect(Campaign c, String name) async {
    final file = sourceFile(c, name);
    if (file == null) return null;
    final (ff, pl) = await _cascades();
    final bytes = await file.readAsBytes();
    return Isolate.run(() {
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return null;
      loadCascades(ff, pl);
      return detectFace(squareBase(decoded, 512));
    });
  }

  Future<AvatarRig?> _build(File file, FaceMarks? marks) async {
    final (ff, pl) = await _cascades();
    final bytes = await file.readAsBytes();
    final r = await Isolate.run(() {
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return null;
      final base = squareBase(decoded, size);
      var face = marks;
      var detected = marks != null;
      if (face == null) {
        loadCascades(ff, pl);
        face = detectFace(squareBase(decoded, 512));
        detected = face != null;
      }
      face ??= FaceMarks.typical;
      final mask = figureMask(base, face);
      final plate = backPlate(base, mask);
      return (base.pix, face, detected, mask, plate.pix);
    });
    if (r == null) return null;
    final base = Rgba.from(size, r.$1);
    return AvatarRig(
      base: base,
      face: r.$2,
      detected: r.$3,
      body: BodyField.withMask(size, r.$2, r.$4, Rgba.from(size, r.$5)),
    );
  }
}
