import 'package:director_de_rol/ai/campaign_builder.dart';
import 'package:director_de_rol/ai/memory/graph.dart';
import 'package:director_de_rol/ai/memory/rag.dart';
import 'package:director_de_rol/ai/one_shot.dart';
import 'package:director_de_rol/ai/prompts.dart';
import 'package:director_de_rol/ai/story_mix.dart';
import 'package:director_de_rol/core/db.dart';
import 'package:director_de_rol/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  test('el reparto de escenas del one-shot da el total pedido, con el nudo más largo', () {
    expect(StoryMix.splitScenes(5, 3), [1, 2, 2]);
    expect(StoryMix.splitScenes(7, 3), [2, 3, 2]);
    expect(StoryMix.splitScenes(9, 3), [3, 3, 3]);
    for (final l in OneShot.lengths) {
      for (var seed = 0; seed < 50; seed++) {
        final m = StoryMix.roll(acts: OneShot.acts, seed: seed, totalScenes: l.scenes);
        final all = m.acts.expand((a) => a.scenes).toList();
        expect(m.acts.length, 3);
        expect(all.length, l.scenes);
        for (final t in StoryMix.required) {
          expect(all.map((s) => s.type), contains(t));
        }
        expect(all.last.climax, isTrue);
      }
    }
    // La misma semilla mantiene el reparto de tipos al cambiar de modo.
    expect(StoryMix.roll(acts: 3, seed: 7, totalScenes: 5).weights, StoryMix.roll(acts: 4, seed: 7).weights);
  });

  test('los pregenerados van a quien no trae personaje, por nombre o en orden', () {
    final bible = <String, dynamic>{
      'pregens': [
        {'player': 'Luis', 'name': 'Sira', 'concept': 'Ladrona elfa', 'sheet': 'Ágil', 'hook': 'Le deben dinero'},
        {'player': 'Ana', 'name': 'Brom', 'concept': 'Guerrero enano', 'sheet': 'Fuerte', 'hook': 'Busca a su hermano'},
        {'player': 'Otro', 'name': 'Iria', 'concept': 'Maga', 'sheet': 'Lista', 'hook': 'Curiosidad'},
      ],
    };
    final players = [
      CampaignPlayer(playerId: 1, playerName: 'Ana', characterName: 'Kael'),
      CampaignPlayer(playerId: 2, playerName: 'Luis'),
      CampaignPlayer(playerId: 3, playerName: 'Eva'),
    ];
    expect(OneShot.applyPregens(bible, players), isTrue);
    expect(players[0].characterName, 'Kael');
    expect(players[1].characterName, 'Sira');
    expect(players[1].characterSheet, contains('Ladrona elfa'));
    expect(players[1].characterSheet, contains('Le deben dinero'));
    // Brom era de Ana, que ya tenía personaje: Eva recibe el siguiente libre.
    expect(players[2].characterName, 'Iria');
  });

  group('crear un one-shot', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase.memory());
    tearDown(() => db.close());

    test('marca la biblia, reparte pregenerados y el director recibe el ritmo', () async {
      final bible = Map<String, dynamic>.of(sampleBible)
        ..['pregens'] = [
          {'player': 'Ana', 'name': 'Sira', 'concept': 'Ladrona elfa', 'sheet': 'Ágil y sigilosa', 'hook': 'Le deben dinero'},
        ];
      final llm = FakeLlm(jsonReplies: [bible], embeddings: true);
      final builder = CampaignBuilder(
        db: db,
        llm: llm,
        rag: RagMemory(db, llm),
        graph: KnowledgeGraph(db),
        voiceAssigner: fakeVoice,
      );
      final ana = db.upsertPlayer('Ana');
      final c = await builder.createOneShot(
        theme: 'Fantasía oscura',
        tone: 'Épico',
        length: OneShot.lengthOf('corta'),
        ideas: '',
        players: [CampaignPlayer(playerId: ana.id!, playerName: 'Ana')],
      );

      final prompt = llm.jsonCalls.single.map((m) => m.text).join('\n');
      expect(prompt, contains('ONE-SHOT'));
      expect(prompt, contains('≈ 2 horas'));
      expect(prompt, contains('SIN PERSONAJE'));

      final saved = db.campaign(c.id!)!;
      expect(OneShot.isOneShot(saved.bible), isTrue);
      expect(saved.bible[OneShot.lengthKey], 'corta');
      expect(StoryMix.fromJson(saved.bible['mezcla'])!.acts.expand((a) => a.scenes).length, 5);
      final players = db.campaignPlayers(c.id!);
      expect(players.single.characterName, 'Sira');
      expect(db.charState(c.id!, 'Sira'), isNotNull);

      final ctx = Prompts.campaignContext(c: saved, players: players, npcs: const [], playerTurns: 24);
      expect(ctx, contains('FORMATO ONE-SHOT'));
      expect(ctx, contains('TIEMPO CASI AGOTADO'));
      final early = Prompts.campaignContext(c: saved, players: players, npcs: const [], playerTurns: 2);
      expect(early, contains('arranque'));
    });

    test('una campaña normal no lleva instrucciones de one-shot', () {
      final c = Campaign(title: 'Larga', theme: 'Piratas', bible: Map<String, dynamic>.of(sampleBible));
      expect(Prompts.campaignContext(c: c, players: const [], npcs: const []), isNot(contains('ONE-SHOT')));
      expect(Prompts.oneShotSchema['required'], contains('pregens'));
    });
  });
}
