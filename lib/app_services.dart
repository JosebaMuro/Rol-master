import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'ai/ai_engine.dart';
import 'ai/campaign_builder.dart';
import 'ai/director.dart';
import 'ai/freellmapi/freellmapi_android.dart';
import 'ai/freellmapi/freellmapi_local.dart';
import 'ai/llama_service.dart';
import 'ai/memory/graph.dart';
import 'ai/memory/rag.dart';
import 'ai/sequel_builder.dart';
import 'avatar/avatar_service.dart';
import 'core/base_library.dart';
import 'core/bundled_models.dart';
import 'core/db.dart';
import 'core/portable.dart';
import 'core/settings.dart';
import 'docs/doc_library.dart';
import 'export/campaign_pdf_exporter.dart';
import 'images/image_library.dart';
import 'logs/log_service.dart';
import 'maps/map_service.dart';
import 'music/music_service.dart';
import 'music/theme_music.dart';
import 'voice/speech_input.dart';
import 'voice/voice_packs.dart';
import 'voice/voice_service.dart';

/// Contenedor de todos los servicios de la app.
class AppServices {
  AppServices._({
    required this.settings,
    required this.db,
    required this.llm,
    required this.local,
    required this.rag,
    required this.graph,
    required this.voicePacks,
    required this.voices,
    required this.music,
    required this.maps,
    required this.logs,
    required this.docs,
    required this.dataRoot,
    required this.speech,
    required this.bundled,
    required this.images,
    required this.base,
  }) {
    pdf = CampaignPdfExporter(
      db: db,
      images: images,
      settings: settings,
      root: dataRoot,
      maps: maps,
      loadAsset: base.asset,
    );
    images.onBatchDone = (c) {
      // Si la campaña ya tiene PDF, se rehace con las imágenes nuevas.
      if (settings.campaignPdf && pdf.existing(c) != null && !pdf.working.contains(c.id)) {
        unawaited(pdf.export(c).then((_) {}, onError: (_) {}));
      }
    };
  }

  final AppSettings settings;
  final AppDatabase db;
  /// Motor de IA: FreeLLMAPI por defecto y el modelo local como alternativa.
  final AiEngine llm;

  /// Modelo local (llama.cpp): carga, estado, embeddings y visión.
  final LlamaService local;
  final RagMemory rag;
  final KnowledgeGraph graph;
  final VoicePackManager voicePacks;
  final VoiceService voices;
  final MusicService music;
  final MapService maps;
  final LogService logs;
  final DocLibrary docs;
  /// Micrófono + reconocimiento de voz local.
  final SpeechInput speech;
  /// Voces y reconocimiento que vienen con la app.
  final BundledModels bundled;
  /// Retratos, cuerpos enteros y escenas, y el generador de imágenes.
  final ImageLibrary images;
  /// Fondos, retratos de arquetipos y música que trae la app de serie.
  final BaseLibrary base;
  /// Avatares vivos de los personajes (parpadean, hablan y respiran).
  late final AvatarService avatars = AvatarService(
    db,
    images,
    settings: settings,
    lpModelDir: p.join(dataRoot.models, 'liveportrait'),
    lpCacheDir: p.join(dataRoot.root, 'avatares_ia'),
  );

  /// Hilo musical de los menús (se calla durante las partidas).
  late final ThemeMusic theme = ThemeMusic(settings, music);
  /// PDF ilustrado de cada campaña (historia, imágenes y personajes).
  late final CampaignPdfExporter pdf;
  /// Carpeta única con todos los datos (portable).
  final DataRoot dataRoot;
  String get dataDir => dataRoot.root;

  static Future<AppServices> init() async {
    String fallback;
    try {
      fallback = p.join((await getApplicationDocumentsDirectory()).path, 'DirectorDeRol');
    } catch (_) {
      fallback = p.join((await getApplicationSupportDirectory()).path, 'DirectorDeRol');
    }
    String? androidDir;
    if (Platform.isAndroid) {
      // Carpeta externa de la app: se ve desde el PC por USB
      // (Android/data/<paquete>/files/DirectorDeRol).
      final ext = await getExternalStorageDirectory();
      if (ext != null) androidDir = p.join(ext.path, 'DirectorDeRol');
      fallback = p.join((await getApplicationSupportDirectory()).path, 'DirectorDeRol');
    }
    final root = DataRoot.locate(fallback: fallback, androidDir: androidDir);
    await ImageLibrary.initAndroid();
    final settings = AppSettings.load(root.settingsFile);

    final db = AppDatabase.open(root.database, root: root);
    final local = LlamaService(settings, root);
    // FreeLLMAPI integrado: base de datos y claves en la carpeta de datos
    // (portable) y, en Android, en la carpeta interna de la app.
    final fl = EmbeddedFreeLlmApi.instance;
    fl.dataDir = () async => Platform.isAndroid
        ? p.join((await getApplicationSupportDirectory()).path, 'freellmapi')
        : p.join(root.root, 'freellmapi');
    if (Platform.isAndroid) fl.prepare = prepareAndroidFreeLlmApi;
    final llm = AiEngine(settings, local, embedded: fl);
    final rag = RagMemory(db, llm);
    final graph = KnowledgeGraph(db);
    // Modelos incluidos con la app: en escritorio se usan desde la carpeta
    // del programa; en Android se copian del APK la primera vez (abajo).
    final included = BundledModels.desktopDir();
    final packs = VoicePackManager(root.voices, bundledDirs: [if (included != null) p.join(included, 'voces')]);
    await packs.refresh();
    final voices = VoiceService(settings: settings, packs: packs, tempDir: root.tmp);
    final music = MusicService(db, settings, root)..init();
    voices.onSpeakingChanged = music.duck;
    final maps = MapService(db, llm, root.maps);
    final logs = LogService(db, root.logs, exportsDir: root.exports);

    final s = AppServices._(
      settings: settings,
      db: db,
      llm: llm,
      local: local,
      rag: rag,
      graph: graph,
      voicePacks: packs,
      voices: voices,
      music: music,
      maps: maps,
      logs: logs,
      docs: DocLibrary(db, rag, llm, root),
      dataRoot: root,
      speech: SpeechInput(
        root.speech,
        selectedModel: settings.speechModel,
        bundledDirs: [if (included != null) p.join(included, 'reconocimiento')],
      ),
      bundled: BundledModels(root),
      images: ImageLibrary(db, llm, settings, root),
      base: BaseLibrary(db, settings, root),
    );
    if (Platform.isAndroid) s._installBundled();
    // Fondos y música de serie (sólo lo que falte; no repone lo que se quitó).
    unawaited(s.base.install().then((n) {
      if (n > 0) music.changed();
    }));
    unawaited(s.theme.start());
    // Carga en segundo plano para no retrasar el arranque.
    voices.init();
    llm.init();
    if (settings.chatModel.isNotEmpty) local.loadChatModel();
    if (settings.embedModel.isNotEmpty) local.loadEmbedModel();
    return s;
  }

  Future<void> _installBundled() async {
    final copied = await bundled.installFromAssets();
    if (copied == null) return;
    for (final id in copied.voices) {
      voicePacks.register(id);
    }
    await voicePacks.refresh();
    speech.rescan();
  }

  DirectorConfig get directorConfig => DirectorConfig(
        temperature: settings.temperature,
        maxTokens: settings.maxTokens,
        thinking: settings.thinking,
        thinkingBudget: settings.thinkingBudget,
        contextSize: settings.contextSize,
        worldEvery: settings.worldEvery,
      );

  Director director() => Director(
        db: db,
        llm: llm,
        rag: rag,
        graph: graph,
        config: directorConfig,
        voiceAssigner: voices.assign,
      );

  CampaignBuilder campaignBuilder() => CampaignBuilder(
        db: db,
        llm: llm,
        rag: rag,
        graph: graph,
        voiceAssigner: voices.assign,
      );

  SequelBuilder sequelBuilder() => SequelBuilder(
        db: db,
        llm: llm,
        rag: rag,
        graph: graph,
        builder: campaignBuilder(),
        root: dataRoot,
      );

  Future<void> dispose() async {
    await voices.stop();
    await music.stop();
    await theme.dispose();
    speech.dispose();
    await llm.shutdown();
    db.close();
  }
}
