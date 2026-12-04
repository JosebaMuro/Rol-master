// Cliente de un endpoint compatible con OpenAI (FreeLLMAPI u otro): chat en
// streaming (SSE) y JSON. Lo mismo que hace Herrero (lib/ai/remote_llm.dart),
// adaptado al director: narración, razonamiento y objetos JSON.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../llm.dart';

/// Proyecto FreeLLMAPI (proxy que reúne los planes gratuitos de muchos
/// proveedores tras un único endpoint `/v1` compatible con OpenAI).
const freeLlmApiRepo = 'https://github.com/tashfeenahmed/freellmapi';

/// Direcciones habituales de FreeLLMAPI: servidor/Docker y app de escritorio.
const freeLlmApiDocker = 'http://localhost:3001/v1';
const freeLlmApiDesktop = 'http://127.0.0.1:31415/v1';

/// Endpoint listo para llamar.
class RemoteEndpoint {
  const RemoteEndpoint({required this.baseUrl, this.apiKey = '', this.model = 'auto', this.timeoutS = 120});

  /// URL base hasta `/v1` (se admite sin `/v1` y con barra final).
  final String baseUrl;

  /// Clave unificada (`freellmapi-…`) o la del proveedor; vacía si no pide.
  final String apiKey;

  /// `auto` deja elegir a FreeLLMAPI (`auto:fast`, `auto:smart`, un id…).
  final String model;
  final int timeoutS;

  String get url => normalizeBaseUrl(baseUrl);
}

/// `http://host:3001`, `http://host:3001/`, `…/v1/` -> `http://host:3001/v1`.
String normalizeBaseUrl(String url) {
  var u = url.trim();
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  if (u.isEmpty) return u;
  if (!u.contains('://')) u = 'http://$u';
  for (final tail in ['/chat/completions', '/models']) {
    if (u.endsWith(tail)) u = u.substring(0, u.length - tail.length);
  }
  if (!RegExp(r'/v\d+[a-z]*$').hasMatch(u)) u = '$u/v1';
  return u;
}

Map<String, String> _headers(RemoteEndpoint e) => {
      'Content-Type': 'application/json',
      'Accept': 'text/event-stream, application/json',
      if (e.apiKey.trim().isNotEmpty) 'Authorization': 'Bearer ${e.apiKey.trim()}',
    };

/// Error del endpoint con un mensaje que se entiende.
class RemoteLlmException implements Exception {
  RemoteLlmException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Error legible del endpoint.
String remoteError(Object e, String baseUrl) {
  final base = normalizeBaseUrl(baseUrl);
  if (e is RemoteLlmException) return e.message;
  if (e is SocketException || e is http.ClientException) {
    return 'No se puede conectar con $base. ¿Está FreeLLMAPI en marcha? '
        'Desde el móvil usa la IP del PC (y en Docker, HOST_BIND=0.0.0.0).';
  }
  if (e is TimeoutException) return 'FreeLLMAPI no ha respondido a tiempo ($base).';
  return '$e'.replaceFirst('Exception: ', '');
}

String httpError(int code, String body) {
  var msg = body.trim();
  try {
    final j = jsonDecode(body);
    if (j is Map) {
      final err = j['error'];
      msg = err is Map ? '${err['message'] ?? err}' : '${err ?? j['message'] ?? body}';
    }
  } catch (_) {}
  if (msg.length > 200) msg = '${msg.substring(0, 200)}…';
  return switch (code) {
    401 || 403 => 'Clave no válida o ausente (HTTP $code). Copia la clave unificada de la página Keys de FreeLLMAPI.',
    404 => 'Ruta no encontrada (HTTP 404): revisa que la URL base acabe en /v1. $msg',
    429 => 'Sin cuota en los proveedores ahora mismo (HTTP 429). Añade más claves en el panel de FreeLLMAPI. $msg',
    _ => 'HTTP $code: $msg',
  };
}

/// Modelos que ofrece el endpoint (`GET /models`), con `auto` delante.
Future<List<String>> listRemoteModels(RemoteEndpoint e, {http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final r = await c.get(Uri.parse('${e.url}/models'), headers: _headers(e)).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw RemoteLlmException(httpError(r.statusCode, r.body));
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    final data = j is Map ? j['data'] : j;
    final ids = <String>[
      for (final m in (data as List? ?? const []))
        if (m is Map && m['id'] is String) m['id'] as String,
    ]..sort();
    return ['auto', for (final id in ids) if (id != 'auto') id];
  } finally {
    if (client == null) c.close();
  }
}

/// Mensajes en formato OpenAI. Las imágenes no se envían: FreeLLMAPI elige
/// el proveedor y no todos ven imágenes (para eso está el modelo local).
List<Map<String, String>> openAiMessages(List<LlmMessage> messages) => [
      for (final m in messages)
        {
          'role': switch (m.role) {
            LlmRole.system => 'system',
            LlmRole.user => 'user',
            LlmRole.assistant => 'assistant',
          },
          'content': m.text,
        },
    ];

/// Chat en streaming contra el endpoint. Devuelve el texto visible y el
/// razonamiento (`reasoning_content` del proveedor o bloques `<think>` en línea).
/// [onRoute] recibe el proveedor/modelo que eligió FreeLLMAPI (`x-routed-via`).
Stream<LlmChunk> remoteChat(
  RemoteEndpoint e,
  List<LlmMessage> messages, {
  double temperature = 0.8,
  int maxTokens = 1024,
  http.Client? client,
  void Function(String via)? onRoute,
  Future<void>? cancel,
}) {
  final c = client ?? http.Client();
  late final StreamController<LlmChunk> out;
  StreamSubscription<String>? sub;
  var closed = false;

  void finish([Object? error]) {
    if (closed) return;
    closed = true;
    sub?.cancel();
    if (error != null) out.addError(RemoteLlmException(remoteError(error, e.baseUrl)));
    out.close();
    if (client == null) c.close();
  }

  Future<void> run() async {
    final req = http.Request('POST', Uri.parse('${e.url}/chat/completions'))
      ..headers.addAll(_headers(e))
      ..body = jsonEncode({
        'model': e.model.trim().isEmpty ? 'auto' : e.model.trim(),
        'messages': openAiMessages(messages),
        'temperature': temperature,
        'max_tokens': maxTokens,
        'stream': true,
      });
    final resp = await c.send(req).timeout(Duration(seconds: e.timeoutS));
    if (resp.statusCode != 200) {
      throw RemoteLlmException(httpError(resp.statusCode, await resp.stream.bytesToString()));
    }
    final via = resp.headers['x-routed-via'];
    if (via != null && via.isNotEmpty) onRoute?.call(via);
    final splitter = ThinkSplitter();
    void emit(String text, String thinking) {
      if (closed) return;
      final s = splitter.add(text);
      final chunk = LlmChunk(text: s.text, thinking: thinking + s.thinking);
      if (chunk.text.isNotEmpty || chunk.thinking.isNotEmpty) out.add(chunk);
    }

    final isSse = (resp.headers['content-type'] ?? '').contains('event-stream');
    if (!isSse) {
      final j = jsonDecode(await resp.stream.bytesToString()) as Map<String, dynamic>;
      final msg = ((j['choices'] as List).first as Map)['message'] as Map;
      emit('${msg['content'] ?? ''}', '${msg['reasoning_content'] ?? msg['reasoning'] ?? ''}');
    } else {
      final done = Completer<void>();
      sub = resp.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .timeout(Duration(seconds: e.timeoutS))
          .listen(
        (line) {
          if (!line.startsWith('data:')) return;
          final data = line.substring(5).trim();
          if (data == '[DONE]') return;
          try {
            final j = jsonDecode(data) as Map<String, dynamic>;
            if (j['error'] != null) throw RemoteLlmException('${(j['error'] as Map?)?['message'] ?? j['error']}');
            final ch = j['choices'] as List?;
            if (ch == null || ch.isEmpty) return;
            final d = ((ch.first as Map)['delta'] ?? const {}) as Map;
            final r = d['reasoning_content'] ?? d['reasoning'];
            final ct = d['content'];
            emit(ct is String ? ct : '', r is String ? r : '');
          } on FormatException {
            // trozo incompleto: se ignora
          } catch (err) {
            if (!done.isCompleted) done.completeError(err);
          }
        },
        onError: (Object err) {
          if (!done.isCompleted) done.completeError(err);
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );
      await done.future;
    }
    final rest = splitter.close();
    if (!closed && (rest.text.isNotEmpty || rest.thinking.isNotEmpty)) out.add(rest);
  }

  out = StreamController<LlmChunk>(
    onListen: () {
      run().then((_) => finish(), onError: (Object err) => finish(err));
      cancel?.then((_) => finish());
    },
    onCancel: () => finish(),
  );
  return out.stream;
}

/// Pide un objeto JSON que cumpla [schema]. No todos los proveedores admiten
/// `response_format`, así que el esquema va en las instrucciones y el objeto
/// se saca del texto.
Future<Map<String, dynamic>> remoteJson(
  RemoteEndpoint e,
  List<LlmMessage> messages, {
  required Map<String, dynamic> schema,
  int maxTokens = 1024,
  double temperature = 0.4,
  http.Client? client,
}) async {
  final rule = 'Responde SOLO con un objeto JSON válido que cumpla este esquema JSON, '
      'sin explicaciones ni bloques de código:\n${jsonEncode(schema)}';
  final input = [...messages, LlmMessage.user(rule)];
  final buf = StringBuffer();
  await for (final c in remoteChat(e, input, temperature: temperature, maxTokens: maxTokens, client: client)) {
    buf.write(c.text);
  }
  final j = extractJsonObject(buf.toString());
  if (j.isEmpty) {
    final t = buf.toString().trim();
    throw RemoteLlmException('FreeLLMAPI no ha devuelto un JSON: «${t.length > 160 ? '${t.substring(0, 160)}…' : t}»');
  }
  return j;
}
