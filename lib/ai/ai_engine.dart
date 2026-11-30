import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/settings.dart';
import 'freellmapi/freellmapi_local.dart';
import 'freellmapi/remote_llm.dart';
import 'llama_service.dart';
import 'llm.dart';

/// Motor de IA de la app: FreeLLMAPI por defecto (el integrado, que la app
/// arranca sola, o uno externo) y el modelo local (llama.cpp) como alternativa
/// seleccionable y como respaldo si FreeLLMAPI falla. Los embeddings del RAG
/// y la visión siguen siendo locales.
class AiEngine extends ChangeNotifier implements TextGenerator {
  AiEngine(this.settings, this.local, {EmbeddedFreeLlmApi? embedded, this.client})
      : freeLlm = embedded ?? EmbeddedFreeLlmApi.instance {
    local.addListener(notifyListeners);
    settings.addListener(notifyListeners);
    _sub = freeLlm.changes.listen((_) => notifyListeners());
  }

  final AppSettings settings;

  /// Modelo local (llama.cpp): alternativa, respaldo, embeddings y visión.
  final LlamaService local;

  /// FreeLLMAPI que trae la app.
  final EmbeddedFreeLlmApi freeLlm;
  /// Cliente HTTP (pruebas); null = uno por petición.
  final http.Client? client;
  StreamSubscription<FreeLlmApiState>? _sub;

  /// La app trae FreeLLMAPI (se sabe tras [init]).
  bool bundled = false;
  String bundledVersion = '';

  /// Proveedor/modelo que eligió FreeLLMAPI en la última respuesta.
  String lastRoute = '';

  /// Último fallo de FreeLLMAPI (y si se pasó al modelo local).
  String? lastError;
  bool lastFellBack = false;

  Completer<void>? _cancel;

  /// Comprueba si la app trae FreeLLMAPI y, si es el proveedor, lo arranca en
  /// segundo plano para que la primera respuesta no espere.
  Future<void> init() async {
    try {
      final b = await freeLlm.bundle();
      bundled = b?.exists ?? false;
      bundledVersion = b?.version ?? '';
    } catch (e) {
      debugPrint('FreeLLMAPI integrado no disponible: $e');
      bundled = false;
    }
    notifyListeners();
    if (usesFreeLlm && settings.freeLlmEmbedded && bundled) {
      unawaited(freeLlm.endpoint().then((_) {}, onError: (Object e) => debugPrint('FreeLLMAPI no arranca: $e')));
    }
  }

  /// FreeLLMAPI es el proveedor elegido (lo es por defecto).
  bool get usesFreeLlm => settings.llmProvider != 'local';

  /// Se puede usar FreeLLMAPI ahora (integrado presente o URL externa puesta).
  bool get freeLlmReady {
    if (!usesFreeLlm) return false;
    if (settings.freeLlmEmbedded) return bundled && freeLlm.state != FreeLlmApiState.absent;
    return settings.freeLlmUrl.trim().isNotEmpty;
  }

  /// Texto corto para la interfaz: quién narra ahora.
  String get label {
    if (freeLlmReady) {
      final where = settings.freeLlmEmbedded ? 'integrado' : normalizeBaseUrl(settings.freeLlmUrl);
      return 'FreeLLMAPI ($where · ${settings.freeLlmModel})${lastRoute.isEmpty ? '' : ' · $lastRoute'}';
    }
    return local.isReady ? 'Modelo local' : 'Sin motor de IA';
  }

  /// URL y clave para llamar a FreeLLMAPI (arranca el integrado si hace falta).
  Future<RemoteEndpoint> endpoint() async {
    if (settings.freeLlmEmbedded) {
      final (url, key) = await freeLlm.endpoint();
      return RemoteEndpoint(baseUrl: url, apiKey: key, model: settings.freeLlmModel);
    }
    return RemoteEndpoint(baseUrl: settings.freeLlmUrl, apiKey: settings.freeLlmKey, model: settings.freeLlmModel);
  }

  bool get _canFallBack => settings.freeLlmFallbackLocal && local.isReady;

  @override
  bool get isReady => freeLlmReady || local.isReady;

  @override
  bool get canEmbed => local.canEmbed;

  /// Las imágenes las mira el modelo local (si se cargó con visión).
  @override
  bool get canSee => local.canSee;

  void _failed(Object e, {required bool fellBack}) {
    lastError = '$e';
    lastFellBack = fellBack;
    debugPrint('FreeLLMAPI: $e${fellBack ? ' · narra el modelo local' : ''}');
    notifyListeners();
  }

  @override
  Stream<LlmChunk> chat(
    List<LlmMessage> messages, {
    double temperature = 0.8,
    int maxTokens = 1024,
    bool thinking = false,
    int? thinkingBudget,
  }) async* {
    final withImages = messages.any((m) => m.images.isNotEmpty) && local.canSee;
    if (!freeLlmReady || withImages) {
      yield* local.chat(messages,
          temperature: temperature, maxTokens: maxTokens, thinking: thinking, thinkingBudget: thinkingBudget);
      return;
    }
    final cancel = _cancel = Completer<void>();
    final budget = thinkingBudget ?? 1024;
    // Los modelos de FreeLLMAPI cambian según el proveedor: se les pide que
    // razonen «guiados» (bloque <think>), como a Gemma en local.
    final input = thinking ? withGuidedThinking(messages, budget) : messages;
    var any = false;
    try {
      final e = await endpoint();
      await for (final c in remoteChat(
        e,
        input,
        temperature: temperature,
        maxTokens: maxTokens + (thinking ? budget : 0),
        client: client,
        cancel: cancel.future,
        onRoute: (via) {
          lastRoute = via;
          notifyListeners();
        },
      )) {
        any = true;
        yield c;
      }
      if (lastError != null) {
        lastError = null;
        lastFellBack = false;
        notifyListeners();
      }
    } catch (e) {
      if (cancel.isCompleted) return;
      // Si ya se había empezado a narrar no se mezcla con otra respuesta.
      if (any || !_canFallBack) {
        _failed(e, fellBack: false);
        rethrow;
      }
      _failed(e, fellBack: true);
      yield* local.chat(messages,
          temperature: temperature, maxTokens: maxTokens, thinking: thinking, thinkingBudget: thinkingBudget);
    }
  }

  @override
  Future<Map<String, dynamic>> json(
    List<LlmMessage> messages, {
    required Map<String, dynamic> schema,
    int maxTokens = 1024,
    double temperature = 0.4,
  }) async {
    if (!freeLlmReady) {
      return local.json(messages, schema: schema, maxTokens: maxTokens, temperature: temperature);
    }
    try {
      final e = await endpoint();
      return await remoteJson(e, messages,
          schema: schema, maxTokens: maxTokens, temperature: temperature, client: client);
    } catch (e) {
      if (!_canFallBack) {
        _failed(e, fellBack: false);
        rethrow;
      }
      _failed(e, fellBack: true);
      return local.json(messages, schema: schema, maxTokens: maxTokens, temperature: temperature);
    }
  }

  @override
  Future<List<double>?> embed(String text, {bool query = false}) => local.embed(text, query: query);

  @override
  void cancel() {
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete();
    local.cancel();
  }

  /// Para el FreeLLMAPI integrado y libera el modelo local.
  Future<void> shutdown() async {
    await _sub?.cancel();
    await freeLlm.stop();
    await local.shutdown();
  }

  @override
  void dispose() {
    local.removeListener(notifyListeners);
    settings.removeListener(notifyListeners);
    _sub?.cancel();
    super.dispose();
  }
}
