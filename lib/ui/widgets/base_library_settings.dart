import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app_services.dart';
import '../../core/base_library.dart';
import '../../core/settings.dart';

/// Ajustes › Biblioteca base: retratos de arquetipo para los PNJ, volver a
/// poner los fondos y la música de serie, y los créditos y licencias.
class BaseLibrarySection extends StatelessWidget {
  const BaseLibrarySection({super.key});

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppSettings>();
    final s = context.read<AppServices>();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: Text('La app trae de serie un fondo para cada tipo de escena, retrato y cuerpo entero de '
            '${BaseLibrary.archetypes.length} tipos de personaje (en versión de hombre y de mujer) y dos pistas de música para cada '
            'situación. Lo que pongas tú o genere la IA siempre tiene prioridad.'),
      ),
      SwitchListTile(
        title: const Text('Imagen de arquetipo para los PNJ'),
        subtitle: const Text('Un PNJ sin imagen recibe la de su tipo (posadera, guardia, orco…) hasta que generes o elijas otra'),
        value: st.baseNpcImages,
        onChanged: (v) => st.baseNpcImages = v,
      ),
      SwitchListTile(
        title: const Text('PDF ilustrado de cada campaña'),
        subtitle: const Text('Al crear una campaña se crea también un PDF con la historia, las escenas, los mapas y las fichas '
            'de los personajes; se rehace solo al terminar de dibujar imágenes. Está en la carpeta «exportaciones».'),
        value: st.campaignPdf,
        onChanged: (v) => st.campaignPdf = v,
      ),
      ListTile(
        leading: const Icon(Icons.restore),
        title: const Text('Volver a poner los fondos y la música de serie'),
        subtitle: const Text('Sustituye los fondos de escena por los de serie y repone las pistas que hayas quitado'),
        onTap: () async {
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Biblioteca base'),
              content: const Text('Los fondos que hayas elegido para cada tipo de escena se cambiarán por los de serie. '
                  'Tu música no se toca. ¿Seguir?'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Poner')),
              ],
            ),
          );
          if (ok != true) return;
          final n = await s.base.install(force: true);
          s.music.changed();
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Biblioteca base: $n recursos puestos')));
          }
        },
      ),
      ListTile(
        leading: const Icon(Icons.copyright),
        title: const Text('Créditos y licencias'),
        onTap: () => showBaseLibraryCredits(context),
      ),
    ]);
  }
}

Future<void> showBaseLibraryCredits(BuildContext context) async {
  final tracks = await context.read<AppServices>().base.tracks();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Créditos de la biblioteca base'),
      content: SizedBox(
        width: 520,
        child: ListView(shrinkWrap: true, children: [
          const Text('Imágenes', style: TextStyle(fontWeight: FontWeight.bold)),
          const Text('Fondos de escena, retratos y figuras de cuerpo entero dibujados para esta app con el modelo '
              'Z-Image Turbo (Tongyi-MAI, licencia Apache 2.0) y stable-diffusion.cpp. Se pueden usar libremente.'),
          const SizedBox(height: 12),
          const Text('Música', style: TextStyle(fontWeight: FontWeight.bold)),
          const Text('Todas las pistas son de Kevin MacLeod (incompetech.com), con licencia Creative Commons '
              'Atribución 4.0 (creativecommons.org/licenses/by/4.0/).'),
          const SizedBox(height: 4),
          for (final t in tracks) Text('• «${t.title}» — ${t.author} (${t.license}) · ${t.situation}'),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cerrar'))],
    ),
  );
}
