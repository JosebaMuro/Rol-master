import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../avatar/avatar_service.dart';
import '../../avatar/body.dart';
import '../../avatar/face.dart';
import '../../avatar/liveportrait.dart';
import '../../avatar/motion.dart';
import '../../core/models.dart';
import 'image_widgets.dart';

/// Avatar vivo de un personaje: su retrato parpadea, mueve los labios cuando
/// habla (siguiendo el volumen de su voz si [level] lo da) y respira, con el
/// fondo quieto. Con [mood] cambia la expresión y el cuerpo. Mientras se
/// prepara (o si no tiene retrato) se ve el retrato quieto.
class LiveAvatar extends StatefulWidget {
  const LiveAvatar({
    super.key,
    required this.campaign,
    required this.name,
    this.size = 160,
    this.speaking = false,
    this.level,
    this.mood,
    this.face,
    this.circle = false,
    this.onRig,
  });

  final Campaign campaign;
  final String name;
  final double size;

  /// Si está hablando ahora.
  final bool speaking;

  /// Apertura de la boca según el audio (0–1); null = simular sílabas.
  final double? Function()? level;

  /// Estado de ánimo (ver motion.dart) o null.
  final String? mood;

  /// Marcas de la cara para probar (el editor); null = las guardadas.
  final FaceMarks? face;
  final bool circle;

  /// Avisa cuando el avatar está listo (el editor enseña la cara usada).
  final void Function(AvatarRig? rig)? onRig;

  @override
  State<LiveAvatar> createState() => _LiveAvatarState();
}

class _LiveAvatarState extends State<LiveAvatar> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  AvatarRig? _rig;
  Rgba? _faceBuf, _out;
  ui.Image? _image;
  bool _decoding = false;
  Duration _last = Duration.zero;
  final Blinker _blinker = Blinker();
  double _level = 0;
  String? _shownMood;
  double _moodStart = 0;
  int _loadId = 0;
  bool _animated = true;

  /// Fotogramas de LivePortrait (si está elegido y ya preparados).
  LpAtlas? _lp;
  Object? _lpKey;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(LiveAvatar old) {
    super.didUpdateWidget(old);
    if (old.name != widget.name || old.campaign.id != widget.campaign.id || old.face != widget.face) _load();
  }

  void _load() {
    final id = ++_loadId;
    final svc = context.read<AvatarService>();
    _animated = svc.config(widget.campaign, widget.name).animated || widget.face != null;
    unawaited(svc.rig(widget.campaign, widget.name, face: widget.face).then((r) {
      if (!mounted || id != _loadId) return;
      setState(() {
        _rig = r;
        _lp = null;
        _lpKey = null;
        _faceBuf = r == null ? null : Rgba(r.base.n);
        _out = r == null ? null : Rgba(r.base.n);
      });
      widget.onRig?.call(r);
      if (r != null && _animated && !_ticker.isActive) _ticker.start();
      if (r == null && _ticker.isActive) _ticker.stop();
    }));
  }

  void _tick(Duration elapsed) {
    // Unos 25 fotogramas por segundo bastan y ahorran batería.
    if (elapsed - _last < const Duration(milliseconds: 40) || _decoding) return;
    _last = elapsed;
    final rig = _rig, buf = _faceBuf, out = _out;
    if (rig == null || buf == null || out == null) return;
    final t = elapsed.inMicroseconds / 1e6;
    if (widget.mood != _shownMood) {
      _shownMood = widget.mood;
      _moodStart = t;
    }
    const dur = 4.0;
    final mt = (t - _moodStart) % dur;
    var open = _blinker.openAt(t);
    var mouth = 0.0;
    if (widget.mood != null) {
      final e = moodExpression(widget.mood, mt, dur);
      open = math.min(open, e.open);
      mouth = e.mouth;
    }
    // Labios: el volumen de la voz (sube rápido y baja algo más despacio).
    var lv = 0.0;
    if (widget.speaking) lv = widget.level?.call() ?? talkAt(t, .7);
    _level += (lv - _level) * (lv > _level ? .55 : .25);
    final talk = _level * .85;
    final lp = _lp;
    if (lp != null) {
      // LivePortrait: la cara del ánimo ya viene en el fotograma; la boca
      // sigue a la voz y los ojos parpadean encima.
      lp.compose(buf, widget.mood, talk, open);
    } else {
      mouth = math.max(mouth, talk);
      faceFrame(buf, rig.base, rig.face, open, mouth);
    }
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      out.pix.setAll(0, buf.pix);
    } else {
      final b = moodBody(widget.mood, mt, dur);
      // La cabeza acompaña al habla.
      rig.body.warp(
          out,
          buf,
          BodyPose(
            breath: b.breath,
            sway: b.sway,
            tilt: b.tilt + .015 * talk * math.sin(2.3 * t),
            nod: b.nod + .25 * talk * math.sin(5 * t),
          ));
    }
    _decoding = true;
    ui.decodeImageFromPixels(out.pix, out.n, out.n, ui.PixelFormat.rgba8888, (im) {
      _decoding = false;
      if (!mounted) {
        im.dispose();
        return;
      }
      final old = _image;
      setState(() => _image = im);
      old?.dispose();
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _image?.dispose();
    super.dispose();
  }

  /// Pide (o vuelve a pedir, según avanza su preparación) los fotogramas de
  /// LivePortrait.
  void _syncLivePortrait(AvatarService svc) {
    final rig = _rig;
    // En el editor, con marcas sin guardar, se ve el clásico.
    final trying = widget.face != null && '${widget.face!.toJson()}' != '${svc.config(widget.campaign, widget.name).face?.toJson()}';
    if (rig == null || !_animated || trying || !svc.lpActive) {
      if (_lp != null) _lp = null;
      _lpKey = null;
      return;
    }
    final key = '${rig.face.toJson()}|${svc.lpProgress(widget.campaign, widget.name, rig.face)?.done}|${svc.settings?.lpMoods}';
    if (key == _lpKey) return;
    _lpKey = key;
    final id = _loadId;
    unawaited(svc.lpAtlas(widget.campaign, widget.name, rig.face).then((a) {
      if (!mounted || id != _loadId || a == null) return;
      setState(() => _lp = a);
    }));
  }

  @override
  Widget build(BuildContext context) {
    _syncLivePortrait(context.watch<AvatarService>());
    final s = widget.size;
    final Widget child;
    if (_image != null) {
      child = RawImage(image: _image, width: s, height: s, fit: BoxFit.cover, filterQuality: FilterQuality.medium);
    } else if (_rig != null) {
      child = Image.memory(_staticPng(_rig!), width: s, height: s, fit: BoxFit.cover, gaplessPlayback: true);
    } else {
      final file = context.read<AvatarService>().sourceFile(widget.campaign, widget.name);
      child = file != null
          ? Image.file(file, width: s, height: s, fit: BoxFit.cover, alignment: const Alignment(0, -0.6))
          : SizedBox(width: s, height: s, child: FittedBox(child: PortraitAvatar(campaignId: widget.campaign.id!, name: widget.name)));
    }
    return widget.circle ? ClipOval(child: child) : ClipRRect(borderRadius: BorderRadius.circular(12), child: child);
  }

  // El retrato recortado, para el primer instante (antes del primer fotograma).
  final Map<AvatarRig, Uint8List> _pngCache = {};
  Uint8List _staticPng(AvatarRig r) => _pngCache.putIfAbsent(r, () => _encodeBmp(r.base));
}

/// BMP de 32 bits (rápido de crear, lo lee Image.memory).
Uint8List _encodeBmp(Rgba r) {
  final n = r.n;
  final size = 54 + n * n * 4;
  final b = ByteData(size);
  b.setUint8(0, 0x42);
  b.setUint8(1, 0x4D);
  b.setUint32(2, size, Endian.little);
  b.setUint32(10, 54, Endian.little);
  b.setUint32(14, 40, Endian.little);
  b.setInt32(18, n, Endian.little);
  b.setInt32(22, -n, Endian.little); // de arriba abajo
  b.setUint16(26, 1, Endian.little);
  b.setUint16(28, 32, Endian.little);
  b.setUint32(34, n * n * 4, Endian.little);
  for (var i = 0; i < n * n; i++) {
    final o = 54 + i * 4;
    b.setUint8(o, r.pix[i * 4 + 2]);
    b.setUint8(o + 1, r.pix[i * 4 + 1]);
    b.setUint8(o + 2, r.pix[i * 4]);
    b.setUint8(o + 3, 255);
  }
  return b.buffer.asUint8List();
}
