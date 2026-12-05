import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../app_services.dart';
import '../core/models.dart';

/// PDF ilustrado de una campaña: se crea al generarla y se puede rehacer,
/// abrir y guardar donde se quiera desde el menú de la campaña.

/// Tras crear una campaña: prepara escenas, imágenes de arquetipo y mapas y
/// crea el PDF. Devuelve la ruta (null si está desactivado o falla; un fallo
/// aquí nunca impide usar la campaña).
Future<String?> createPdfForNewCampaign(AppServices s, Campaign c, {void Function(String step)? onStep}) async {
  if (!s.settings.campaignPdf) return null;
  try {
    onStep?.call('Preparando las imágenes y los mapas del PDF…');
    await s.pdf.prepareNewCampaign(c, assignBase: () => s.images.assignBaseImages(c, s.base), onStep: onStep);
    onStep?.call('Maquetando el PDF con la historia y los personajes…');
    return await s.pdf.export(c);
  } catch (e) {
    debugPrint('No se pudo crear el PDF de la campaña: $e');
    return null;
  }
}

/// Aviso de «PDF creado» con un botón para abrirlo o guardarlo.
void showPdfReady(ScaffoldMessengerState messenger, String path) {
  messenger.showSnackBar(SnackBar(
    duration: const Duration(seconds: 8),
    content: Text('PDF de la campaña creado: ${p.basename(path)}'),
    action: SnackBarAction(
      label: Platform.isAndroid ? 'Guardar' : 'Abrir',
      onPressed: () => Platform.isAndroid ? _saveCopy(path, messenger) : _open(path, messenger),
    ),
  ));
}

/// Rehace el PDF con lo que tenga ahora la campaña y ofrece abrirlo o
/// guardarlo en otra carpeta.
Future<void> exportCampaignPdf(BuildContext context, AppServices s, Campaign c) async {
  final messenger = ScaffoldMessenger.of(context);
  final nav = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          CircularProgressIndicator(),
          SizedBox(width: 20),
          Expanded(child: Text('Maquetando el PDF con la historia, las imágenes y los personajes…')),
        ]),
      ),
    ),
  );
  String path;
  try {
    path = await s.pdf.export(c);
  } catch (e) {
    nav.pop();
    messenger.showSnackBar(SnackBar(content: Text('No se pudo crear el PDF: $e')));
    return;
  }
  nav.pop();
  if (!context.mounted) return;
  final size = await File(path).length();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('PDF de la campaña'),
      content: Text('Historia, actos, personajes con su retrato y cuerpo entero, lugares, mapas y crónica.\n\n'
          '${(size / (1024 * 1024)).toStringAsFixed(1)} MB en:\n$path'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cerrar')),
        TextButton(
          onPressed: () {
            Navigator.pop(ctx);
            _saveCopy(path, messenger);
          },
          child: const Text('Guardar copia…'),
        ),
        if (!Platform.isAndroid)
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              _open(path, messenger);
            },
            child: const Text('Abrir'),
          ),
      ],
    ),
  );
}

Future<void> _open(String path, ScaffoldMessengerState messenger) async {
  try {
    if (await launchUrl(Uri.file(path))) return;
  } catch (_) {}
  messenger.showSnackBar(SnackBar(content: Text('No se pudo abrir. Está en $path')));
}

Future<void> _saveCopy(String path, ScaffoldMessengerState messenger) async {
  final name = p.basename(path);
  try {
    String? dest;
    if (Platform.isAndroid) {
      final uri = await FilePicker.saveFile(fileName: name, bytes: await File(path).readAsBytes(), dialogTitle: 'Guardar PDF');
      dest = uri?.toString();
    } else {
      final uri = await FilePicker.saveFile(fileName: name, bytes: Uint8List(0), dialogTitle: 'Guardar PDF');
      if (uri != null && uri.scheme == 'file') {
        dest = uri.toFilePath();
        if (!p.equals(dest, path)) await File(path).copy(dest);
      }
    }
    if (dest != null) messenger.showSnackBar(SnackBar(content: Text('PDF guardado en $dest')));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('No se pudo guardar: $e')));
  }
}
