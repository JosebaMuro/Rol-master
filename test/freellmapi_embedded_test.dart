// FreeLLMAPI integrado de verdad (como en Herrero): arranca el Node y el
// FreeLLMAPI del paquete (DIRECTOR_FREELLMAPI=<carpeta freellmapi de
// scripts/bundle_freellmapi.sh>), saca la clave sola por el modo escritorio,
// responde en /v1 y se para. Sin la variable solo se prueba el caso sin paquete.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:director_de_rol/ai/freellmapi/freellmapi_local.dart';
import 'package:director_de_rol/ai/freellmapi/remote_llm.dart';
import 'package:director_de_rol/ai/llm.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  final dir = Platform.environment['DIRECTOR_FREELLMAPI'];
  final skip = dir == null || dir.isEmpty ? 'sin DIRECTOR_FREELLMAPI' : null;

  test('sin paquete: lo dice claro', () async {
    final fl = EmbeddedFreeLlmApi(locate: () => null);
    expect(await fl.available(), isFalse);
    await expectLater(fl.endpoint(), throwsA(predicate((e) => '$e'.contains('no trae FreeLLMAPI'))));
    expect(fl.state, FreeLlmApiState.absent);
  });

  test('arranca, da la clave sola, responde en /v1 y se para', () async {
    final data = await Directory.systemTemp.createTemp('fl-');
    final fl = EmbeddedFreeLlmApi(basePort: 31590)..dataDir = () async => data.path;
    addTearDown(() async {
      await fl.stop();
      await data.delete(recursive: true);
    });
    expect(await fl.available(), isTrue);
    final (url, key) = await fl.endpoint();
    expect(url, 'http://127.0.0.1:31590/v1');
    expect(key, startsWith('freellmapi-'));
    expect(fl.state, FreeLlmApiState.running);
    expect(File('${data.path}/encryption.key').existsSync(), isTrue);

    final models = await listRemoteModels(RemoteEndpoint(baseUrl: url, apiKey: key));
    expect(models.first, 'auto');

    // sin clave, FreeLLMAPI rechaza
    final r = await http.get(Uri.parse('$url/models'));
    expect(r.statusCode, 401);

    // el panel se abre sin contraseña desde este equipo
    final page = await http.get(Uri.parse(fl.dashboardUrl!));
    expect(page.statusCode, 200);

    // una respuesta: sin claves de proveedor puede no haber cuota, pero el error se entiende
    try {
      final out = await remoteChat(
        RemoteEndpoint(baseUrl: url, apiKey: key, timeoutS: 60),
        const [LlmMessage.user('Di hola')],
        maxTokens: 20,
      ).toList();
      expect(out, isNotEmpty);
    } catch (e) {
      expect('$e', isNot(contains('Clave no válida')));
    }

    // una segunda app (o tras un cierre brusco) reutiliza el que hay
    final again = EmbeddedFreeLlmApi(basePort: 31590)..dataDir = () async => data.path;
    final (url2, key2) = await again.endpoint();
    expect((url2, key2), (url, key));

    await fl.stop();
    expect(fl.state, FreeLlmApiState.stopped);
    await Future<void>.delayed(const Duration(seconds: 1));
    await expectLater(http.get(Uri.parse('$url/models')), throwsA(anything));
    // la clave de cifrado se conserva entre arranques (las claves de proveedor siguen valiendo)
    final k1 = File('${data.path}/encryption.key').readAsStringSync();
    final (_, key3) = await fl.endpoint();
    expect(File('${data.path}/encryption.key').readAsStringSync(), k1);
    expect(key3, key, reason: 'misma base de datos, misma clave unificada');
  }, skip: skip);
}
