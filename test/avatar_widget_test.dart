import 'dart:io';

import 'package:director_de_rol/ai/llm.dart';
import 'package:director_de_rol/avatar/avatar_service.dart';
import 'package:director_de_rol/core/db.dart';
import 'package:director_de_rol/core/models.dart';
import 'package:director_de_rol/core/portable.dart';
import 'package:director_de_rol/core/settings.dart';
import 'package:director_de_rol/images/image_library.dart';
import 'package:director_de_rol/ui/avatar_editor_screen.dart';
import 'package:director_de_rol/ui/widgets/live_avatar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import 'fakes.dart';

void main() {
  late Directory tmp;
  late AppDatabase db;
  late ImageLibrary images;
  late AvatarService avatars;
  late Campaign c;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('avatar_');
    final root = DataRoot(p.join(tmp.path, 'datos'));
    db = AppDatabase.memory(root: root);
    images = ImageLibrary(db, FakeLlm() as TextGenerator, AppSettings(JsonPrefs.memory()), root);
    avatars = AvatarService(db, images);
    c = db.insertCampaign(Campaign(title: 'Prueba', theme: 'Fantasía', tone: 'épico'));
    final f = p.join(root.campaignImages(c.id!), 'bran.jpg');
    Directory(p.dirname(f)).createSync(recursive: true);
    File('assets/base/imagenes/retratos/bardo_m.jpg').copySync(f);
    db.saveImage(ImageRecord(campaignId: c.id!, kind: ImageRecord.portrait, subject: 'Bran', path: f));
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Widget app(Widget child) => MultiProvider(
        providers: [ChangeNotifierProvider.value(value: images), ChangeNotifierProvider.value(value: avatars)],
        child: MaterialApp(home: Scaffold(body: child)),
      );

  testWidgets('el avatar vivo se prepara, guarda la cara y se anima', (tester) async {
    // Se prepara fuera del reloj falso de la prueba (hilos y assets reales).
    await tester.runAsync(() => avatars.rig(c, 'Bran'));
    await tester.pumpWidget(app(LiveAvatar(campaign: c, name: 'Bran', size: 200, speaking: true)));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(RawImage), findsOneWidget);
    // La cara detectada queda guardada en la biblia.
    expect(avatars.config(c, 'Bran').face, isNotNull);
    expect(avatars.moodFor(c, 'Bran', '¡Maldito seas!'), 'enfado');
  });

  testWidgets('el editor guarda ánimo habitual y animación', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => avatars.rig(c, 'Bran'));
    await tester.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider.value(value: images), ChangeNotifierProvider.value(value: avatars)],
      child: MaterialApp(home: AvatarEditorScreen(campaign: c, name: 'Bran')),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Avatar de Bran'), findsOneWidget);
    await tester.tap(find.text('Avatar animado'));
    await tester.pump();
    await tester.tap(find.text('Guardar'));
    await tester.pump();
    expect(avatars.config(c, 'Bran').animated, isFalse);
  });

  testWidgets('el editor cabe en un móvil y se puede marcar la cara', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => avatars.rig(c, 'Bran'));
    await tester.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider.value(value: images), ChangeNotifierProvider.value(value: avatars)],
      child: MaterialApp(home: AvatarEditorScreen(campaign: c, name: 'Bran')),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Marcar ojos y boca'));
    await tester.pump();
    expect(find.byTooltip('Boca: arrástralo'), findsOneWidget);
    await tester.drag(find.byTooltip('Boca: arrástralo'), const Offset(0, 60));
    await tester.pump();
    await tester.tap(find.text('Guardar'));
    await tester.pump();
    expect(avatars.config(c, 'Bran').face!.source, 'manual');
  });
}
