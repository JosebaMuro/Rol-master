import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../ai/ai_engine.dart';
import '../../ai/freellmapi/freellmapi_local.dart';
import '../../ai/llama_service.dart';

/// Franja superior con el estado del motor de IA (FreeLLMAPI o el modelo
/// local: arranque, descarga, carga y errores).
class EngineBanner extends StatelessWidget {
  const EngineBanner({super.key});

  Widget _bar(Color color, String text, {bool progress = false, double? value}) => Material(
        color: color,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(text, style: const TextStyle(fontSize: 13)),
              if (progress)
                Padding(padding: const EdgeInsets.only(top: 4), child: LinearProgressIndicator(value: value)),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final ai = context.watch<AiEngine>();
    final llm = context.watch<LlamaService>();
    if (ai.freeLlmReady) {
      final fl = ai.freeLlm;
      if (ai.settings.freeLlmEmbedded && fl.state == FreeLlmApiState.starting) {
        return _bar(Colors.blueGrey.shade800, 'Arrancando FreeLLMAPI…', progress: true);
      }
      if (ai.settings.freeLlmEmbedded && fl.state == FreeLlmApiState.error) {
        return _bar(Colors.red.shade900, 'FreeLLMAPI: ${fl.lastError ?? 'error'}');
      }
      if (ai.lastError != null) {
        return _bar(
          ai.lastFellBack ? Colors.brown.shade800 : Colors.red.shade900,
          'FreeLLMAPI: ${ai.lastError}${ai.lastFellBack ? ' · ha narrado el modelo local' : ''}',
        );
      }
      // Con FreeLLMAPI listo, el modelo local solo importa si se está cargando.
      if (llm.status != EngineStatus.downloading && llm.status != EngineStatus.loading) {
        return const SizedBox.shrink();
      }
    }
    if (llm.status == EngineStatus.ready) return const SizedBox.shrink();
    final color = switch (llm.status) {
      EngineStatus.error => Colors.red.shade900,
      EngineStatus.empty => Colors.brown.shade800,
      _ => Colors.blueGrey.shade800,
    };
    return _bar(
      color,
      llm.message,
      progress: llm.status == EngineStatus.downloading || llm.status == EngineStatus.loading,
      value: llm.progress,
    );
  }
}
