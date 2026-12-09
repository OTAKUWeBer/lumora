import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/pulse.dart';

/// A small equalizer that dances with the song. Still when paused or when motion is off.
class LiveBars extends ConsumerStatefulWidget {
  const LiveBars({super.key, required this.color, required this.playing, this.size = 14});
  final Color color;
  final bool playing;
  final double size;

  @override
  ConsumerState<LiveBars> createState() => _LiveBarsState();
}

class _LiveBarsState extends ConsumerState<LiveBars> with SingleTickerProviderStateMixin {
  final _clock = ValueNotifier<double>(0);
  late final Ticker _ticker = createTicker((e) => _clock.value = e.inMicroseconds / 1e6);

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final run = widget.playing && ref.watch(motionProvider);
    if (run && !_ticker.isActive) _ticker.start();
    if (!run && _ticker.isActive) _ticker.stop();
    final pulse = ref.watch(pulseProvider);
    return SizedBox.square(
      dimension: widget.size,
      child: CustomPaint(painter: _BarsPainter(widget.color, _clock, pulse, run)),
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.color, this.clock, this.pulse, this.run) : super(repaint: Listenable.merge([clock, pulse]));
  final Color color;
  final ValueNotifier<double> clock;
  final ValueNotifier<PulseValue> pulse;
  final bool run;

  @override
  void paint(Canvas c, Size s) {
    final p = Paint()..color = color;
    const n = 3;
    final w = s.width / (n * 1.7);
    final t = clock.value;
    final energy = .45 + .55 * pulse.value.level;
    for (var i = 0; i < n; i++) {
      final f = run ? (.25 + .75 * energy * (.5 + .5 * math.sin(t * (7 + i * 2.3) + i * 1.9))).clamp(.15, 1.0) : .3 + .2 * i % .5;
      final h = s.height * f;
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(i * w * 1.7, s.height - h, w, h), Radius.circular(w / 2)), p);
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.color != color || old.run != run;
}
