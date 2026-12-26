import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/settings.dart';

/// Botón de la barra superior de los menús para silenciar o volver a poner
/// el hilo musical. Usa el mismo ajuste que «Hilo musical en los menús».
class ThemeMuteButton extends StatelessWidget {
  const ThemeMuteButton({super.key});

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppSettings>();
    final on = st.themeMusic;
    return IconButton(
      tooltip: on ? 'Silenciar la música de los menús' : 'Poner la música de los menús',
      icon: Icon(on ? Icons.volume_up : Icons.volume_off),
      onPressed: () => st.themeMusic = !on,
    );
  }
}
