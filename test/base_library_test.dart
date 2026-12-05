import 'dart:convert';
import 'dart:io';

import 'package:director_de_rol/core/base_library.dart';
import 'package:director_de_rol/core/db.dart';
import 'package:director_de_rol/core/models.dart';
import 'package:director_de_rol/core/portable.dart';
import 'package:director_de_rol/core/scenes.dart';
import 'package:director_de_rol/core/settings.dart';
import 'package:director_de_rol/images/image_library.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'fakes.dart';

/// Los assets de la app leídos de la carpeta del proyecto.
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    final f = File(key);
    if (!f.existsSync()) throw StateError('No está: $key');
    final b = f.readAsBytesSync();
    return ByteData.sublistView(b);
  }
}

void main() {
  group('arquetipos', () {
    String a(String name, String desc) => BaseLibrary.archetypeFor(name, desc);

    test('elige el tipo por la descripción y el sexo', () {
      expect(a('Bran', 'Tabernero desconfiado y calvo'), 'posadero_m');
      expect(a('Marta', 'posadera risueña de la Jarra Rota'), 'posadero_f');
      expect(a('Isolda', 'mujer, 40 años, capitana de la guardia'), 'guardia_f');
      expect(a('Aldric', 'hombre, 60, mago de la corte, antiguo soldado'), 'mago_m');
      expect(a('Grishnak', 'orco enorme que manda a los saqueadores'), 'orco');
      expect(a('La Dama Gris', 'reina de los no muertos'), 'noble_f');
      expect(a('Tomás', 'niño huérfano que roba manzanas'), 'nino_m');
      expect(a('Elara', ''), 'viajero_f');
      expect(a('Desconocido', 'un encapuchado misterioso'), 'viajero_m');
      expect(a('Selene', 'elfa exploradora'), 'elfo_f');
      expect(a('Korg', 'el capitán del barco, un pirata tuerto'), 'marinero_m');
    });

    test('el género de la biblia manda', () {
      expect(BaseLibrary.archetypeFor('Alex', 'guerrero', gender: 'mujer'), 'guerrero_f');
      expect(BaseLibrary.archetypeFor('Andrea', 'herrero', gender: 'hombre'), 'herrero_m');
    });

    test('el catálogo coincide con el generador de imágenes', () {
      final py = File('tool/recursos_base/generar_imagenes.py').readAsStringSync();
      final block = py.substring(py.indexOf('ARQUETIPOS = {'), py.indexOf('RETRATO ='));
      final ids = RegExp(r"^    '(\w+)': \(", multiLine: true).allMatches(block).map((m) => m.group(1)).toSet();
      expect(ids, BaseLibrary.archetypes.map((a) => a.id).toSet());
      for (final a in BaseLibrary.archetypes) {
        final single = RegExp("'${a.id}': \\('[^']*', None\\)").hasMatch(block);
        expect(!single, a.gendered, reason: a.id);
      }
      final scenes = py.substring(py.indexOf('ESCENAS = {'), py.indexOf('ARQUETIPOS = {'));
      final sceneIds = RegExp(r"^    '(\w+)':", multiLine: true).allMatches(scenes).map((m) => m.group(1)).toSet();
      expect(sceneIds, Scenes.kinds.map((k) => k.id).toSet());
    });

    test('todas las imágenes y pistas están en assets', () {
      for (final id in BaseLibrary.characterIds) {
        expect(File(BaseLibrary.portraitAsset(id)).existsSync(), isTrue, reason: id);
        expect(File(BaseLibrary.fullBodyAsset(id)).existsSync(), isTrue, reason: id);
      }
      for (final k in Scenes.kinds) {
        expect(File(BaseLibrary.sceneAsset(k.id)).existsSync(), isTrue, reason: k.id);
      }
      final j = jsonDecode(File('assets/base/musica.json').readAsStringSync()) as Map;
      final situations = AppDatabase.defaultSituations.map((s) => s.$1).toSet();
      for (final t in (j['pistas'] as List).cast<Map>()) {
        expect(File('assets/base/musica/${t['fichero']}').existsSync(), isTrue, reason: t['fichero'] as String);
        expect(situations, contains(t['situacion']));
      }
    });
  });

  group('instalación', () {
    late Directory tmp;
    late DataRoot root;
    late AppDatabase db;
    late AppSettings settings;
    late BaseLibrary base;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('base_');
      root = DataRoot(p.join(tmp.path, 'datos'));
      db = AppDatabase.memory(root: root);
      settings = AppSettings(JsonPrefs.memory());
      base = BaseLibrary(db, settings, root, bundle: _DiskBundle());
    });
    tearDown(() {
      db.close();
      tmp.deleteSync(recursive: true);
    });

    test('pone fondos y música una sola vez y no repone lo quitado', () async {
      final tracks = await base.tracks();
      final n = await base.install();
      expect(n, Scenes.kinds.length + tracks.length);
      for (final k in Scenes.kinds) {
        expect(File(root.resolve(settings.sceneBackground(k.id))).existsSync(), isTrue, reason: k.id);
      }
      final combate = db.situations().firstWhere((s) => s.name == 'Combate');
      expect(db.tracks(situationId: combate.id), hasLength(2));
      expect(db.tracks().first.path, startsWith(BaseLibrary.assetPrefix));

      db.deleteTrack(db.tracks().first.id!);
      settings.setSceneBackground('taberna', '');
      expect(await BaseLibrary(db, settings, root, bundle: _DiskBundle()).install(), 0);
      expect(db.tracks(), hasLength(tracks.length - 1));

      expect(await base.install(force: true), Scenes.kinds.length + 1);
      expect(db.tracks(), hasLength(tracks.length));
    });

    test('no pisa el fondo que eligió el usuario', () async {
      final mine = p.join(root.backgrounds, 'mio.jpg');
      File(mine).writeAsBytesSync([1, 2, 3]);
      settings.setSceneBackground('bosque', root.toStored(mine));
      await base.install();
      expect(settings.sceneBackground('bosque'), root.toStored(mine));
    });

    test('los PNJ sin imagen reciben la de su arquetipo', () async {
      final c = db.insertCampaign(Campaign(title: 'Prueba', theme: 'Fantasía', tone: 'épico', bible: {}, location: ''));
      db.upsertNpc(Npc(campaignId: c.id!, name: 'Bran', description: 'Tabernero desconfiado y calvo'));
      final lib = ImageLibrary(db, FakeLlm(), settings, root, engineOverride: () => null);
      expect(await lib.assignBaseImages(c, base), 2);
      final r = lib.find(c.id!, ImageRecord.portrait, 'Bran')!;
      expect(r.origin, BaseLibrary.origin);
      expect(File(r.path).readAsBytesSync(), File(BaseLibrary.portraitAsset('posadero_m')).readAsBytesSync());
      // El generador las sigue viendo como pendientes.
      expect(lib.missing(c).where((m) => m.subject == 'Bran'), hasLength(2));
      // Quitada a mano: no vuelve.
      lib.remove(r);
      expect(await lib.assignBaseImages(c, base), 0);
      expect(ImageLibrary.fileFor(lib.find(c.id!, ImageRecord.portrait, 'Bran')), isNull);
      // Apagado en ajustes: nada.
      settings.baseNpcImages = false;
      db.upsertNpc(Npc(campaignId: c.id!, name: 'Grishnak', description: 'orco'));
      expect(await lib.assignBaseImages(c, base), 0);
    });
  });
}
