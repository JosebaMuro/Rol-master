import 'dart:io';
import 'dart:typed_data';

import 'package:director_de_rol/ai/campaign_builder.dart';
import 'package:director_de_rol/ai/memory/graph.dart';
import 'package:director_de_rol/ai/memory/rag.dart';
import 'package:director_de_rol/core/db.dart';
import 'package:director_de_rol/core/models.dart';
import 'package:director_de_rol/core/portable.dart';
import 'package:director_de_rol/core/settings.dart';
import 'package:director_de_rol/export/campaign_pdf.dart';
import 'package:director_de_rol/export/campaign_pdf_exporter.dart';
import 'package:director_de_rol/images/image_library.dart';
import 'package:director_de_rol/maps/map_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:syncfusion_flutter_pdf/pdf.dart';

import 'fakes.dart';

Uint8List asset(String path) => File(path).readAsBytesSync();

void main() {
  late Directory tmp;
  late DataRoot root;
  late AppDatabase db;
  late AppSettings settings;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('pdf_');
    root = DataRoot(p.join(tmp.path, 'datos'));
    db = AppDatabase.memory(root: root);
    settings = AppSettings(JsonPrefs.memory());
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  test('el texto se limita a lo que saben las fuentes del PDF sin perder el español', () {
    expect(CampaignPdf.clean('¿Qué tal, Señor Muñoz? «Ñu» — sí → no 🐉…'), '¿Qué tal, Señor Muñoz? «Ñu» - sí -> no ...');
  });

  test('las imágenes se reducen y se pasan a JPEG', () {
    final pic = PdfPicture.prepareSync(asset('assets/base/imagenes/escenas/cripta.jpg'), maxSide: 300)!;
    expect(pic.width <= 300 && pic.height <= 300, isTrue);
    expect(pic.bytes.sublist(0, 2), [0xFF, 0xD8]);
    expect(PdfPicture.prepareSync(Uint8List.fromList([1, 2, 3])), isNull);
  });

  test('al crear una campaña sale un PDF con la historia, las imágenes, los mapas y los personajes', () async {
    final llm = FakeLlm(embeddings: true, replies: [
      '### Escena 1: La taberna\nKael entró en la Taberna del Cuervo empapado por la tormenta.\n'
          'Guía del máster: que encuentren la carta escondida.',
    ]);
    final builder = CampaignBuilder(db: db, llm: llm, rag: RagMemory(db, llm), graph: KnowledgeGraph(db), voiceAssigner: fakeVoice);
    final ana = db.upsertPlayer('Ana');
    final c = await builder.import(
      sampleBible,
      theme: 'Fantasía oscura',
      tone: 'Épico',
      players: [CampaignPlayer(playerId: ana.id!, playerName: 'Ana', characterName: 'Kael', characterSheet: 'Guerrero exiliado')],
    );
    final images = ImageLibrary(db, llm, settings, root);
    final exporter = CampaignPdfExporter(
      db: db,
      images: images,
      settings: settings,
      root: root,
      maps: MapService(db, llm, root.maps),
      loadAsset: (key) async {
        final f = File(key);
        return f.existsSync() ? f.readAsBytesSync() : null;
      },
    );

    // Imágenes de los personajes como las pondría la biblioteca base.
    await images.setFromBytes(c.id!, ImageRecord.fullBody, 'Bran el tabernero', asset('assets/base/imagenes/cuerpo/posadero_m.jpg'));
    await images.setFromBytes(c.id!, ImageRecord.portrait, 'Bran el tabernero', asset('assets/base/imagenes/retratos/posadero_m.jpg'));
    await images.setFromBytes(c.id!, ImageRecord.fullBody, 'Lady Morwen', asset('assets/base/imagenes/cuerpo/brujo_f.jpg'));

    await builder.writeBook(c);
    final libro = db.campaign(c.id!)!.bible['libro'] as List;
    expect(libro, hasLength(c.acts.length));
    expect(libro.first['texto'], startsWith('### Escena 1'));
    expect(db.chunkCount(c.id!), greaterThan(0));

    await exporter.prepareNewCampaign(c);
    expect(images.scenes(c.id!).map((r) => r.subject), containsAll(['Taberna del Cuervo', 'Cripta de los Reyes']));
    expect(db.maps(campaignId: c.id!).map((m) => m.title), ['Cripta de los Reyes']);

    final path = await exporter.export(c);
    expect(path, exporter.pathFor(c));
    expect(p.isWithin(root.exports, path), isTrue);
    final bytes = File(path).readAsBytesSync();
    final out = Platform.environment['PDF_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);

    final doc = PdfDocument(inputBytes: bytes);
    final text = PdfTextExtractor(doc).extractText();
    final pages = doc.pages.count;
    doc.dispose();
    expect(pages, greaterThanOrEqualTo(5));
    for (final s in [
      'La historia',
      'Actos',
      'El antagonista',
      'Lady Morwen',
      'Personajes jugadores',
      'Kael',
      'Personajes no jugadores',
      'Bran el tabernero',
      'Sor Elia',
      'Lugares y escenas',
      'Taberna del Cuervo',
      'Mapa · Cripta de los Reyes',
      'Sólo para el máster',
      'El libro de la campaña',
      'empapado por la tormenta',
      'que encuentren la carta escondida',
    ]) {
      expect(text, contains(s), reason: s);
    }
    // El PDF lleva fotos pero reducidas.
    expect(bytes.length, lessThan(8 * 1024 * 1024));
  });
}
