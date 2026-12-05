import 'package:director_de_rol/ai/prompts.dart';
import 'package:director_de_rol/ai/story_mix.dart';
import 'package:director_de_rol/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cada historia lleva humor, sobresalto, acción y combate, y termina en clímax', () {
    for (var seed = 0; seed < 300; seed++) {
      for (final acts in [1, 2, 3, 6]) {
        final m = StoryMix.roll(acts: acts, seed: seed);
        final all = [for (final a in m.acts) ...a.scenes];
        expect(m.acts.length, acts);
        for (final t in StoryMix.required) {
          expect(all.any((s) => s.type == t), isTrue, reason: 'falta $t (semilla $seed, $acts actos)');
        }
        expect(all.last.climax, isTrue);
        expect(all.where((s) => s.climax).length, 1);
        expect(StoryMix.climaxTypes, contains(all.last.type));
      }
    }
  });

  test('los pesos suman 1, ninguno domina y cambian de una campaña a otra', () {
    final tops = <String>{};
    for (var seed = 0; seed < 200; seed++) {
      final m = StoryMix.roll(acts: 3, seed: seed);
      final sum = m.weights.values.fold(0.0, (a, b) => a + b);
      expect(sum, closeTo(1, 1e-6));
      for (final w in m.weights.values) {
        expect(w, lessThanOrEqualTo(StoryMix.maxWeight + 1e-6));
        expect(w, greaterThanOrEqualTo(StoryMix.minWeight - 1e-6));
      }
      expect(m.weights['accion']! + m.weights['combate']!, lessThanOrEqualTo(StoryMix.maxPhysical + 1e-6));
      tops.add((m.weights.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key);
    }
    // Con 200 sorteos, cada tipo debe haber sido el dominante alguna vez.
    expect(tops.length, StoryMix.types.length);
  });

  test('fases de inicio, nudo y final', () {
    expect(StoryMix.roll(acts: 1, seed: 1).acts.single.phase, 'inicio, nudo y final');
    expect(StoryMix.roll(acts: 2, seed: 1).acts.map((a) => a.phase), ['inicio', 'nudo y final']);
    expect(StoryMix.roll(acts: 4, seed: 1).acts.map((a) => a.phase), ['inicio', 'nudo', 'nudo', 'final']);
  });

  test('misma semilla, misma mezcla; se guarda y se recupera de la biblia', () {
    final a = StoryMix.roll(acts: 3, seed: 42);
    final b = StoryMix.fromJson(a.toJson())!;
    expect(b.weightsText(), a.weightsText());
    expect(b.acts.map((x) => x.scenes.map((s) => s.type).join(',')), a.acts.map((x) => x.scenes.map((s) => s.type).join(',')));
    expect(StoryMix.roll(acts: 3, seed: 42).toJson(), a.toJson());
    expect(StoryMix.fromJson(null), isNull);
  });

  test('el prompt del creador lleva el plan, el trasfondo de los PNJ y el reparto', () {
    final m = StoryMix.roll(acts: 3, seed: 7);
    final p = Prompts.campaignRequest(theme: 'Fantasía', tone: 'Épico', acts: 3, ideas: '', players: const [], mix: m);
    expect(p, contains('INICIO'));
    expect(p, contains('backstory'));
    expect(p, contains(m.weightsText()));
    expect(p, contains('CLÍMAX'));
    for (final i in m.ingredients) {
      expect(p, contains(i));
    }
    expect(StoryMix.types.map((t) => t.id).toList(), Prompts.sceneTypeIds);
  });

  test('en la partida, el director ve el ritmo, las escenas del acto y el trasfondo de los PNJ presentes', () {
    final m = StoryMix.roll(acts: 2, seed: 3);
    final c = Campaign(title: 'Prueba', theme: 'Fantasía', bible: {
      'mezcla': m.toJson(),
      'acts': [
        {'title': 'Llegada', 'phase': 'inicio', 'summary': 's', 'goal': 'g', 'twist': 't', 'scenes': [
          {'type': 'humor', 'title': 'La cabra del alcalde', 'description': 'Una cabra se come el mapa.'},
        ]},
        {'title': 'Fin', 'phase': 'nudo y final', 'summary': 's', 'goal': 'g', 'twist': 't', 'scenes': []},
      ],
      'npcs': [
        {'name': 'Mara', 'backstory': 'Huyó del convento tras el incendio.'},
      ],
    });
    final npc = Npc(campaignId: 1, name: 'Mara');
    final ctx = Prompts.campaignContext(c: c, players: const [], npcs: [npc], presentNpcs: [npc]);
    expect(ctx, contains('[inicio] Llegada'));
    expect(ctx, contains('[Humor] La cabra del alcalde'));
    expect(ctx, contains('Ritmo de esta campaña: ${m.weightsText()}'));
    expect(ctx, contains('Trasfondo: Huyó del convento'));
    expect(ctx, isNot(contains('Libro de la campaña')));
    c.bible['libro'] = [
      {'acto': 1, 'titulo': 'Llegada', 'texto': 'Los héroes llegaron al pueblo bajo la lluvia.'},
    ];
    final withBook = Prompts.campaignContext(c: c, players: const [], npcs: [npc]);
    expect(withBook, contains('Los héroes llegaron al pueblo bajo la lluvia.'));
    final req = Prompts.bookChapterRequest(bible: c.bible, act: 0, players: const []);
    expect(req, contains('### Escena N'));
    expect(req, contains('La cabra del alcalde'));
    expect(req, contains('Guía del máster'));
  });
}
