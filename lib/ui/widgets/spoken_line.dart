import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Cuántas letras de [text] se han dicho con un avance [progress] (0–1),
/// redondeado al final de la palabra en curso para no cortar palabras.
int spokenChars(String text, double progress) {
  if (text.isEmpty) return 0;
  var k = (progress.clamp(0.0, 1.0) * text.length).round();
  if (k <= 0) return 0;
  if (k >= text.length) return text.length;
  while (k < text.length && !RegExp(r'[\s,.;:!?¡¿«»—…]').hasMatch(text[k])) {
    k++;
  }
  return k;
}

/// Dónde empieza la oración que contiene la letra [k].
int sentenceStart(String text, int k) {
  for (var i = (k - 1).clamp(0, text.length - 1); i > 0; i--) {
    if ('.!?…'.contains(text[i - 1]) && text[i] == ' ') return i + 1;
  }
  return 0;
}

/// La frase que está diciendo el personaje, que se va iluminando palabra a
/// palabra al ritmo de su voz ([progress]: qué parte se ha dicho ya).
class SpokenLine extends StatefulWidget {
  const SpokenLine({super.key, required this.text, required this.progress, this.speaker, this.maxLines = 4, this.style});

  final String text;
  final String? speaker;
  final double? Function() progress;
  final int maxLines;
  final TextStyle? style;

  @override
  State<SpokenLine> createState() => _SpokenLineState();
}

class _SpokenLineState extends State<SpokenLine> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  int _shown = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) {
      final k = spokenChars(widget.text, widget.progress() ?? 0);
      if (k != _shown) setState(() => _shown = k);
    })..start();
  }

  @override
  void didUpdateWidget(SpokenLine old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _shown = 0;
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = widget.style ?? Theme.of(context).textTheme.bodyLarge!.copyWith(height: 1.35);
    final t = widget.text;
    final k = _shown.clamp(0, t.length);
    // En frases largas se enseña desde la oración que se está diciendo.
    final from = k > 140 ? sentenceStart(t, k) : 0;
    return Text.rich(
      TextSpan(
        style: base,
        children: [
          if (widget.speaker != null)
            TextSpan(
              text: '${widget.speaker}: ',
              style: const TextStyle(fontWeight: FontWeight.bold, color: kGold),
            ),
          if (from > 0) const TextSpan(text: '… '),
          TextSpan(
            text: t.substring(from, k),
            style: const TextStyle(color: Colors.white),
          ),
          TextSpan(
            text: t.substring(k),
            style: TextStyle(color: Colors.white.withValues(alpha: .45)),
          ),
        ],
      ),
      maxLines: widget.maxLines,
      overflow: TextOverflow.ellipsis,
    );
  }
}
