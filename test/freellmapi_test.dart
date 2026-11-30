import 'dart:convert';

import 'package:director_de_rol/ai/ai_engine.dart';
import 'package:director_de_rol/ai/freellmapi/freellmapi_local.dart';
import 'package:director_de_rol/ai/freellmapi/remote_llm.dart';
import 'package:director_de_rol/ai/llama_service.dart';
import 'package:director_de_rol/ai/llm.dart';
import 'package:director_de_rol/core/portable.dart';
import 'package:director_de_rol/core/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'dart:io';

String sse(List<Map<String, Object?>> deltas) => [
      for (final d in deltas)
        'data: ${jsonEncode({
              'choices': [
                {'delta': d}
              ]
            })}\n',
      'data: [DONE]\n',
    ].join('\n');

/// FreeLLMAPI de mentira: responde en SSE y apunta lo que recibe.
MockClient fakeServer(String body, {int status = 200, List<Map<String, dynamic>>? sent}) =>
    MockClient.streaming((req, bodyStream) async {
      final raw = await bodyStream.bytesToString();
      if (raw.isNotEmpty) sent?.add(jsonDecode(raw) as Map<String, dynamic>);
      return http.StreamedResponse(
        Stream.value(utf8.encode(body)),
        status,
        headers: {
          'content-type': status == 200 ? 'text/event-stream' : 'application/json',
          'x-routed-via': 'groq/llama-3.3-70b',
        },
      );
    });

void main() {
  test('URL base: se completa hasta /v1', () {
    expect(normalizeBaseUrl('localhost:3001'), 'http://localhost:3001/v1');
    expect(normalizeBaseUrl('http://127.0.0.1:31415/v1/'), 'http://127.0.0.1:31415/v1');
    expect(normalizeBaseUrl('http://pc:3001/v1/chat/completions'), 'http://pc:3001/v1');
  });

  test('chat en streaming: texto, razonamiento del proveedor y <think> en línea', () async {
    final sent = <Map<String, dynamic>>[];
    final client = fakeServer(
        sse([
          {'reasoning_content': 'El guardia '},
          {'content': '<thi'},
          {'content': 'nk>duda</think>La puerta '},
          {'content': 'cruje.'},
        ]),
        sent: sent);
    var via = '';
    final chunks = await remoteChat(
      const RemoteEndpoint(baseUrl: 'http://x:3001', apiKey: 'freellmapi-abc'),
      const [LlmMessage.system('Eres el director.'), LlmMessage.user('Abro la puerta')],
      client: client,
      onRoute: (v) => via = v,
    ).toList();
    expect(chunks.map((c) => c.text).join(), 'La puerta cruje.');
    expect(chunks.map((c) => c.thinking).join(), 'El guardia duda');
    expect(via, 'groq/llama-3.3-70b');
    expect(sent.single['model'], 'auto');
    expect(sent.single['stream'], true);
    expect((sent.single['messages'] as List).first, {'role': 'system', 'content': 'Eres el director.'});
  });

  test('sin cuota: el error se entiende', () async {
    final client = fakeServer('{"error":{"message":"all providers exhausted"}}', status: 429);
    await expectLater(
      remoteChat(const RemoteEndpoint(baseUrl: 'http://x/v1'), const [LlmMessage.user('hola')], client: client)
          .toList(),
      throwsA(predicate((e) => '$e'.contains('Sin cuota') && '$e'.contains('exhausted'))),
    );
  });

  test('JSON: el esquema va en las instrucciones y se saca el objeto', () async {
    final sent = <Map<String, dynamic>>[];
    final client = fakeServer(
        sse([
          {'content': '```json\n{"entities": [{"name": "Mara"}],'},
          {'content': ' "relations": []}\n```'},
        ]),
        sent: sent);
    final j = await remoteJson(
      const RemoteEndpoint(baseUrl: 'http://x/v1'),
      const [LlmMessage.user('Extrae')],
      schema: {'type': 'object'},
      client: client,
    );
    expect(j['entities'], [
      {'name': 'Mara'}
    ]);
    final last = (sent.single['messages'] as List).last as Map;
    expect(last['content'], contains('{"type":"object"}'));
  });

  group('AiEngine', () {
    late Directory tmp;
    late AppSettings settings;
    late LlamaService local;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('ai-');
      settings = AppSettings(JsonPrefs.memory());
      local = LlamaService(settings, DataRoot(tmp.path));
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('FreeLLMAPI es el proveedor por defecto', () {
      expect(settings.llmProvider, 'freellmapi');
      expect(settings.freeLlmEmbedded, isTrue);
      expect(settings.freeLlmModel, 'auto');
      expect(settings.freeLlmFallbackLocal, isTrue);
    });

    test('narra FreeLLMAPI externo y pide razonamiento guiado', () async {
      settings.freeLlmEmbedded = false;
      settings.freeLlmUrl = 'http://pc:3001';
      final sent = <Map<String, dynamic>>[];
      final ai = AiEngine(settings, local,
          embedded: EmbeddedFreeLlmApi(locate: () => null),
          client: fakeServer(sse([
            {'content': '<think>plan</think>Hola.'}
          ]), sent: sent));
      expect(ai.isReady, isTrue, reason: 'sin modelo local también se puede jugar');
      final out = await ai.chat(const [LlmMessage.system('Director'), LlmMessage.user('hola')], thinking: true).toList();
      expect(out.map((c) => c.text).join(), 'Hola.');
      expect(out.map((c) => c.thinking).join(), 'plan');
      expect(ai.lastRoute, 'groq/llama-3.3-70b');
      final sys = ((sent.single['messages'] as List).first as Map)['content'] as String;
      expect(sys, contains('<think>'));
    });

    test('el integrado sin paquete no se ofrece; con modelo local elegido no se usa FreeLLMAPI', () async {
      final ai = AiEngine(settings, local, embedded: EmbeddedFreeLlmApi(locate: () => null));
      await ai.init();
      expect(ai.bundled, isFalse);
      expect(ai.freeLlmReady, isFalse);
      expect(ai.isReady, isFalse);
      settings.llmProvider = 'local';
      expect(ai.usesFreeLlm, isFalse);
    });

    test('si FreeLLMAPI falla y no hay modelo local, se ve el error', () async {
      settings.freeLlmEmbedded = false;
      settings.freeLlmUrl = 'http://pc:3001';
      final ai = AiEngine(settings, local,
          embedded: EmbeddedFreeLlmApi(locate: () => null), client: fakeServer('{"error":"no"}', status: 401));
      await expectLater(ai.chat(const [LlmMessage.user('hola')]).toList(),
          throwsA(predicate((e) => '$e'.contains('Clave no válida'))));
      expect(ai.lastError, contains('Clave no válida'));
      expect(ai.lastFellBack, isFalse);
    });
  });
}
