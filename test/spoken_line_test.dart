import 'dart:typed_data';

import 'package:director_de_rol/core/models.dart';
import 'package:director_de_rol/ui/widgets/rich_message.dart';
import 'package:director_de_rol/ui/widgets/spoken_line.dart';
import 'package:director_de_rol/voice/voice_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('las letras dichas acaban en final de palabra', () {
    const t = 'Bienvenidos a la taberna, viajeros.';
    expect(spokenChars(t, 0), 0);
    expect(spokenChars(t, 1), t.length);
    final k = spokenChars(t, .1);
    expect(t.substring(0, k), 'Bienvenidos');
  });

  test('los silencios no hacen avanzar el texto', () {
    // 10 pasos de voz, 10 de silencio, 10 de voz.
    final env = Float32List.fromList([...List.filled(10, .8), ...List.filled(10, 0.0), ...List.filled(10, .8)]);
    final f = VoiceService.spokenFraction(env);
    expect(f[9], closeTo(.5, 1e-6));
    expect(f[19], closeTo(.5, 1e-6)); // en la pausa no avanza
    expect(f.last, closeTo(1, 1e-6));
  });

  test('en frases largas se ve desde la oración en curso', () {
    const t = 'Primera frase. Segunda frase aquí.';
    expect(t.substring(sentenceStart(t, 20)), 'Segunda frase aquí.');
  });

  testWidgets('el subtítulo se ilumina según el avance', (tester) async {
    var p = 0.0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SpokenLine(text: 'Hola viajero, pasa y siéntate.', progress: () => p),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 20));
    // El primer trozo con color blanco es lo ya dicho.
    String lit() {
      final rt = tester.widget<RichText>(find.byType(RichText).first);
      String? out;
      rt.text.visitChildren((s) {
        if (out == null && s is TextSpan && s.style?.color == Colors.white) out = s.text ?? '';
        return out == null;
      });
      return out ?? '';
    }

    expect(lit(), '');
    p = .2;
    await tester.pump(const Duration(milliseconds: 20));
    expect(lit(), 'Hola viajero');
  });

  testWidgets('la frase que se lee se resalta en el mensaje', (tester) async {
    final m = ChatMessage(campaignId: 1, sessionId: 1, role: MessageRole.gm, speaker: 'Director', content: 'La puerta cruje.\n**Bran:** «¿Quién anda ahí?»');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageBubble(message: m, reading: '¿Quién anda ahí?'),
        ),
      ),
    );
    final st = tester.widget<SelectableText>(find.byType(SelectableText));
    final spans = <TextSpan>[];
    st.textSpan!.visitChildren((s) {
      if (s is TextSpan && s.text == '¿Quién anda ahí?') spans.add(s);
      return true;
    });
    expect(spans.single.style?.backgroundColor, isNotNull);
  });
}
