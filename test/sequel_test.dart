import 'package:director_de_rol/ai/campaign_builder.dart';
import 'package:director_de_rol/ai/memory/graph.dart';
import 'package:director_de_rol/ai/memory/rag.dart';
import 'package:director_de_rol/ai/sequel_builder.dart';
import 'package:director_de_rol/core/db.dart';
import 'package:director_de_rol/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.memory());
  tearDown(() => db.close());

  test('la segunda parte conserva los PNJ y lugares comunes, su voz y la memoria de la primera', () async {
    final sequelBible = Map<String, dynamic>.of(sampleBible)
      ..['title'] = 'La Corona de Ceniza II'
      ..['npcs'] = [
        {
          'name': 'Bran el tabernero',
          'role': 'Ahora es espía del grupo',
          'personality': 'Leal',
          'secret': 'Debe dinero',
          'gender': 'hombre',
          'age': 'adulto',
          'voice': 'ronca',
          'goal': 'Pagar su deuda',
        },
        {
          'name': 'Tarin',
          'role': 'Nuevo villano',
          'personality': 'Frío',
          'secret': 'Es hijo de Morwen',
          'gender': 'hombre',
          'age': 'joven',
          'voice': 'suave',
          'goal': 'Vengar a su madre',
        },
      ];
    final llm = FakeLlm(jsonReplies: [sampleBible, sequelBible], embeddings: true);
    final rag = RagMemory(db, llm);
    final graph = KnowledgeGraph(db);
    final builder = CampaignBuilder(db: db, llm: llm, rag: rag, graph: graph, voiceAssigner: fakeVoice);
    final ana = db.upsertPlayer('Ana');
    final first = await builder.create(
      theme: 'Fantasía oscura',
      tone: 'Épico',
      acts: 2,
      ideas: '',
      players: [CampaignPlayer(playerId: ana.id!, playerName: 'Ana', characterName: 'Kael')],
    );
    final fid = first.id!;

    // Lo que pasó en la primera parte.
    final bran = db.npcByName(fid, 'Bran el tabernero')!;
    bran
      ..voice = const VoiceProfile(pitch: 0.7)
      ..voiceHint = 'muy ronca';
    db.upsertNpc(bran);
    bran
      ..attitude = 2
      ..knows = ['Kael le salvó la vida'];
    db.updateNpcState(bran);
    graph.addFact(fid, 'Lady Morwen', 'murió', 'Cripta de los Reyes');
    graph.addFact(fid, 'Bran el tabernero', 'debe dinero a', 'Kael');
    final s1 = db.startSession(fid);
    db.endSession(s1, 'Kael derrotó a Morwen en la cripta.\nSituación actual: el grupo descansa en la Taberna del Cuervo.');
    db.addPlotThread(PlotThread(campaignId: fid, kind: 'deuda', text: 'Bran debe 50 monedas a Kael'));
    final kael = db.charState(fid, 'Kael')!
      ..gold = 120
      ..hp = 2;
    db.saveCharState(kael);

    final sequel = SequelBuilder(db: db, llm: llm, rag: rag, graph: graph, builder: builder);
    final cands = sequel.candidates(fid);
    expect(cands.firstWhere((e) => e.name == 'Lady Morwen').fallen, isTrue);
    expect(cands.firstWhere((e) => e.name == 'Bran el tabernero').fallen, isFalse);
    expect(cands.map((e) => e.name), isNot(contains('Kael')));

    final c = await sequel.create(source: first, keep: {'Bran el tabernero', 'Sor Elia', 'Taberna del Cuervo'});
    final id = c.id!;
    expect(c.title, 'La Corona de Ceniza II');
    expect(c.bible['parte_anterior'], {'id': fid, 'title': 'La Corona de Ceniza'});

    // El prompt lleva la primera parte y los elementos comunes.
    final prompt = llm.jsonCalls.last.last.text;
    expect(prompt, contains('SEGUNDA PARTE'));
    expect(prompt, contains('Kael derrotó a Morwen'));
    expect(prompt, contains('Bran el tabernero (pnj)'));
    expect(prompt, contains('Murieron o desaparecieron: Lady Morwen'));

    // PNJ común: misma voz, actitud y recuerdos; papel nuevo.
    final bran2 = db.npcByName(id, 'Bran el tabernero')!;
    expect(bran2.voice.pitch, 0.7);
    expect(bran2.voiceHint, 'muy ronca');
    expect(bran2.attitude, 2);
    expect(bran2.knows, ['Kael le salvó la vida']);
    expect(bran2.description, contains('espía'));
    // Marcado como común aunque la IA no lo usara.
    expect(db.npcByName(id, 'Sor Elia'), isNotNull);
    expect(db.npcByName(id, 'Tarin'), isNotNull);

    // Grafo, cabos sueltos, ficha, memoria y recuerdo fijado.
    expect(db.relations(id, ended: false).any((r) => r.sourceName == 'Bran el tabernero' && r.targetName == 'Kael'), isTrue);
    expect(db.plotThreads(id, open: true).map((t) => t.text), contains(contains('Bran debe 50 monedas')));
    final kael2 = db.charState(id, 'Kael')!;
    expect(kael2.gold, 120);
    expect(kael2.hp, kael2.maxHp);
    expect(db.chunks(id).where((ch) => ch.source.startsWith('parte 1')).length, greaterThan(db.chunkCount(fid) - 1));
    expect((await rag.search(id, 'Kael derrotó a Morwen en la cripta')).isNotEmpty, isTrue);
    expect(db.pins(id).single.text, contains('Taberna del Cuervo'));
    // La primera parte queda intacta.
    expect(db.chunks(fid).every((ch) => !ch.source.startsWith('parte 1')), isTrue);
  });
}
