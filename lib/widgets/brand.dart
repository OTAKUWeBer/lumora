import 'package:flutter/material.dart';

/// A Codex-drawn white mask, tinted with any colour.
class MaskIcon extends StatelessWidget {
  const MaskIcon(this.name, {super.key, this.size = 24, this.color});

  final String name;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? IconTheme.of(context).color ?? Colors.white;
    return Image.asset(
      'assets/icons/$name.png',
      width: size,
      height: size,
      color: c,
      colorBlendMode: BlendMode.srcIn,
      filterQuality: FilterQuality.medium,
    );
  }
}

/// The Lumora mark: a ring of light, thick as a crescent on one side, around five bars of sound.
/// Drawn in code so every theme can colour it.
class LumoraMark extends StatelessWidget {
  const LumoraMark({super.key, this.size = 40, required this.color, required this.dot});

  final double size;
  final Color color, dot;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _MarkPainter(color, dot));
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.color, this.dot);
  final Color color, dot;

  @override
  void paint(Canvas canvas, Size s) {
    final r = s.width / 2;
    final c = Offset(r, r);
    // The ring: a circle with a slightly smaller one cut out off-centre, in the accent colour.
    final inner = c.translate(r * .1, 0);
    final outer = Path()..addOval(Rect.fromCircle(center: c, radius: r));
    final hole = Path()..addOval(Rect.fromCircle(center: inner, radius: r * .85));
    canvas.drawPath(Path.combine(PathOperation.difference, outer, hole), Paint()..color = dot);
    // The bars, centred in the opening.
    const heights = [.34, .62, .9, .62, .34];
    final w = r * .13, gap = r * .09;
    var x = inner.dx - (heights.length * w + (heights.length - 1) * gap) / 2;
    final paint = Paint()..color = color;
    for (final h in heights) {
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, c.dy - r * h / 2, w, r * h), Radius.circular(w / 2)), paint);
      x += w + gap;
    }
  }

  @override
  bool shouldRepaint(_MarkPainter o) => o.color != color || o.dot != dot;
}

class Wordmark extends StatelessWidget {
  const Wordmark({super.key, required this.color, required this.dot, required this.style, this.markSize = 26});

  final Color color, dot;
  final TextStyle style;
  final double markSize;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      LumoraMark(size: markSize, color: color, dot: dot),
      const SizedBox(width: 10),
      Text('Lumora', style: style.copyWith(color: color, height: 1)),
    ],
  );
}
