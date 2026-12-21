import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../avatar/avatar_service.dart';
import '../../avatar/liveportrait.dart';
import '../../core/settings.dart';

/// Ajustes del motor de los avatares vivos: el clásico (sin IA) o
/// LivePortrait en local, con la descarga de sus modelos.
class LivePortraitSettings extends StatelessWidget {
  const LivePortraitSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppSettings>();
    final avatars = context.watch<AvatarService>();
    final lp = avatars.lp;
    if (lp == null) return const SizedBox.shrink();
    final ready = lp.modelsReady;
    final useLp = st.avatarEngine == 'liveportrait';
    final mb = (lpModelBytes / 1e6).round();
    final mobile = Platform.isAndroid || Platform.isIOS;
    return ExpansionTile(
      leading: const Icon(Icons.auto_awesome),
      title: const Text('Avatares con IA (LivePortrait)'),
      subtitle: Text(useLp && ready
          ? 'Activado'
          : useLp
              ? 'Elegido, pero faltan los modelos: se usa el clásico'
              : 'Apagado: se usa el avatar clásico'),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            'LivePortrait anima el retrato con una red neuronal en este equipo, sin Internet: la boca, los ojos y la expresión '
            'se mueven de forma mucho más natural. La primera vez que aparece cada personaje se preparan sus caras '
            '(en un PC, de medio minuto a unos minutos; en el móvil bastante más) y se guardan; mientras tanto se ve el '
            'avatar clásico, que sigue siendo la alternativa si algo falla.',
          ),
        ),
        RadioGroup<String>(
          groupValue: useLp ? 'liveportrait' : 'clasico',
          onChanged: (v) => st.avatarEngine = v ?? 'clasico',
          child: const Column(children: [
            RadioListTile(value: 'clasico', title: Text('Clásico'), subtitle: Text('El de 9000 tokens: sin IA, instantáneo')),
            RadioListTile(value: 'liveportrait', title: Text('LivePortrait (IA local)'), subtitle: Text('Más realista; necesita los modelos')),
          ]),
        ),
        ListTile(
          leading: Icon(ready ? Icons.check_circle : Icons.download, color: ready ? Colors.green : null),
          title: Text(ready ? 'Modelos instalados ($mb MB)' : 'Modelos de LivePortrait ($mb MB)'),
          subtitle: lp.downloading != null
              ? LinearProgressIndicator(value: lp.downloading)
              : Text(lp.downloadError != null
                  ? 'No se pudo descargar: ${lp.downloadError}'
                  : ready
                      ? 'En la carpeta de datos, modelos/liveportrait'
                      : 'Se descargan una vez (desde Hugging Face). No van dentro de la app para no hacerla más pesada.'),
          trailing: lp.downloading != null
              ? null
              : ready
                  ? IconButton(
                      tooltip: 'Borrar los modelos',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('¿Borrar los modelos de LivePortrait?'),
                            content: const Text('Se vuelve al avatar clásico. Las caras ya preparadas se conservan.'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
                              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Borrar')),
                            ],
                          ),
                        );
                        if (ok == true) lp.deleteModels();
                      },
                    )
                  : FilledButton.tonal(
                      onPressed: () async {
                        await lp.download();
                        if (lp.modelsReady) st.avatarEngine = 'liveportrait';
                      },
                      child: const Text('Descargar'),
                    ),
        ),
        SwitchListTile(
          title: const Text('Caras de cada estado de ánimo'),
          subtitle: Text('Alegría, enfado, miedo, tristeza… (${lpPlan().length} caras por personaje en vez de '
              '${lpPlan(moods: false).length}). ${mobile ? 'En el móvil tarda bastante: mejor dejarlo apagado.' : 'Tarda unas diez veces más en prepararse.'}'),
          value: st.lpMoods,
          onChanged: (v) => st.lpMoods = v,
        ),
        Builder(builder: (context) {
          final bytes = lp.atlasBytes();
          return ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('Caras preparadas'),
            subtitle: Text(bytes == 0 ? 'Ninguna todavía' : '${(bytes / 1e6).toStringAsFixed(1)} MB en avatares_ia (se rehacen solas si se borran)'),
            trailing: bytes == 0 ? null : TextButton(onPressed: lp.clearAtlases, child: const Text('Borrar')),
          );
        }),
      ],
    );
  }
}
