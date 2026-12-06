import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../core/models.dart';

/// Libro de la campaña: la historia contada como novela, un capítulo por acto.

/// Tras crear una campaña escribe su libro. Un fallo aquí nunca impide usar
/// la campaña: se puede volver a escribir desde su menú.
Future<void> writeBookForNewCampaign(AppServices s, Campaign c, {void Function(String step)? onStep}) async {
  try {
    await s.campaignBuilder().writeBook(c, onStep: onStep);
  } catch (e) {
    debugPrint('No se pudo escribir el libro de la campaña: $e');
  }
}

/// Escribe (o reescribe) el libro de una campaña ya creada, con un diálogo de progreso.
Future<bool> writeCampaignBook(BuildContext context, AppServices s, Campaign c) async {
  final messenger = ScaffoldMessenger.of(context);
  final nav = Navigator.of(context, rootNavigator: true);
  final step = ValueNotifier('Escribiendo el libro de la campaña…');
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 20),
          Expanded(child: ValueListenableBuilder<String>(valueListenable: step, builder: (_, v, _) => Text(v))),
        ]),
      ),
    ),
  );
  try {
    await s.campaignBuilder().writeBook(c, onStep: (v) => step.value = v);
    nav.pop();
    messenger.showSnackBar(const SnackBar(content: Text('Libro de la campaña escrito')));
    return true;
  } catch (e) {
    nav.pop();
    messenger.showSnackBar(SnackBar(content: Text('No se pudo escribir el libro: $e')));
    return false;
  }
}

/// Pantalla de lectura de un capítulo.
class BookChapterScreen extends StatelessWidget {
  const BookChapterScreen({super.key, required this.title, required this.text});
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final blocks = <Widget>[];
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#')) {
        blocks.add(Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 6),
          child: Text(line.replaceFirst(RegExp(r'^#+\s*'), ''), style: t.titleMedium),
        ));
      } else if (line.toLowerCase().startsWith('guía del máster')) {
        blocks.add(Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(line, style: t.bodyMedium),
        ));
      } else {
        blocks.add(Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(line, style: t.bodyLarge?.copyWith(height: 1.5)),
        ));
      }
    }
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 32), children: blocks),
    );
  }
}
