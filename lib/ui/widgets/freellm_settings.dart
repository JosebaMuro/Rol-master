import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ai/ai_engine.dart';
import '../../ai/freellmapi/freellmapi_local.dart';
import '../../ai/freellmapi/remote_llm.dart';
import '../../ai/llm.dart';

/// Ajustes del proveedor de IA: FreeLLMAPI (predeterminado; el integrado o
/// uno externo) o el modelo local. Igual que en Herrero.
class FreeLlmSettings extends StatefulWidget {
  const FreeLlmSettings({super.key});

  @override
  State<FreeLlmSettings> createState() => _FreeLlmSettingsState();
}

class _FreeLlmSettingsState extends State<FreeLlmSettings> {
  final _url = TextEditingController();
  final _key = TextEditingController();
  final _model = TextEditingController();
  bool _showKey = false, _testing = false, _testOk = false;
  String? _test;
  List<String> _models = const [];

  @override
  void initState() {
    super.initState();
    final st = context.read<AiEngine>().settings;
    _url.text = st.freeLlmUrl;
    _key.text = st.freeLlmKey;
    _model.text = st.freeLlmModel;
  }

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  void _save(AiEngine ai) {
    final st = ai.settings;
    if (st.freeLlmUrl != _url.text.trim()) st.freeLlmUrl = _url.text.trim();
    if (st.freeLlmKey != _key.text.trim()) st.freeLlmKey = _key.text.trim();
    final m = _model.text.trim().isEmpty ? 'auto' : _model.text.trim();
    if (st.freeLlmModel != m) st.freeLlmModel = m;
  }

  void _preset(AiEngine ai, String url) {
    _url.text = url;
    _models = const [];
    _test = null;
    _save(ai);
  }

  Future<void> _probe(AiEngine ai) async {
    _save(ai);
    setState(() {
      _testing = true;
      _test = null;
    });
    try {
      final sw = Stopwatch()..start();
      final e = await ai.endpoint();
      final models = await listRemoteModels(e);
      final buf = StringBuffer();
      await for (final c in remoteChat(
        RemoteEndpoint(baseUrl: e.baseUrl, apiKey: e.apiKey, model: e.model, timeoutS: 45),
        const [LlmMessage.user('Di «hola» en una palabra.')],
        maxTokens: 20,
        onRoute: (via) => ai.lastRoute = via,
      )) {
        buf.write(c.text);
      }
      _models = models;
      _testOk = true;
      _test = 'Conectado${ai.lastRoute.isEmpty ? '' : ' (${ai.lastRoute})'}, '
          '${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1).replaceAll('.', ',')} s. '
          '${models.length - 1} modelos disponibles.';
    } catch (e) {
      _testOk = false;
      _test = '$e'.replaceFirst('Exception: ', '');
    }
    if (mounted) setState(() => _testing = false);
  }

  String _stateText(AiEngine ai) => switch (ai.freeLlm.state) {
        FreeLlmApiState.running => 'En marcha en ${ai.freeLlm.dashboardUrl}',
        FreeLlmApiState.starting => 'Arrancando…',
        FreeLlmApiState.error => 'Error: ${ai.freeLlm.lastError ?? ''}',
        FreeLlmApiState.absent => 'Este paquete no trae FreeLLMAPI',
        FreeLlmApiState.stopped => 'Parado (arranca solo al usarlo)',
      };

  List<Widget> _embedded(AiEngine ai, TextTheme t, ColorScheme cs) {
    final fl = ai.freeLlm;
    if (!ai.bundled) {
      return [
        Text(
          Platform.isIOS
              ? 'En iPhone no se pueden arrancar servidores dentro de una app: usa un FreeLLMAPI externo (el de tu PC).'
              : 'Este paquete no trae FreeLLMAPI. Instala la versión compilada en GitHub Actions o usa un FreeLLMAPI externo.',
          style: t.bodySmall?.copyWith(color: cs.error),
        ),
      ];
    }
    return [
      Text(
        'La app trae FreeLLMAPI ${ai.bundledVersion.isEmpty ? '' : '${ai.bundledVersion} '}y lo arranca en este equipo '
        '(solo escucha en 127.0.0.1). Sin claves ya usa los proveedores gratis que no las piden; para más modelos, '
        'abre el panel y añade tus claves en Keys. La URL y la clave se ponen solas.',
        style: t.bodySmall,
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          switch (fl.state) {
            FreeLlmApiState.running => Icons.check_circle,
            FreeLlmApiState.error => Icons.error_outline,
            _ => Icons.pause_circle_outline,
          },
          color: switch (fl.state) {
            FreeLlmApiState.running => Colors.green,
            FreeLlmApiState.error => cs.error,
            _ => cs.onSurfaceVariant,
          },
        ),
        title: Text(_stateText(ai), style: t.bodyMedium),
      ),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (fl.state == FreeLlmApiState.running)
          OutlinedButton.icon(onPressed: () => fl.stop(), icon: const Icon(Icons.stop), label: const Text('Parar'))
        else
          OutlinedButton.icon(
            onPressed: fl.state == FreeLlmApiState.starting
                ? null
                : () async {
                    try {
                      await fl.endpoint();
                    } catch (_) {}
                  },
            icon: const Icon(Icons.play_arrow),
            label: const Text('Arrancar'),
          ),
        OutlinedButton.icon(
          onPressed: fl.state != FreeLlmApiState.running
              ? null
              : () => launchUrl(Uri.parse(fl.dashboardUrl!), mode: LaunchMode.externalApplication),
          icon: const Icon(Icons.dashboard_customize_outlined),
          label: const Text('Abrir panel (claves de proveedores)'),
        ),
      ]),
      const SizedBox(height: 8),
    ];
  }

  List<Widget> _external(AiEngine ai) => [
        Wrap(spacing: 8, runSpacing: 4, children: [
          ActionChip(label: const Text('FreeLLMAPI Docker (:3001)'), onPressed: () => _preset(ai, freeLlmApiDocker)),
          ActionChip(
              label: const Text('FreeLLMAPI escritorio (:31415)'), onPressed: () => _preset(ai, freeLlmApiDesktop)),
        ]),
        const SizedBox(height: 8),
        TextField(
          controller: _url,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'URL base',
            hintText: 'http://localhost:3001/v1',
            helperText: 'Desde el móvil, la IP del PC (p. ej. http://192.168.1.20:3001/v1)',
          ),
          onSubmitted: (_) => _save(ai),
          onTapOutside: (_) => _save(ai),
        ),
        TextField(
          controller: _key,
          obscureText: !_showKey,
          decoration: InputDecoration(
            labelText: 'Clave (opcional)',
            hintText: 'freellmapi-…',
            helperText: 'La clave unificada de la página Keys de FreeLLMAPI',
            suffixIcon: IconButton(
              tooltip: _showKey ? 'Ocultar' : 'Mostrar',
              icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _showKey = !_showKey),
            ),
          ),
          onSubmitted: (_) => _save(ai),
          onTapOutside: (_) => _save(ai),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final ai = context.watch<AiEngine>();
    final st = ai.settings;
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final free = ai.usesFreeLlm;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            'Quién narra y razona. Por defecto FreeLLMAPI, que reúne los planes gratuitos de muchos proveedores tras '
            'un único endpoint compatible con OpenAI. El modelo local sigue disponible como alternativa y para '
            'la memoria semántica (RAG) y las imágenes.',
            style: t.bodySmall,
          ),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'freellmapi', icon: Icon(Icons.cloud_outlined), label: Text('FreeLLMAPI')),
              ButtonSegment(value: 'local', icon: Icon(Icons.memory), label: Text('Modelo local')),
            ],
            selected: {free ? 'freellmapi' : 'local'},
            onSelectionChanged: (v) {
              st.llmProvider = v.first;
              if (v.first != 'local') ai.init();
            },
          ),
          if (free) ...[
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, icon: Icon(Icons.inventory_2_outlined), label: Text('Integrado')),
                ButtonSegment(value: false, icon: Icon(Icons.link), label: Text('Externo (URL)')),
              ],
              selected: {st.freeLlmEmbedded},
              onSelectionChanged: (v) {
                _models = const [];
                _test = null;
                st.freeLlmEmbedded = v.first;
                if (v.first) ai.init();
              },
            ),
            const SizedBox(height: 8),
            if (st.freeLlmEmbedded) ..._embedded(ai, t, cs) else ..._external(ai),
            TextField(
              controller: _model,
              decoration: InputDecoration(
                labelText: 'Modelo',
                helperText: 'auto deja elegir a FreeLLMAPI (o auto:fast, auto:smart, un id)',
                suffixIcon: _models.length > 1
                    ? PopupMenuButton<String>(
                        tooltip: 'Elegir de la lista de FreeLLMAPI',
                        icon: const Icon(Icons.arrow_drop_down_circle_outlined),
                        itemBuilder: (_) => [for (final m in _models) PopupMenuItem(value: m, child: Text(m))],
                        onSelected: (m) {
                          _model.text = m;
                          _save(ai);
                        },
                      )
                    : null,
              ),
              onSubmitted: (_) => _save(ai),
              onTapOutside: (_) => _save(ai),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Si falla, usar el modelo local'),
              subtitle: const Text('Sin conexión o sin cuota, narra el modelo local cargado (si lo hay)'),
              value: st.freeLlmFallbackLocal,
              onChanged: (v) => st.freeLlmFallbackLocal = v,
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              FilledButton.icon(
                onPressed: _testing || !ai.freeLlmReady ? null : () => _probe(ai),
                icon: _testing
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.wifi_tethering),
                label: const Text('Probar conexión'),
              ),
              TextButton.icon(
                onPressed: () => launchUrl(Uri.parse(freeLlmApiRepo), mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('FreeLLMAPI en GitHub'),
              ),
            ]),
            if (_test != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(_testOk ? Icons.check_circle : Icons.error_outline,
                      size: 18, color: _testOk ? Colors.green : cs.error),
                  const SizedBox(width: 6),
                  Expanded(child: Text(_test!, style: t.bodySmall)),
                ]),
              ),
            if (!st.freeLlmEmbedded)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Cómo ponerlo en marcha: instala FreeLLMAPI (app de escritorio o Docker), añade en Keys las claves '
                  'gratis de los proveedores y copia aquí la clave unificada. La partida sale de tu equipo hacia esos '
                  'proveedores; si prefieres que nada salga, elige «Modelo local».',
                  style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
          ],
        ]),
      ),
    );
  }
}
