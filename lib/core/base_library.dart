import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'db.dart';
import 'models.dart';
import 'portable.dart';
import 'scenes.dart';
import 'settings.dart';

/// Tipo de personaje de la biblioteca base («guerrero», «posadero»…). Cada
/// uno tiene retrato y cuerpo entero, en versión de hombre y de mujer salvo
/// las criaturas.
class Archetype {
  const Archetype(this.id, this.name, this.keywords, {this.gendered = true, this.feminine = const []});
  final String id;
  final String name;

  /// Palabras (normalizadas, sin tildes) que delatan este tipo de personaje.
  final List<String> keywords;

  /// Palabras que además dicen que es una mujer («posadera», «reina»…).
  final List<String> feminine;

  /// false para criaturas (un solo modelo).
  final bool gendered;
}

/// Pista de música de la biblioteca base (ver `assets/base/musica.json`).
class BaseTrack {
  const BaseTrack({required this.situation, required this.title, required this.file, required this.author, required this.license, required this.source});
  final String situation;
  final String title;
  final String file;
  final String author;
  final String license;
  final String source;

  /// Ruta del asset dentro de la app.
  String get asset => 'assets/base/musica/$file';

  factory BaseTrack.fromJson(Map<String, dynamic> j) => BaseTrack(
        situation: j['situacion'] as String,
        title: j['titulo'] as String,
        file: j['fichero'] as String,
        author: (j['autor'] ?? '') as String,
        license: (j['licencia'] ?? '') as String,
        source: (j['fuente'] ?? '') as String,
      );
}

/// Biblioteca de recursos que trae la app de serie, para que una partida
/// tenga imágenes y música sin que el usuario añada nada:
///
/// * un fondo para cada tipo de escena ([Scenes.kinds]),
/// * retrato y figura de cuerpo entero para arquetipos de PNJ, que se
///   asignan solos a los PNJ que aún no tienen imagen ([archetypeFor]),
/// * dos pistas de música por cada situación del menú de música.
///
/// Las imágenes las dibujó Z-Image Turbo (licencia Apache 2.0) con
/// `tool/recursos_base/generar_imagenes.py`; la música es de Kevin MacLeod
/// (incompetech.com, CC BY 4.0). Todo va como assets de Flutter
/// (`assets/base/`). Los fondos se copian a la carpeta de datos (viajan en
/// los `.rolpack`), las pistas suenan directamente desde la app (su ruta en la
/// BD empieza por [assetPrefix]) y las imágenes de PNJ se copian a la
/// campaña al asignarlas.
class BaseLibrary {
  BaseLibrary(this.db, this.settings, this.root, {AssetBundle? bundle}) : bundle = bundle ?? rootBundle;

  final AppDatabase db;
  final AppSettings settings;
  final DataRoot root;
  final AssetBundle bundle;

  /// Prefijo de las rutas de pistas que suenan desde los assets de la app.
  static const assetPrefix = 'asset:';

  /// Origen de las imágenes de PNJ puestas desde la biblioteca base. El
  /// generador las trata como «faltan» y las sustituye cuando puede.
  static const origin = 'base';

  static const imagesDir = 'assets/base/imagenes';

  static const archetypes = <Archetype>[
    Archetype('posadero', 'Posadero', ['posadero', 'tabernero', 'mesonero', 'hostelero', 'camarero', 'cocinero', 'cantinero'],
        feminine: ['posadera', 'tabernera', 'mesonera', 'hostelera', 'camarera', 'cocinera', 'cantinera']),
    Archetype('herrero', 'Herrero', ['herrero', 'armero', 'forjador', 'artesano', 'carpintero', 'minero', 'albanil'],
        feminine: ['herrera', 'armera', 'artesana', 'carpintera', 'minera']),
    Archetype('mercader', 'Mercader', ['mercader', 'comerciante', 'tendero', 'vendedor', 'buhonero', 'prestamista', 'banquero', 'tratante'],
        feminine: ['tendera', 'vendedora', 'buhonera', 'banquera']),
    Archetype('bardo', 'Bardo', ['bardo', 'juglar', 'trovador', 'musico', 'cantante', 'actor', 'poeta', 'cuentacuentos'],
        feminine: ['juglaresa', 'trovadora', 'actriz', 'poetisa', 'barda']),
    Archetype('nigromante', 'Nigromante', ['nigromante', 'cultista', 'sectario', 'brujo oscuro', 'hechicero oscuro', 'lich', 'senor oscuro'],
        feminine: ['sectaria', 'senora oscura']),
    Archetype('brujo', 'Bruja o brujo', ['brujo', 'bruja', 'curandero', 'herbolario', 'chaman', 'hechicera del bosque'],
        feminine: ['bruja', 'curandera', 'herbolaria']),
    Archetype('druida', 'Druida', ['druida', 'guardian del bosque'], feminine: ['guardiana del bosque']),
    Archetype('mago', 'Mago', ['mago', 'hechicero', 'archimago', 'alquimista', 'erudito', 'astrologo', 'encantador', 'brujo de la torre', 'arcano'],
        feminine: ['maga', 'hechicera', 'archimaga', 'alquimista', 'erudita', 'encantadora']),
    Archetype('clerigo', 'Clérigo', ['sacerdote', 'clerigo', 'monje', 'fraile', 'abad', 'obispo', 'paladin', 'inquisidor', 'sanador', 'predicador', 'acolito', 'templario'],
        feminine: ['sacerdotisa', 'monja', 'abadesa', 'priora', 'sanadora', 'acolita', 'novicia']),
    Archetype('noble', 'Noble', ['noble', 'rey', 'principe', 'conde', 'duque', 'baron', 'marques', 'emperador', 'lord', 'senor del castillo', 'aristocrata', 'consejero', 'regente', 'gobernador', 'alcalde', 'cortesano'],
        feminine: ['reina', 'princesa', 'condesa', 'duquesa', 'baronesa', 'marquesa', 'emperatriz', 'dama', 'lady', 'consejera', 'gobernadora', 'alcaldesa', 'cortesana']),
    Archetype('guardia', 'Guardia', ['guardia', 'centinela', 'alguacil', 'carcelero', 'vigia', 'sargento', 'capitan de la guardia', 'soldado de la ciudad'],
        feminine: ['carcelera', 'sargenta', 'capitana de la guardia', 'guardiana']),
    Archetype('marinero', 'Marinero', ['marinero', 'pirata', 'pescador', 'contramaestre', 'capitan del barco', 'corsario', 'grumete', 'navegante'],
        feminine: ['marinera', 'pescadora', 'corsaria', 'capitana del barco', 'navegante']),
    Archetype('picaro', 'Pícaro', ['ladron', 'picaro', 'asesino', 'espia', 'contrabandista', 'carterista', 'bandido', 'rufian', 'forajido', 'salteador', 'estafador', 'informante', 'maton'],
        feminine: ['ladrona', 'picara', 'asesina', 'contrabandista', 'bandida', 'forajida', 'estafadora', 'informante']),
    Archetype('cazador', 'Cazador', ['cazador', 'explorador', 'guardabosques', 'rastreador', 'montaraz', 'arquero', 'batidor', 'trampero'],
        feminine: ['cazadora', 'exploradora', 'rastreadora', 'arquera', 'trampera']),
    Archetype('guerrero', 'Guerrero', ['guerrero', 'soldado', 'mercenario', 'caballero', 'capitan', 'veterano', 'espadachin', 'gladiador', 'luchador', 'comandante', 'barbaro', 'campeon', 'escudero', 'cazarrecompensas'],
        feminine: ['guerrera', 'soldada', 'mercenaria', 'capitana', 'veterana', 'gladiadora', 'luchadora', 'comandante', 'barbara', 'campeona', 'escudera', 'amazona']),
    Archetype('campesino', 'Campesino', ['campesino', 'granjero', 'aldeano', 'pastor', 'molinero', 'labrador', 'lenador', 'panadero', 'sirviente', 'criado', 'mozo', 'jornalero'],
        feminine: ['campesina', 'granjera', 'aldeana', 'pastora', 'molinera', 'labradora', 'panadera', 'sirvienta', 'criada', 'moza', 'lavandera']),
    Archetype('mendigo', 'Mendigo', ['mendigo', 'vagabundo', 'pordiosero', 'indigente'], feminine: ['mendiga', 'vagabunda', 'pordiosera', 'indigente']),
    Archetype('nino', 'Niño', ['nino', 'muchacho', 'chiquillo', 'huerfano', 'crio', 'aprendiz', 'paje'], feminine: ['nina', 'muchacha', 'chiquilla', 'huerfana', 'cria', 'aprendiza']),
    Archetype('anciano', 'Anciano', ['anciano', 'viejo', 'sabio', 'ermitano', 'abuelo', 'vidente', 'oraculo', 'profeta', 'cronista'],
        feminine: ['anciana', 'vieja', 'sabia', 'ermitana', 'abuela', 'profetisa', 'adivina']),
    Archetype('enano', 'Enano', ['enano'], feminine: ['enana']),
    Archetype('elfo', 'Elfo', ['elfo', 'elfico', 'semielfo'], feminine: ['elfa', 'semielfa']),
    Archetype('orco', 'Orco', ['orco', 'semiorco', 'ogro', 'hobgoblin'], gendered: false),
    Archetype('goblin', 'Goblin', ['goblin', 'trasgo', 'duende', 'kobold', 'gnomo malvado'], gendered: false),
    Archetype('esqueleto', 'Esqueleto', ['esqueleto', 'huesos', 'caballero muerto'], gendered: false),
    Archetype('zombi', 'Zombi', ['zombi', 'zombie', 'muerto viviente', 'no muerto', 'cadaver', 'necrofago', 'ghoul'], gendered: false),
    Archetype('vampiro', 'Vampiro', ['vampiro', 'vampiresa', 'chupasangre'], gendered: false),
    Archetype('demonio', 'Demonio', ['demonio', 'diablo', 'infernal', 'diablillo', 'imp'], gendered: false),
    Archetype('licantropo', 'Licántropo', ['licantropo', 'hombre lobo', 'lobo gigante', 'huargo', 'cambiaformas'], gendered: false),
    Archetype('troll', 'Trol', ['troll', 'trol', 'gigante'], gendered: false),
    Archetype('fantasma', 'Fantasma', ['fantasma', 'espectro', 'espiritu', 'aparicion', 'alma en pena', 'banshee'], gendered: false),
    Archetype('dragon', 'Dragón', ['dragon', 'dragona', 'wyrm', 'guiverno', 'sierpe'], gendered: false),
    Archetype('viajero', 'Viajero', ['viajero', 'peregrino', 'forastero', 'desconocido', 'encapuchado', 'mensajero', 'aventurero'],
        feminine: ['viajera', 'peregrina', 'forastera', 'desconocida', 'encapuchada', 'mensajera', 'aventurera']),
  ];

  /// Arquetipo de reserva cuando nada encaja.
  static const fallback = 'viajero';

  static const _womanWords = ['mujer', 'femenina', 'femenino', 'senora', 'chica', 'hembra', 'esposa', 'viuda', 'hija', 'madre', 'hermana', 'ella', 'doncella'];
  static const _manWords = ['hombre', 'masculino', 'senor', 'chico', 'varon', 'esposo', 'viudo', 'hijo', 'padre', 'hermano'];

  /// Id de la imagen base que le toca a un personaje: el arquetipo cuya
  /// palabra aparece antes en [description] (rol, aspecto…) y el sexo
  /// (`guerrero_f`, `mago_m`, `orco`). [gender] es el del PNJ si se sabe.
  static String archetypeFor(String name, String description, {String gender = ''}) {
    final text = ' ${AppDatabase.normalize('$description $name')} ';
    Archetype? best;
    var bestPos = 1 << 30, bestLen = 0;
    var femByWord = false;
    for (final a in archetypes) {
      for (final (w, fem) in [for (final w in a.feminine) (w, true), for (final w in a.keywords) (w, false)]) {
        final m = RegExp('[^a-z]${RegExp.escape(w)}[^a-z]').firstMatch(text);
        if (m == null) continue;
        // Gana la que aparece antes; a la par, la más larga («capitana de la guardia» > «capitana»).
        if (m.start < bestPos || (m.start == bestPos && (w.length > bestLen || (w.length == bestLen && fem)))) {
          bestPos = m.start;
          bestLen = w.length;
          best = a;
          femByWord = fem;
        }
      }
    }
    final a = best ?? archetypes.firstWhere((x) => x.id == fallback);
    if (!a.gendered) return a.id;
    final g = AppDatabase.normalize(gender);
    final bool female;
    if (g.startsWith('muj') || g.startsWith('fem') || g == 'f' || g == 'ella') {
      female = true;
    } else if (g.startsWith('hom') || g.startsWith('var') || g.startsWith('mas') || g == 'm' || g == 'el') {
      female = false;
    } else if (best != null && femByWord) {
      female = true;
    } else {
      final w = _firstOf(text, _womanWords), m = _firstOf(text, _manWords);
      if (w != m) {
        female = w < m;
      } else {
        // Sin pistas: en castellano muchos nombres de mujer acaban en «a».
        final n = AppDatabase.normalize(name.trim().split(RegExp(r'\s+')).first);
        female = n.length > 2 && n.endsWith('a');
      }
    }
    return '${a.id}_${female ? 'f' : 'm'}';
  }

  static int _firstOf(String text, List<String> words) {
    var best = 1 << 30;
    for (final w in words) {
      final m = RegExp('[^a-z]${RegExp.escape(w)}[^a-z]').firstMatch(text);
      if (m != null && m.start < best) best = m.start;
    }
    return best;
  }

  /// Todas las imágenes de personaje (`guerrero_m`, `orco`…).
  static List<String> get characterIds => [
        for (final a in archetypes)
          if (a.gendered) ...['${a.id}_m', '${a.id}_f'] else a.id,
      ];

  static String portraitAsset(String id) => '$imagesDir/retratos/$id.jpg';
  static String fullBodyAsset(String id) => '$imagesDir/cuerpo/$id.jpg';
  static String sceneAsset(String sceneId) => '$imagesDir/escenas/$sceneId.jpg';

  // ------------------------------------------------------------- música

  List<BaseTrack>? _tracks;

  Future<List<BaseTrack>> tracks() async {
    if (_tracks != null) return _tracks!;
    try {
      final j = jsonDecode(await bundle.loadString('assets/base/musica.json')) as Map<String, dynamic>;
      _tracks = [for (final t in (j['pistas'] as List).cast<Map<String, dynamic>>()) BaseTrack.fromJson(t)];
    } catch (e) {
      debugPrint('Biblioteca base sin música: $e');
      _tracks = const [];
    }
    return _tracks!;
  }

  Future<bool> _hasAsset(String key) async {
    try {
      await bundle.load(key);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------- instalación

  /// Lo ya instalado (para no reponer lo que el usuario quite).
  File get _marker => File(p.join(root.root, '.biblioteca_base.json'));

  Set<String> _installed() {
    try {
      return ((jsonDecode(_marker.readAsStringSync()) as Map)['hecho'] as List).cast<String>().toSet();
    } catch (_) {
      return {};
    }
  }

  /// Pone lo que falte de la biblioteca base: fondos de los tipos de escena
  /// que no tengan uno y las pistas de música en su situación. Cada recurso
  /// se pone una sola vez: si el usuario lo quita o lo cambia, no vuelve
  /// (salvo con [force], desde Ajustes). Devuelve cuántos ha puesto.
  Future<int> install({bool force = false}) async {
    final done = force ? <String>{} : _installed();
    var added = 0;

    for (final k in Scenes.kinds) {
      final key = 'fondo:${k.id}';
      if (done.contains(key)) continue;
      final current = settings.sceneBackground(k.id);
      final hasOwn = current.isNotEmpty && File(root.resolve(current)).existsSync();
      if (hasOwn && !force) {
        done.add(key); // el usuario ya eligió el suyo
        continue;
      }
      try {
        final data = await bundle.load(sceneAsset(k.id));
        final dest = p.join(root.backgrounds, 'base_${k.id}.jpg');
        Directory(root.backgrounds).createSync(recursive: true);
        await File(dest).writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
        if (hasOwn && current != root.toStored(dest)) {
          final old = root.resolve(current);
          if (p.isWithin(root.backgrounds, old)) {
            try {
              File(old).deleteSync();
            } catch (_) {}
          }
        }
        settings.setSceneBackground(k.id, root.toStored(dest));
        done.add(key);
        added++;
      } catch (e) {
        debugPrint('Fondo base ${k.id}: $e');
      }
    }

    final situations = {for (final s in db.situations()) AppDatabase.normalize(s.name): s};
    final existing = {for (final t in db.tracks()) t.path};
    for (final t in await tracks()) {
      final key = 'musica:${t.file}';
      final path = '$assetPrefix${t.asset}';
      if (done.contains(key) && !force) continue;
      if (existing.contains(path)) {
        done.add(key);
        continue;
      }
      if (!await _hasAsset(t.asset)) continue; // compilación sin la música
      final sit = situations[AppDatabase.normalize(t.situation)] ?? db.addSituation(t.situation, '🎵');
      db.addTrack(Track(path: path, title: '${t.title} · ${t.author}', situationId: sit.id));
      done.add(key);
      added++;
    }

    try {
      _marker.writeAsStringSync(jsonEncode({'hecho': done.toList()..sort()}));
    } catch (e) {
      debugPrint('No se pudo guardar el estado de la biblioteca base: $e');
    }
    return added;
  }

  /// Bytes de un recurso de la app (null si no viene en esta compilación).
  Future<Uint8List?> asset(String key) async {
    try {
      final data = await bundle.load(key);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } catch (_) {
      return null;
    }
  }

  /// Bytes de la imagen base de un personaje (null si no viene en la app).
  Future<Uint8List?> characterImage(String id, {required bool fullBody}) async {
    try {
      final data = await bundle.load(fullBody ? fullBodyAsset(id) : portraitAsset(id));
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } catch (_) {
      return null;
    }
  }
}
