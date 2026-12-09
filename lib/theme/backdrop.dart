import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/player.dart';
import '../core/pulse.dart';
import 'scenes.dart';

import 'lumora_theme.dart';

/// The theme's background: an animated scene that follows the music, the content,
/// then the surface texture on top.
class ThemedBackdrop extends ConsumerStatefulWidget {
  const ThemedBackdrop({super.key, required this.theme, required this.child, this.animate = true});

  final LumoraTheme theme;
  final Widget child;

  /// Small previews (theme cards) pass false and show a still frame.
  final bool animate;

  @override
  ConsumerState<ThemedBackdrop> createState() => _ThemedBackdropState();
}

class _ThemedBackdropState extends ConsumerState<ThemedBackdrop> with SingleTickerProviderStateMixin {
  final _clock = ValueNotifier<double>(3);
  late final Ticker _ticker = createTicker(_onTick);
  Duration _last = Duration.zero;
  double _pending = 0;
  int _frame = 0;

  /// Full speed at the display's frame rate while music plays; while paused the
  /// scene drifts at half speed and redraws at half rate, roughly halving GPU work.
  void _onTick(Duration e) {
    final dt = ((e - _last).inMicroseconds / 1e6).clamp(0.0, .1); // no jump after a stall
    _last = e;
    final playing = ref.read(playerProvider).playing;
    _pending += playing ? dt : dt * .5;
    if (!playing && (++_frame).isOdd) return;
    _clock.value += _pending;
    _pending = 0;
  }

  @override
  void initState() {
    super.initState();
    SceneQuality.install();
  }
  static final _still = ValueNotifier(PulseValue.zero);

  /// Themes that don't follow the beat keep a steady mid level, so they look the
  /// same as they do mid-song, just without the pulsing.
  static final _calm = ValueNotifier(const PulseValue(.35, 0));

  void _sync(bool motion) {
    final run = widget.animate && motion;
    if (run && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
    if (!run && _ticker.isActive) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = ref.watch(motionProvider);
    _sync(motion);
    final pulse = !widget.animate
        ? _still
        : !widget.theme.beatSync || !ref.watch(reactiveProvider)
        ? _calm
        : ref.watch(pulseProvider);
    final t = widget.theme;
    return ColoredBox(
      color: t.bg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: ScenePainter(theme: t, clock: _clock, pulse: pulse)))),
          widget.child,
          if (t.texture != SurfaceTexture.none) IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: TexturePainter(t)))),
        ],
      ),
    );
  }
}

/// Film grain, scanlines, pixels and friends. Deterministic so it never flickers.
class TexturePainter extends CustomPainter {
  TexturePainter(this.t);
  final LumoraTheme t;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = t.isDark ? Colors.white : Colors.black;
    switch (t.texture) {
      case SurfaceTexture.none:
        return;
      case SurfaceTexture.grain:
      case SurfaceTexture.paper:
        final rnd = math.Random(7);
        final p = Paint()..color = ink.withValues(alpha: t.texture == SurfaceTexture.paper ? .05 : .035);
        final n = (size.width * size.height / 90).clamp(0, 60000).toInt();
        final pts = List.generate(n, (_) => Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height));
        canvas.drawPoints(ui.PointMode.points, pts, p..strokeWidth = 1);
      case SurfaceTexture.scanlines:
        final p = Paint()..color = Colors.black.withValues(alpha: .28);
        for (var y = 0.0; y < size.height; y += 3) {
          canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1), p);
        }
        // CRT vignette
        final c = size.center(Offset.zero);
        canvas.drawRect(
          Offset.zero & size,
          Paint()
            ..shader = ui.Gradient.radial(c, size.longestSide * .75, [Colors.transparent, Colors.black.withValues(alpha: .55)], [.6, 1]),
        );
      case SurfaceTexture.pixels:
        final p = Paint()..color = t.text.withValues(alpha: .05);
        for (var x = 0.0; x < size.width; x += 4) {
          canvas.drawRect(Rect.fromLTWH(x, 0, 1, size.height), p);
        }
        for (var y = 0.0; y < size.height; y += 4) {
          canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1), p);
        }
      case SurfaceTexture.halftone:
        final p = Paint()..color = ink.withValues(alpha: .05);
        const step = 7.0;
        for (var y = 0.0; y < size.height; y += step) {
          for (var x = (y ~/ step).isOdd ? step / 2 : 0.0; x < size.width; x += step) {
            final r = 0.6 + 1.4 * (y / size.height);
            canvas.drawCircle(Offset(x, y), r, p);
          }
        }
      case SurfaceTexture.brushed:
        final rnd = math.Random(3);
        for (var y = 0.0; y < size.height; y += 2) {
          final a = rnd.nextDouble() * .05;
          canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1), Paint()..color = ink.withValues(alpha: a));
        }
      case SurfaceTexture.wood:
        final rnd = math.Random(11);
        final p = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2;
        for (var i = 0; i < 70; i++) {
          final y = rnd.nextDouble() * size.height;
          final amp = 4 + rnd.nextDouble() * 10;
          final path = Path()..moveTo(0, y);
          for (var x = 0.0; x <= size.width; x += 24) {
            path.lineTo(x, y + math.sin(x / (80 + i)) * amp);
          }
          canvas.drawPath(path, p..color = Colors.black.withValues(alpha: .06 + rnd.nextDouble() * .05));
        }
    }
  }

  @override
  bool shouldRepaint(TexturePainter old) => old.t != t;
}
