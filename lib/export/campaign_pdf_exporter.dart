import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../ai/story_mix.dart';
import '../core/db.dart';
import '../core/models.dart';
import '../core/portable.dart';
import '../core/scenes.dart';
import '../core/settings.dart';
import '../images/image_library.dart';
import '../logs/log_service.dart';
import '../maps/map_service.dart';
import 'campaign_pdf.dart';

/// Reúne la historia, las imágenes y los personajes de una campaña y los
/// guarda como PDF ilustrado en la carpeta de exportaciones.
class CampaignPdfExporter extends ChangeNotifier {
  CampaignPdfExporter({
    required this.db,
    required this.images,
    required this.settings,
    required this.root,
    this.maps,
    this.loadAsset,
  });

  final AppDatabase db;
  final ImageLibrary images;
  final AppSettings settings;
  final DataRoot root;
  final MapService? maps;

  /// Lee un recurso de la app (fondos de la biblioteca base).
  final Future<Uint8List?> Function(String asset)? loadAsset;

  /// Campañas cuyo PDF se está generando ahora.
  final Set<int> working = {};

  /// Dónde queda el PDF de la campaña.
  String pathFor(Campaign c) => p.join(root.exports, '${LogService.safe(c.title)}.pdf');

  File? existing(Campaign c) {
    final f = File(pathFor(c));
    return f.existsSync() ? f : null;
  }

  /// Genera (o vuelve a generar) el PDF y devuelve su ruta.
  Future<String> export(Campaign campaign) async {
    final id = campaign.id!;
    working.add(id);
    notifyListeners();
    try {
      final c = db.campaign(id) ?? campaign;
      final data = await collect(c);
      final bytes = await compute(_renderPdf, data);
      final out = File(pathFor(c));
      out.parent.createSync(recursive: true);
      final tmp = File('${out.path}.part');
      await tmp.writeAsBytes(bytes, flush: true);
      if (out.existsSync()) out.deleteSync();
      await tmp.rename(out.path);
      return out.path;
    } finally {
      working.remove(id);
      notifyListeners();
    }
  }

  /// Lo prepara todo para el PDF justo después de crear una campaña: apunta
  /// las escenas de sus lugares, pone a los PNJ la imagen de su arquetipo de
  /// la biblioteca base (si no tienen) y dibuja el mapa de los lugares que
  /// son mazmorras, criptas, cuevas o ruinas.
  Future<void> prepareNewCampaign(Campaign c, {Future<void> Function()? assignBase, void Function(String step)? onStep}) async {
    final id = c.id!;
    try {
      if (images.scenes(id).isEmpty) await images.planScenes(c, useAi: false);
    } catch (e) {
      debugPrint('PDF: no se pudieron apuntar las escenas: $e');
    }
    try {
      await assignBase?.call();
    } catch (e) {
      debugPrint('PDF: imágenes base: $e');
    }
    final m = maps;
    if (m == null || db.maps(campaignId: id).isNotEmpty) return;
    var made = 0;
    for (final l in _maps(c.bible['locations'])) {
      if (made >= 2) break;
      final name = _s(l['name']);
      final kind = Scenes.detect('$name ${_s(l['description'])}')?.id;
      if (name.isEmpty || !const {'mazmorra', 'cripta', 'cueva', 'ruinas', 'castillo'}.contains(kind)) continue;
      onStep?.call('Dibujando el mapa de $name…');
      try {
        await m.create(kind: kind == 'castillo' ? 'mazmorra' : kind!, title: name, campaign: c);
        made++;
      } catch (e) {
        debugPrint('PDF: mapa de $name: $e');
      }
    }
  }

  // ------------------------------------------------------------ recogida

  Future<CampaignPdfData> collect(Campaign c) async {
    final id = c.id!;
    final b = c.bible;
    final villainMap = b['villain'] is Map ? b['villain'] as Map : const {};
    final villainName = _s(villainMap['name']);

    // Personajes jugadores.
    final states = {for (final s in db.charStates(id)) AppDatabase.normalize(s.name): s};
    final players = <PdfCharacter>[];
    final playerNames = <String>{};
    for (final pl in db.campaignPlayers(id)) {
      final name = pl.characterName.isEmpty ? pl.playerName : pl.characterName;
      playerNames.add(AppDatabase.normalize(name));
      final st = states[AppDatabase.normalize(name)];
      players.add(PdfCharacter(
        name: name,
        subtitle: pl.characterName.isEmpty ? 'Jugador' : 'Lo lleva ${pl.playerName}',
        fields: [
          ('Trasfondo', pl.characterSheet),
          ...?_sheet(st),
        ],
        portrait: await _image(id, ImageRecord.portrait, name),
        fullBody: await _image(id, ImageRecord.fullBody, name),
      ));
    }
    // Compañeros del grupo con ficha que no son PNJ.
    final npcNames = {for (final n in db.npcs(id)) AppDatabase.normalize(n.name)};
    for (final st in states.values) {
      final n = AppDatabase.normalize(st.name);
      if (playerNames.contains(n) || npcNames.contains(n)) continue;
      players.add(PdfCharacter(
        name: st.name,
        subtitle: 'Compañero del grupo',
        fields: [('Notas', st.notes), ...?_sheet(st)],
        portrait: await _image(id, ImageRecord.portrait, st.name),
        fullBody: await _image(id, ImageRecord.fullBody, st.name),
      ));
    }

    // PNJ.
    final bibleNpcs = {for (final n in _maps(b['npcs'])) AppDatabase.normalize(_s(n['name'])): n};
    final npcs = <PdfCharacter>[];
    PdfCharacter? villain;
    for (final n in db.npcs(id)) {
      final bn = bibleNpcs[AppDatabase.normalize(n.name)] ?? const {};
      final isVillain = villainName.isNotEmpty && AppDatabase.normalize(villainName) == AppDatabase.normalize(n.name);
      final who = [_s(bn['gender']), _s(bn['age'])].where((e) => e.isNotEmpty).join(', ');
      final role = _s(bn['role']);
      final ch = PdfCharacter(
        name: n.name,
        subtitle: isVillain ? 'Antagonista' : [role, who].where((e) => e.isNotEmpty).join(' · '),
        fields: [
          if (isVillain) ('Motivación', _s(villainMap['motivation'])),
          if (bn.isEmpty && !isVillain) ('Quién es', n.description) else ('Personalidad', _s(bn['personality'])),
          ('Trasfondo', _s(bn['backstory'])),
          ('Objetivo', n.goal.isNotEmpty ? n.goal : _s(bn['goal'])),
          ('Actitud hacia el grupo', Npc.attitudeNames[n.attitude] ?? ''),
          ('Voz', n.voiceHint.isNotEmpty ? n.voiceHint : _s(bn['voice'])),
          ('Lo que sabe', n.knows.take(8).join('\n')),
        ],
        masterFields: [
          if (isVillain) ('Plan', _s(villainMap['plan'])),
          ('Secreto', _s(bn['secret'])),
        ],
        portrait: await _image(id, ImageRecord.portrait, n.name),
        fullBody: await _image(id, ImageRecord.fullBody, n.name),
      );
      if (isVillain) {
        villain = ch;
      } else {
        npcs.add(ch);
      }
    }
    if (villain == null && villainName.isNotEmpty) {
      villain = PdfCharacter(
        name: villainName,
        subtitle: 'Antagonista',
        fields: [('Motivación', _s(villainMap['motivation']))],
        masterFields: [('Plan', _s(villainMap['plan']))],
        portrait: await _image(id, ImageRecord.portrait, villainName),
        fullBody: await _image(id, ImageRecord.fullBody, villainName),
      );
    }

    // Lugares: los de la biblia con su escena y luego las demás escenas.
    final scenes = images.scenes(id);
    final used = <int>{};
    final places = <PdfPlace>[];
    PdfPicture? cover;
    for (final l in _maps(b['locations'])) {
      final name = _s(l['name']);
      if (name.isEmpty) continue;
      final desc = _s(l['description']);
      final rec = _sceneFor(scenes, name);
      if (rec?.id != null) used.add(rec!.id!);
      final pic = await _scenePicture(rec, '$name $desc');
      places.add(PdfPlace(name: name, description: desc, picture: pic));
    }
    for (final r in scenes) {
      if (used.contains(r.id) || ImageLibrary.fileFor(r) == null) continue;
      places.add(PdfPlace(name: r.subject, description: r.description, picture: await _scenePicture(r, r.subject)));
    }

    // Portada: la imagen fijada en la mesa, o la primera escena dibujada.
    final pinned = images.pinned(c);
    if (pinned != null) cover = await _file(ImageLibrary.fileFor(pinned), maxSide: 1600);
    if (cover == null) {
      for (final r in scenes) {
        if (r.origin == 'generada' || r.origin == 'manual' || r.origin == 'importada') {
          cover = await _file(ImageLibrary.fileFor(r), maxSide: 1600);
          if (cover != null) break;
        }
      }
    }
    cover ??= places.map((e) => e.picture).whereType<PdfPicture>().firstOrNull;
    cover ??= await _background(Scenes.detect('${c.setting} ${c.theme}')?.id ?? 'castillo');

    // Actos (con la escena del lugar que nombran, si la hay).
    final acts = <(String, String, String, String, PdfPicture?)>[];
    for (final a in c.acts) {
      final text = '${_s(a['title'])} ${_s(a['summary'])}';
      PdfPicture? pic;
      for (final pl in places) {
        if (pl.picture != null && pl.name.length >= 4 && AppDatabase.normalize(text).contains(AppDatabase.normalize(pl.name))) {
          pic = pl.picture;
          break;
        }
      }
      acts.add((_s(a['title']), _s(a['summary']), _s(a['goal']), _s(a['twist']), pic));
    }
    final actPhases = [for (final a in c.acts) _s(a['phase'])];
    final actScenes = [
      for (final a in c.acts)
        [
          for (final sc in _maps(a['scenes']))
            (StoryMix.typeOf(_s(sc['type'])).name, _s(sc['title']), _s(sc['description'])),
        ],
    ];
    final rhythm = StoryMix.fromJson(b['mezcla'])?.weightsText() ?? '';

    // Mapas.
    final mapPages = <PdfMapPage>[];
    for (final m in db.maps(campaignId: id).reversed) {
      final pic = await _file(File(root.resolve(m.imagePath)), maxSide: 1800);
      if (pic == null) continue;
      mapPages.add(PdfMapPage(
        title: m.title,
        picture: pic,
        rooms: [for (final r in m.roomKey) ('${r['n'] ?? ''}', _s(r['title']), _s(r['text']))],
      ));
    }

    final previous = b['parte_anterior'] is Map ? _s((b['parte_anterior'] as Map)['title']) : '';
    return CampaignPdfData(
      title: c.title,
      subtitle: [c.theme, c.tone].where((e) => e.trim().isNotEmpty).join('  ·  '),
      previousPart: previous,
      premise: c.premise,
      hook: _s(b['hook']),
      setting: c.setting,
      acts: acts,
      actPhases: actPhases,
      actScenes: actScenes,
      rhythm: rhythm,
      book: [
        for (final ch in _maps(b['libro']))
          if (_s(ch['texto']).isNotEmpty) (_s(ch['titulo']), _s(ch['texto'])),
      ],
      villain: villain,
      players: players,
      npcs: npcs,
      places: places,
      factions: [for (final f in _maps(b['factions'])) if (_s(f['name']).isNotEmpty) (_s(f['name']), _s(f['goal']))],
      maps: mapPages,
      chronicle: [
        for (final s in db.sessions(id))
          if (s.summary.trim().isNotEmpty) ('Sesión ${s.number}', s.summary),
      ],
      memory: c.memory,
      secrets: _strings(b['secrets']),
      clues: _strings(b['clues']),
      endings: _strings(b['endings']),
      cover: cover,
    );
  }

  List<(String, String)>? _sheet(CharacterState? st) {
    if (st == null) return null;
    return [
      ('Puntos de vida', '${st.hp} / ${st.maxHp}${st.gold > 0 ? '   ·   Oro: ${st.gold}' : ''}'),
      ('Estados', st.conditions.join(', ')),
      ('Inventario', st.inventory.map((i) => i.qty > 1 ? '${i.name} (x${i.qty})' : i.name).join(', ')),
      ('Habilidades', st.mods.entries.map((e) => '${e.key} ${e.value >= 0 ? '+' : ''}${e.value}').join(', ')),
    ];
  }

  ImageRecord? _sceneFor(List<ImageRecord> scenes, String name) {
    final n = AppDatabase.normalize(name);
    ImageRecord? partial;
    for (final r in scenes) {
      final s = AppDatabase.normalize(r.subject);
      if (s == n) return r;
      if (partial == null && s.length >= 5 && (s.contains(n) || n.contains(s))) partial = r;
    }
    return partial;
  }

  /// La escena dibujada o elegida; si no hay, el fondo de su tipo de lugar.
  Future<PdfPicture?> _scenePicture(ImageRecord? r, String text) async {
    final own = await _file(ImageLibrary.fileFor(r));
    if (own != null) return own;
    final kind = Scenes.byId(r?.scene) ?? Scenes.detect(text);
    return kind == null ? null : _background(kind.id);
  }

  final Map<String, PdfPicture?> _bgCache = {};

  Future<PdfPicture?> _background(String sceneId) async {
    if (_bgCache.containsKey(sceneId)) return _bgCache[sceneId];
    PdfPicture? pic;
    final stored = settings.sceneBackground(sceneId);
    if (stored.isNotEmpty && !stored.startsWith('asset:')) pic = await _file(File(root.resolve(stored)));
    if (pic == null && loadAsset != null) {
      final bytes = await loadAsset!('assets/base/imagenes/escenas/$sceneId.jpg');
      if (bytes != null) pic = await PdfPicture.prepare(bytes);
    }
    return _bgCache[sceneId] = pic;
  }

  Future<PdfPicture?> _image(int campaignId, String kind, String subject) =>
      _file(images.fileOf(campaignId, kind, subject), maxSide: kind == ImageRecord.portrait ? 500 : 900);

  Future<PdfPicture?> _file(File? f, {int maxSide = 1200}) async {
    if (f == null || !f.existsSync()) return null;
    try {
      return await PdfPicture.prepare(await f.readAsBytes(), maxSide: maxSide);
    } catch (_) {
      return null;
    }
  }

  static String _s(Object? v) => (v ?? '').toString().trim();
  static List<Map> _maps(Object? v) => v is List ? v.whereType<Map>().toList() : const [];
  static List<String> _strings(Object? v) => v is List ? v.map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList() : const [];
}

List<int> _renderPdf(CampaignPdfData data) => CampaignPdf.render(data);
