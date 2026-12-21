import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../avatar/avatar_service.dart';
import '../avatar/face.dart';
import '../avatar/motion.dart';
import '../core/models.dart';
import 'widgets/image_widgets.dart';
import 'widgets/live_avatar.dart';

Future<void> openAvatarEditor(BuildContext context, Campaign campaign, String name) => Navigator.push(
  context,
  MaterialPageRoute(
    builder: (_) => AvatarEditorScreen(campaign: campaign, name: name),
  ),
);

/// Editor del avatar vivo de un personaje: dónde están sus ojos y su boca,
/// si se anima, su ánimo habitual y las palabras que le cambian el ánimo.
class AvatarEditorScreen extends StatefulWidget {
  const AvatarEditorScreen({super.key, required this.campaign, required this.name});
  final Campaign campaign;
  final String name;

  @override
  State<AvatarEditorScreen> createState() => _AvatarEditorScreenState();
}

class _AvatarEditorScreenState extends State<AvatarEditorScreen> {
  late AvatarConfig _cfg;
  FaceMarks? _face; // la que se está viendo (null = aún sin preparar)
  bool _detected = true;
  bool _editing = false;
  bool _talk = false;
  String? _try; // ánimo que se está probando
  String _kwMood = moods.keys.first;
  final _kw = TextEditingController();
  bool _busy = false;
  bool _dirty = false;

  AvatarService get _svc => context.read<AvatarService>();

  @override
  void initState() {
    super.initState();
    _cfg = context.read<AvatarService>().config(widget.campaign, widget.name);
    _face = _cfg.face;
    _kw.text = (_cfg.keywords[_kwMood] ?? const []).join(', ');
  }

  @override
  void dispose() {
    _kw.dispose();
    super.dispose();
  }

  void _save() {
    _cfg.keywords[_kwMood] = _kw.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (_face != null && (_face!.source == 'manual' || _cfg.face != null)) _cfg.face = _face;
    _svc.save(widget.campaign, widget.name, _cfg);
    setState(() => _dirty = false);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Avatar guardado')));
  }

  Future<void> _detect() async {
    setState(() => _busy = true);
    final f = await _svc.detect(widget.campaign, widget.name);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (f != null) {
        _face = f;
        _cfg.face = f;
        _detected = true;
        _dirty = true;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          f == null ? 'No se encontró una cara en el retrato. Marca los ojos y la boca a mano.' : 'Cara encontrada. Pulsa Guardar para quedártela.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AvatarService>();
    final file = _svc.sourceFile(widget.campaign, widget.name);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text('Avatar de ${widget.name}'),
        actions: [TextButton.icon(onPressed: _dirty ? _save : null, icon: const Icon(Icons.save), label: const Text('Guardar'))],
      ),
      body: file == null
          ? ListView(
              padding: const EdgeInsets.all(24),
              children: [
                const Text(
                  'Este personaje aún no tiene retrato. El avatar vivo sale de su retrato (o de su cuerpo entero): '
                  'elige una imagen o créala aquí y vuelve a abrir el editor.',
                ),
                const SizedBox(height: 16),
                CharacterImages(campaign: widget.campaign, name: widget.name, size: 160, avatarButton: false),
              ],
            )
          : LayoutBuilder(
              builder: (context, box) {
                final side = (box.maxWidth - 32).clamp(160.0, 420.0);
                final preview = _preview(side, scheme);
                final controls = _controls(scheme);
                if (box.maxWidth > 820) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(padding: const EdgeInsets.all(16), child: preview),
                      Expanded(
                        child: ListView(padding: const EdgeInsets.fromLTRB(0, 8, 16, 24), children: controls),
                      ),
                    ],
                  );
                }
                // Mientras se marcan los ojos y la boca la lista no se desplaza
                // (si no, arrastrar un círculo movería la página).
                return ListView(
                  physics: _editing ? const NeverScrollableScrollPhysics() : null,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  children: [
                    Center(child: preview),
                    const SizedBox(height: 8),
                    ...controls,
                  ],
                );
              },
            ),
    );
  }

  Widget _preview(double side, ColorScheme scheme) {
    final f = _face;
    return SizedBox(
      width: side,
      height: side,
      child: Stack(
        children: [
          LiveAvatar(
            campaign: widget.campaign,
            name: widget.name,
            size: side,
            speaking: _talk,
            mood: _try,
            face: _editing ? null : f,
            onRig: (r) {
              if (r == null || !mounted) return;
              if (_face == null) {
                setState(() {
                  _face = r.face;
                  _detected = r.detected;
                });
              }
            },
          ),
          if (_editing && f != null) ...[
            _marker(side, 'Ojo', f.lx, f.ly, Colors.lightBlueAccent, (x, y) => f.copyWith(lx: x, ly: y, source: 'manual')),
            _marker(side, 'Ojo', f.rx, f.ry, Colors.lightBlueAccent, (x, y) => f.copyWith(rx: x, ry: y, source: 'manual')),
            _marker(side, 'Boca', f.mx, f.my, Colors.pinkAccent, (x, y) => f.copyWith(mx: x, my: y, source: 'manual')),
          ],
        ],
      ),
    );
  }

  Widget _marker(double side, String label, double fx, double fy, Color color, FaceMarks Function(double, double) moved) {
    const r = 14.0;
    return Positioned(
      left: fx * side - r,
      top: fy * side - r,
      child: GestureDetector(
        onPanUpdate: (d) {
          final f = moved(((fx * side + d.delta.dx) / side).clamp(0.0, 1.0), ((fy * side + d.delta.dy) / side).clamp(0.0, 1.0));
          setState(() {
            _face = f;
            _detected = true;
            _dirty = true;
          });
        },
        child: Tooltip(
          message: '$label: arrástralo',
          child: Container(
            width: 2 * r,
            height: 2 * r,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: .35),
              border: Border.all(color: color, width: 2),
            ),
            child: Center(child: Container(width: 4, height: 4, color: Colors.white)),
          ),
        ),
      ),
    );
  }

  /// Cómo van sus caras de LivePortrait (si está elegido en Ajustes).
  Widget _livePortraitTile(FaceMarks f, ColorScheme scheme) {
    final svc = context.watch<AvatarService>();
    if (!svc.lpActive) return const SizedBox.shrink();
    final pr = svc.lpProgress(widget.campaign, widget.name, f);
    final Widget icon;
    final String title;
    Widget? subtitle;
    Widget? trailing;
    if (pr?.error != null) {
      icon = const Icon(Icons.error_outline, color: Colors.orange);
      title = 'LivePortrait no pudo preparar sus caras: se ve el clásico';
      subtitle = Text(pr!.error!, maxLines: 3, overflow: TextOverflow.ellipsis);
      trailing = TextButton(onPressed: () => svc.lpRetry(widget.campaign, widget.name, f), child: const Text('Reintentar'));
    } else if (pr != null && pr.finished) {
      icon = const Icon(Icons.auto_awesome, color: Colors.green);
      title = 'Animado con LivePortrait (IA local)';
      subtitle = Text('${pr.total} caras preparadas.');
    } else {
      icon = Icon(Icons.auto_awesome, color: scheme.primary);
      title = pr == null ? 'LivePortrait: sin preparar' : 'LivePortrait: preparando sus caras (${pr.done} de ${pr.total})…';
      subtitle = pr == null
          ? const Text('Se prepara solo la primera vez que habla; mientras, se ve el clásico.')
          : LinearProgressIndicator(value: pr.total == 0 ? null : pr.done / pr.total);
      if (pr == null) {
        trailing = FilledButton.tonal(
          onPressed: () => unawaited(svc.lpAtlas(widget.campaign, widget.name, f)),
          child: const Text('Preparar ya'),
        );
      }
    }
    return ListTile(leading: icon, title: Text(title), subtitle: subtitle, trailing: trailing);
  }

  List<Widget> _controls(ColorScheme scheme) {
    final f = _face;
    final status = f == null
        ? 'Preparando el avatar…'
        : f.source == 'manual'
        ? 'Ojos y boca marcados a mano.'
        : _detected && f.source != 'supuesta'
        ? 'Cara encontrada en el retrato.'
        : 'No se encontró la cara: se usa la de un retrato centrado. Márcala a mano para que parpadee y hable bien.';
    return [
      ListTile(
        leading: Icon(f == null ? Icons.hourglass_top : Icons.face, color: scheme.primary),
        title: Text(status),
        subtitle: const Text('Sale de su retrato, sin IA y sin Internet: parpadea, mueve los labios con su voz y respira con el fondo quieto.'),
      ),
      if (f != null && !_dirty) _livePortraitTile(f, scheme),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.tonalIcon(
            onPressed: _busy ? null : _detect,
            icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.center_focus_strong),
            label: const Text('Buscar la cara'),
          ),
          FilterChip(
            avatar: const Icon(Icons.edit_location_alt, size: 18),
            label: const Text('Marcar ojos y boca'),
            selected: _editing,
            onSelected: f == null ? null : (v) => setState(() => _editing = v),
          ),
          OutlinedButton.icon(onPressed: () => openAvatarImages(context), icon: const Icon(Icons.image), label: const Text('Cambiar retrato')),
        ],
      ),
      if (_editing)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'Arrastra los círculos azules al centro de cada ojo y el rosa a la línea entre los labios. '
            'Mientras marcas, el avatar se queda quieto; al terminar, quita «Marcar» para verlo con las marcas nuevas.',
          ),
        ),
      const Divider(height: 32),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Avatar animado'),
        subtitle: const Text('Si lo quitas, en la partida se ve su retrato quieto.'),
        value: _cfg.animated,
        onChanged: (v) => setState(() {
          _cfg.animated = v;
          _dirty = true;
        }),
      ),
      const SizedBox(height: 8),
      Text('Probar', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 6),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          FilterChip(
            avatar: const Icon(Icons.record_voice_over, size: 18),
            label: const Text('Hablar'),
            selected: _talk,
            onSelected: (v) => setState(() => _talk = v),
          ),
          ChoiceChip(label: const Text('Sin ánimo'), selected: _try == null, onSelected: (_) => setState(() => _try = null)),
          for (final e in moods.entries)
            ChoiceChip(label: Text('${e.value.emoji} ${e.value.label}'), selected: _try == e.key, onSelected: (_) => setState(() => _try = e.key)),
        ],
      ),
      const Divider(height: 32),
      DropdownButtonFormField<String?>(
        isExpanded: true,
        initialValue: _cfg.mood,
        decoration: const InputDecoration(labelText: 'Ánimo habitual', helperText: 'Cómo está cuando lo que dice no indica otro ánimo.'),
        items: [
          const DropdownMenuItem(value: null, child: Text('Ninguno (tranquilo)')),
          for (final e in moods.entries) DropdownMenuItem(value: e.key, child: Text('${e.value.emoji} ${e.value.label}')),
        ],
        onChanged: (v) => setState(() {
          _cfg.mood = v;
          _dirty = true;
        }),
      ),
      const SizedBox(height: 16),
      Text('Palabras que le cambian el ánimo', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 4),
      const Text('Además de las de serie. Si lo que dice el personaje contiene una de estas palabras, pone esa cara.'),
      const SizedBox(height: 8),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 190,
            child: DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _kwMood,
              items: [
                for (final e in moods.entries)
                  DropdownMenuItem(
                    value: e.key,
                    child: Text('${e.value.emoji} ${e.value.label}', overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) {
                if (v == null) return;
                _cfg.keywords[_kwMood] = _kw.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
                setState(() {
                  _kwMood = v;
                  _kw.text = (_cfg.keywords[v] ?? const []).join(', ');
                });
              },
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: _kw,
              decoration: InputDecoration(hintText: 'por ejemplo: ${moods[_kwMood]!.keywords.take(3).join(', ')}'),
              onChanged: (_) => setState(() => _dirty = true),
            ),
          ),
        ],
      ),
    ];
  }

  Future<void> openAvatarImages(BuildContext context) async {
    String stamp() {
      final f = _svc.sourceFile(widget.campaign, widget.name);
      return f == null ? '' : '${f.path}|${f.statSync().modified}';
    }

    final before = stamp();
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Imágenes de ${widget.name}'),
        content: CharacterImages(campaign: widget.campaign, name: widget.name, size: 160, avatarButton: false),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cerrar'))],
      ),
    );
    if (!mounted || stamp() == before) return;
    // Retrato nuevo: la cara se vuelve a buscar.
    setState(() {
      _face = null;
      _cfg.face = null;
      _dirty = true;
    });
    unawaited(_detect());
  }
}
