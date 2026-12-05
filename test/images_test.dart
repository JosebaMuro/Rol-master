import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:director_de_rol/core/db.dart';
import 'package:director_de_rol/core/models.dart';
import 'package:director_de_rol/core/portable.dart';
import 'package:director_de_rol/core/settings.dart';
import 'package:director_de_rol/core/story_package.dart';
import 'package:director_de_rol/images/image_crop.dart';
import 'package:director_de_rol/images/image_engine.dart';
import 'package:director_de_rol/images/image_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'fakes.dart';

/// PNG mínimo válido (1×1).
final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

/// Motor de pruebas: apunta lo que se le pide y devuelve un PNG.
class FakeEngine implements ImageEngine {
  FakeEngine({this.english = false, this.fail = false, this.initImage = false, this.reference = false});
  final bool english;
  final bool fail;
  final bool initImage;
  final bool reference;
  @override
  bool get acceptsInitImage => initImage;
  @override
  bool get acceptsReference => reference;
  final requests = <ImageRequest>[];
  @override
  String get id => 'fake';
  @override
  String get label => 'Falso';
  @override
  bool get prefersEnglish => english;
  @override
  String? get problem => null;
  @override
  Future<Uint8List> generate(ImageRequest request) async {
    requests.add(request);
    if (fail) throw ImageEngineException('roto');
    return png;
  }

  @override
  void cancel() {}
}

/// PNG de [w]×[h] con fondo claro y una figura oscura de pie, con la
/// cabeza (un cuadrado) arriba a la izquierda del centro.
Future<Uint8List> figurePng(int w, int h) async {
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  canvas.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), ui.Paint()..color = const ui.Color(0xFFEEEEEE));
  final dark = ui.Paint()..color = const ui.Color(0xFF202020);
  canvas.drawRect(ui.Rect.fromLTWH(w * 0.35, h * 0.10, w * 0.12, h * 0.10), dark); // cabeza
  canvas.drawRect(ui.Rect.fromLTWH(w * 0.25, h * 0.20, w * 0.32, h * 0.70), dark); // cuerpo
  final img = await rec.endRecording().toImage(w, h);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  late Directory tmp;
  late DataRoot root;
  late AppDatabase db;
  late AppSettings settings;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('img_');
    root = DataRoot(p.join(tmp.path, 'datos'));
    db = AppDatabase.memory(root: root);
    settings = AppSettings(JsonPrefs.memory());
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Campaign campaign() {
    final c = db.insertCampaign(Campaign(
      title: 'La Corona de Ceniza',
      theme: 'Fantasía',
      tone: 'oscuro',
      bible: Map<String, dynamic>.from(sampleBible),
      location: 'Taberna del Cuervo',
    ));
    final pl = db.upsertPlayer('Ana');
    db.setCampaignPlayers(c.id!, [CampaignPlayer(playerId: pl.id!, playerName: 'Ana', characterName: 'Kael', characterSheet: 'Elfo explorador de pelo plateado')]);
    db.upsertNpc(Npc(campaignId: c.id!, name: 'Bran el tabernero', description: 'Tabernero desconfiado y calvo'));
    return c;
  }

  test('la tabla de imágenes guarda una por tipo y sujeto, con rutas relativas', () {
    final c = campaign();
    final f = p.join(root.campaignImages(c.id!), 'r.png');
    Directory(p.dirname(f)).createSync(recursive: true);
    File(f).writeAsBytesSync(png);
    db.saveImage(ImageRecord(campaignId: c.id!, kind: ImageRecord.portrait, subject: 'Kael', path: f));
    db.saveImage(ImageRecord(campaignId: c.id!, kind: ImageRecord.portrait, subject: 'kael', path: f, description: 'otra'));
    final all = db.images(c.id!);
    expect(all, hasLength(1));
    expect(all.first.description, 'otra');
    expect(all.first.path, p.normalize(f));
    final raw = db.db.select('SELECT path FROM images').first['path'] as String;
    expect(p.isAbsolute(raw), isFalse);
  });

  test('personajes: PJ y PNJ con lo que se sabe de ellos', () {
    final c = campaign();
    final lib = ImageLibrary(db, FakeLlm(), settings, root, engineOverride: () => FakeEngine());
    final names = lib.subjects(c).map((s) => s.name).toList();
    expect(names, containsAll(['Kael', 'Bran el tabernero']));
    expect(lib.subjects(c).firstWhere((s) => s.name == 'Kael').player, isTrue);
    expect(lib.descriptionOf(c, 'bran el tabernero'), contains('calvo'));
  });

  test('buscar escenas que faltan apunta los lugares y las propuestas de la IA', () async {
    final c = campaign();
    final llm = FakeLlm(jsonReplies: [
      {
        'scenes': [
          {'title': 'El duelo en la cripta', 'description': 'Lady Morwen alza la corona negra.'},
          {'title': 'Taberna del Cuervo', 'description': 'repetida'},
        ],
      },
    ]);
    final lib = ImageLibrary(db, llm, settings, root, engineOverride: () => FakeEngine());
    final n = await lib.planScenes(c);
    final titles = lib.scenes(c.id!).map((e) => e.subject).toSet();
    expect(titles, containsAll(['Taberna del Cuervo', 'Cripta de los Reyes', 'El duelo en la cripta']));
    expect(n, titles.length);
    expect(lib.scenes(c.id!).every((e) => e.missing), isTrue);
    // Otra vez no añade nada nuevo.
    expect(await lib.planScenes(c, useAi: false), 0);
  });

  test('generar lo que falta: retrato, cuerpo entero y escenas, con la misma semilla por personaje', () async {
    final c = campaign();
    final engine = FakeEngine();
    final lib = ImageLibrary(db, FakeLlm(), settings, root, engineOverride: () => engine);
    lib.ensureScene(c.id!, 'Taberna del Cuervo', description: 'Humo y secretos');
    final missing = lib.missing(c);
    expect(missing.where((r) => r.kind == ImageRecord.portrait), hasLength(2));
    expect(missing.where((r) => r.kind == ImageRecord.fullBody), hasLength(2));
    final done = await lib.generateMissing(c);
    expect(done, 5);
    expect(lib.missing(c), isEmpty);
    expect(lib.fileOf(c.id!, ImageRecord.fullBody, 'Kael')!.existsSync(), isTrue);
    final kael = engine.requests.where((r) => r.prompt.contains('Kael')).toList();
    expect(kael, hasLength(2));
    expect(kael[0].seed, kael[1].seed);
    expect(kael[0].height, greaterThan(kael[0].width)); // primero el cuerpo entero, vertical
    expect(kael[1].height, kael[1].width); // luego el retrato, cuadrado
    final scene = engine.requests.last;
    expect(scene.width, greaterThan(scene.height));
    expect(scene.prompt, contains('Humo y secretos'));
    // El HUD encuentra la escena del lugar actual.
    expect(lib.sceneFor(c)?.subject, 'Taberna del Cuervo');
  });

  test('si el modelo prefiere inglés, la IA traduce la descripción y se guarda', () async {
    final c = campaign();
    final engine = FakeEngine(english: true);
    final llm = FakeLlm(jsonReplies: [
      {'prompt': 'bald suspicious innkeeper, apron, candlelight'},
    ]);
    final lib = ImageLibrary(db, llm, settings, root, engineOverride: () => engine);
    final r = ImageRecord(campaignId: c.id!, kind: ImageRecord.portrait, subject: 'Bran el tabernero');
    await lib.generate(c, r);
    expect(engine.requests.single.prompt, contains('bald suspicious innkeeper'));
    expect(engine.requests.single.prompt, startsWith('portrait'));
    expect(db.image(c.id!, ImageRecord.portrait, 'Bran el tabernero')!.prompt, contains('innkeeper'));
  });

  test('el retrato y el cuerpo entero comparten aspecto fijo y semilla; la IA lo escribe una vez', () async {
    final c = campaign();
    final engine = FakeEngine(english: true);
    final llm = FakeLlm(jsonReplies: [
      {'prompt': 'middle-aged man, bald, grey stubble, brown leather apron over a green wool shirt'},
    ]);
    final lib = ImageLibrary(db, llm, settings, root, engineOverride: () => engine);
    expect(await lib.generateMissing(c, kinds: {ImageRecord.portrait, ImageRecord.fullBody}), 4);
    final bran = engine.requests.where((r) => r.prompt.contains('green wool shirt')).toList();
    expect(bran, hasLength(4)); // la respuesta falsa vale para los dos personajes
    expect(llm.jsonCalls, hasLength(2)); // una vez por personaje, no por imagen
    expect(bran[0].seed, bran[1].seed);
    // Se guarda en la campaña (y viaja con ella).
    final saved = db.campaign(c.id!)!.bible[ImageLibrary.looksKey] as Map;
    expect(saved.length, 2);
    // Si cambia lo que se sabe del personaje, el aspecto se vuelve a escribir
    // (para las dos imágenes) pero la semilla no cambia.
    final portrait = lib.find(c.id!, ImageRecord.portrait, 'Bran el tabernero')!;
    final seed = lib.seedOf(c, 'Bran el tabernero');
    lib.updateDescription(portrait, 'Tabernero pelirrojo con parche en el ojo');
    expect(lib.find(c.id!, ImageRecord.fullBody, 'Bran el tabernero')!.description, contains('pelirrojo'));
    await lib.appearance(c, 'Bran el tabernero', english: true, description: 'Tabernero pelirrojo con parche en el ojo');
    expect(llm.jsonCalls, hasLength(3));
    expect(lib.seedOf(c, 'Bran el tabernero'), seed);
  });

  test('el retrato se saca del cuerpo entero (img2img) y redibujar el cuerpo rehace el retrato', () async {
    final c = campaign();
    final body = await figurePng(96, 144);
    final engine = FakeEngine(initImage: true);
    final lib = ImageLibrary(db, FakeLlm(), settings, root, engineOverride: () => engine);
    await lib.setFromBytes(c.id!, ImageRecord.fullBody, 'Kael', body);
    final portrait = ImageRecord(campaignId: c.id!, kind: ImageRecord.portrait, subject: 'Kael');
    await lib.generate(c, portrait);
    final req = engine.requests.single;
    expect(req.initImage, isNotNull);
    expect(imageExtension(req.initImage!), '.png');
    expect(req.strength, ImageLibrary.portraitStrength);

    // Redibujar el cuerpo entero con otra semilla vuelve a sacar el retrato
    // (dibujado por la app) con esa misma semilla.
    engine.requests.clear();
    final seed = lib.seedOf(c, 'Kael');
    expect(await lib.generateOne(c, lib.find(c.id!, ImageRecord.fullBody, 'Kael')!, fresh: true), 2);
    expect(engine.requests.map((r) => r.height > r.width), [true, false]);
    expect(engine.requests[0].seed, isNot(seed));
    expect(engine.requests[1].seed, engine.requests[0].seed);
    expect(lib.seedOf(c, 'Kael'), engine.requests[0].seed);
  });

  test('recorte de cabeza y hombros sobre la figura', () async {
    const w = 100, h = 200;
    final rgba = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        final head = x >= 60 && x < 76 && y >= 20 && y < 40;
        final torso = x >= 50 && x < 86 && y >= 40 && y < 190;
        final v = head || torso ? 30 : 230;
        rgba.setAll(i, [v, v, v, 255]);
      }
    }
    final (x, y, side) = headBox(rgba, w, h);
    expect(side, inInclusiveRange(55, 70)); // ~36 % de la altura de la figura
    expect(y, lessThanOrEqualTo(20)); // incluye lo alto de la cabeza
    expect(y + side, greaterThan(40)); // y los hombros
    expect(x, lessThanOrEqualTo(60));
    expect(x + side, greaterThanOrEqualTo(76));
  });

  test('el servicio con referencias dibuja al personaje a partir de su otra imagen', () async {
    final c = campaign();
    final engine = FakeEngine(reference: true);
    final lib = ImageLibrary(db, FakeLlm(), settings, root, engineOverride: () => engine);
    await lib.setFromBytes(c.id!, ImageRecord.portrait, 'Kael', png, origin: 'manual');
    await lib.generate(c, ImageRecord(campaignId: c.id!, kind: ImageRecord.fullBody, subject: 'Kael'));
    expect(engine.requests.single.reference, png);
    expect(engine.requests.single.initImage, isNull);
    expect(engine.requests.single.prompt, startsWith('El mismo personaje de la imagen de referencia'));
  });

  test('dos fallos seguidos paran la cola y dejan el error a la vista', () async {
    final c = campaign();
    final lib = ImageLibrary(db, FakeLlm(), settings, root, engineOverride: () => FakeEngine(fail: true));
    final n = await lib.generateMissing(c);
    expect(n, 0);
    expect(lib.lastError, contains('roto'));
    expect(lib.busy, isFalse);
  });

  test('el lugar nuevo se apunta como escena y quitar una imagen la deja como «falta»', () async {
    final c = campaign()..location = 'Faro de Velmor';
    settings.imageAuto = false;
    final lib = ImageLibrary(db, FakeLlm(), settings, root, engineOverride: () => FakeEngine());
    final rec = lib.noteLocation(c, narration: '**Bran:** «hola»\nEl faro se alza sobre las rocas. [[lugar: Faro]]')!;
    expect(rec.missing, isTrue);
    expect(rec.description, 'El faro se alza sobre las rocas.');
    final src = File(p.join(tmp.path, 'mia.png'))..writeAsBytesSync(png);
    final set = await lib.setFromFile(c.id!, ImageRecord.sceneKind, 'Faro de Velmor', src.path);
    expect(File(set.path).existsSync(), isTrue);
    expect(p.isWithin(root.images, set.path), isTrue);
    lib.remove(set);
    expect(lib.find(c.id!, ImageRecord.sceneKind, 'Faro de Velmor')!.missing, isTrue);
    expect(File(set.path).existsSync(), isFalse);
  });

  test('sd-cli recibe los argumentos del modelo en piezas', () {
    final e = SdCppEngine(exe: 'sd', model: 'z.gguf', vae: 'ae.safetensors', llm: 'qwen.gguf', steps: 8, cfg: 1.0, tmpDir: tmp.path);
    final a = e.arguments(const ImageRequest(prompt: 'un dragón', negative: 'texto', width: 512, height: 768, seed: 7), 'o.png');
    expect(a, containsAllInOrder(['--diffusion-model', 'z.gguf', '--vae', 'ae.safetensors', '--llm', 'qwen.gguf', '-p', 'un dragón']));
    expect(a, isNot(contains('-n'))); // con cfg 1 el negativo no sirve
    expect(a, containsAllInOrder(['-W', '512', '-H', '768', '--steps', '8']));
    expect(e.prefersEnglish, isFalse);
    final single = SdCppEngine(exe: 'sd', model: 'sd.gguf', tmpDir: tmp.path, cfg: 7);
    expect(single.arguments(const ImageRequest(prompt: 'x', negative: 'y'), 'o.png'), containsAllInOrder(['-m', 'sd.gguf', '-p', 'x', '-n', 'y']));
    expect(single.prefersEnglish, isTrue);
    expect(single.arguments(ImageRequest(prompt: 'x', initImage: png, strength: 0.6), 'o.png', initImage: 'p.png'),
        containsAllInOrder(['--init-img', 'p.png', '--strength', '0.60']));
  });

  test('servicio con API de OpenAI: dirección, clave y respuesta en base64', () async {
    late http.Request sent;
    final client = MockClient((req) async {
      sent = req;
      return http.Response(jsonEncode({
        'data': [
          {'b64_json': base64Encode(png)},
        ],
      }), 200);
    });
    final e = OpenAiImageEngine(baseUrl: 'api.ejemplo.com', apiKey: 'k', model: 'm', client: client);
    final bytes = await e.generate(const ImageRequest(prompt: 'castillo', width: 768, height: 512));
    expect(imageExtension(bytes), '.png');
    expect(sent.url.toString(), 'https://api.ejemplo.com/v1/images/generations');
    expect(sent.headers['Authorization'], 'Bearer k');
    expect(jsonDecode(sent.body)['size'], '1536x1024');

    final bad = OpenAiImageEngine(
      baseUrl: 'https://x/v1',
      client: MockClient((_) async => http.Response(jsonEncode({'error': {'message': 'Invalid key'}}), 401)),
    );
    expect(() => bad.generate(const ImageRequest(prompt: 'x')), throwsA(predicate((e) => '$e'.contains('clave no válida'))));
  });

  test('OpenAI con referencia usa images/edits y, si no lo admite, images/generations', () async {
    final urls = <String>[];
    http.BaseRequest? edit;
    final ok = jsonEncode({
      'data': [
        {'b64_json': base64Encode(png)},
      ],
    });
    var editsWork = true;
    final client = MockClient.streaming((req, body) async {
      urls.add(req.url.toString());
      final isEdit = req.url.path.endsWith('/edits');
      if (isEdit) edit = req;
      await body.drain<void>();
      return http.StreamedResponse(Stream.value(utf8.encode(isEdit && !editsWork ? '{}' : ok)), isEdit && !editsWork ? 404 : 200);
    });
    final e = OpenAiImageEngine(baseUrl: 'https://api.ejemplo.com/v1', apiKey: 'k', client: client);
    expect(imageExtension(await e.generate(ImageRequest(prompt: 'x', width: 512, height: 768, reference: png))), '.png');
    expect(urls, ['https://api.ejemplo.com/v1/images/edits']);
    expect(edit!.headers['Authorization'], 'Bearer k');
    expect(edit!.headers['content-type'], startsWith('multipart/form-data'));
    urls.clear();
    editsWork = false;
    await e.generate(ImageRequest(prompt: 'x', reference: png));
    expect(urls, ['https://api.ejemplo.com/v1/images/edits', 'https://api.ejemplo.com/v1/images/generations']);
  });

  test('A1111 con imagen de partida usa img2img', () async {
    final e = A1111Engine(
      baseUrl: 'http://pc:7860/sdapi/v1/txt2img',
      client: MockClient((req) async {
        expect(req.url.toString(), 'http://pc:7860/sdapi/v1/img2img');
        final body = jsonDecode(req.body) as Map;
        expect(body['init_images'], [base64Encode(png)]);
        expect(body['denoising_strength'], 0.6);
        return http.Response(jsonEncode({'images': [base64Encode(png)]}), 200);
      }),
    );
    await e.generate(ImageRequest(prompt: 'x', initImage: png));
  });

  test('servidor A1111 devuelve la imagen en base64', () async {
    final e = A1111Engine(
      baseUrl: '192.168.1.20:7860',
      client: MockClient((req) async {
        expect(req.url.toString(), 'http://192.168.1.20:7860/sdapi/v1/txt2img');
        return http.Response(jsonEncode({'images': [base64Encode(png)]}), 200);
      }),
    );
    expect(imageExtension(await e.generate(const ImageRequest(prompt: 'x'))), '.png');
  });

  test('las imágenes viajan en el .rolpack, también las escenas que faltan', () async {
    final c = campaign();
    final lib = ImageLibrary(db, FakeLlm(), settings, root, engineOverride: () => FakeEngine());
    final src = File(p.join(tmp.path, 'kael.png'))..writeAsBytesSync(png);
    final portrait = await lib.setFromFile(c.id!, ImageRecord.portrait, 'Kael', src.path);
    lib.ensureScene(c.id!, 'Cripta de los Reyes', description: 'Bajo la abadía');
    lib.pin(c, portrait);
    final out = p.join(tmp.path, 'c.rolpack');
    await StoryPackage.exportToFile(db, c.id!, out, root: root, settings: settings);

    final rootB = DataRoot(p.join(tmp.path, 'B'));
    final dbB = AppDatabase.memory(root: rootB);
    final r = await StoryPackage.importFile(dbB, out, root: rootB, settings: AppSettings(JsonPrefs.memory()));
    expect(r.images, 1);
    final imgs = dbB.images(r.campaign.id!);
    final p2 = imgs.firstWhere((i) => i.kind == ImageRecord.portrait);
    expect(File(p2.path).existsSync(), isTrue);
    expect(p.isWithin(rootB.campaignImages(r.campaign.id!), p2.path), isTrue);
    final crypt = imgs.firstWhere((i) => i.subject == 'Cripta de los Reyes');
    expect(crypt.missing, isTrue);
    expect(crypt.description, 'Bajo la abadía');
    // La imagen fijada se traduce al id nuevo.
    expect(dbB.campaign(r.campaign.id!)!.bible[ImageLibrary.pinnedKey], p2.id);
    dbB.close();
  });
}
