import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/pulse.dart';
import 'lumora_theme.dart';

/// Animated background scenes. Every scene is a pure function of
/// (time, loudness, beat), so there is no particle state to leak or drift.
///
/// Built for phones first: particles are pre-drawn once into small white sprites
/// and sent to the GPU as one batched `drawRawAtlas` call per layer, instead of
/// hundreds of separate circles, gradients and text draws every frame.
enum Scene { dust, asciiRain, pixelBars, grid, sunburst, vuBars, bokeh, petals, fireflies, waves, inkDrift, letters, lightLeak, bubbles, projector, corona }

double _h(int i, int k) {
  final v = math.sin(i * 12.9898 + k * 78.233) * 43758.5453;
  return v - v.floorToDouble();
}

double _fract(double v) => v - v.floorToDouble();

/// Scene density, 0.35..1. Lowered automatically when the device drops frames,
/// raised again when it has headroom, so slower phones stay smooth.
class SceneQuality {
  static final value = ValueNotifier<double>(1);
  static bool _installed = false;
  static final _spans = <double>[];
  static int _goodFrames = 0;

  static void install() {
    if (_installed) return;
    _installed = true;
    SchedulerBinding.instance.addTimingsCallback((timings) {
      for (final f in timings) {
        // Raster time where the platform reports it, otherwise the whole frame span.
        final raster = f.rasterDuration.inMicroseconds / 1000;
        final build = f.buildDuration.inMicroseconds / 1000;
        _spans.add(math.max(build, raster));
      }
      if (_spans.length < 90) return;
      final slow = _spans.where((ms) => ms > 14).length;
      _spans.clear();
      final q = value.value;
      if (slow > 9 && q > .35) {
        value.value = math.max(.35, q * .75);
        _goodFrames = 0;
      } else if (slow == 0) {
        _goodFrames += 90;
        if (_goodFrames >= 450 && q < 1) {
          value.value = math.min(1, q + .1);
          _goodFrames = 0;
        }
      } else {
        _goodFrames = 0;
      }
    });
  }
}

/// White sprites drawn once, tinted per particle by the GPU (BlendMode.modulate).
class _Sprites {
  static ui.Image? _glow, _dot, _petal;
  static final _bubbles = <int, ui.Image>{};
  static final _atlases = <String, _GlyphAtlas>{};

  static ui.Image _make(int w, int h, void Function(Canvas) draw) {
    final rec = ui.PictureRecorder();
    draw(Canvas(rec));
    final pic = rec.endRecording();
    final img = pic.toImageSync(w, h);
    pic.dispose();
    return img;
  }

  /// Soft radial glow, 64 px.
  static ui.Image glow() => _glow ??= _make(64, 64, (c) {
    const o = Offset(32, 32);
    c.drawCircle(o, 32, Paint()..shader = ui.Gradient.radial(o, 32, const [Color(0xFFFFFFFF), Color(0x00FFFFFF)]));
  });

  /// Crisp dot, 32 px (radius 15).
  static ui.Image dot() => _dot ??= _make(32, 32, (c) => c.drawCircle(const Offset(16, 16), 15, Paint()..color = const Color(0xFFFFFFFF)));

  /// Petal, 32×20.
  static ui.Image petal() =>
      _petal ??= _make(32, 20, (c) => c.drawOval(Rect.fromCenter(center: const Offset(16, 10), width: 30, height: 18), Paint()..color = const Color(0xFFFFFFFF)));

  /// Glossy bubble in the theme accent, 64 px.
  static ui.Image bubble(Color accent) => _bubbles.putIfAbsent(accent.toARGB32(), () {
    return _make(64, 64, (c) {
      const o = Offset(32, 32);
      c.drawCircle(o, 30, Paint()..color = accent.withValues(alpha: .35));
      c.drawCircle(o, 30, Paint()..style = PaintingStyle.stroke..strokeWidth = 2.2..color = accent);
      c.drawCircle(const Offset(21.5, 21.5), 6.6, Paint()..color = const Color(0xD9FFFFFF));
    });
  });

  static _GlyphAtlas glyphs(String chars, String font, double size) =>
      _atlases.putIfAbsent('$font|$size|$chars', () => _GlyphAtlas.build(chars, font, size));
}

class _GlyphAtlas {
  _GlyphAtlas(this.image, this.rects);
  final ui.Image image;
  final List<Rect> rects;

  factory _GlyphAtlas.build(String chars, String font, double size) {
    final list = chars.characters.toList();
    final cell = (size * 1.6).ceilToDouble();
    final rects = <Rect>[];
    final img = _Sprites._make((cell * list.length).ceil(), cell.ceil(), (c) {
      for (var i = 0; i < list.length; i++) {
        final tp = TextPainter(
          text: TextSpan(text: list[i], style: TextStyle(fontFamily: font, fontSize: size, color: const Color(0xFFFFFFFF))),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(c, Offset(i * cell + (cell - tp.width) / 2, (cell - tp.height) / 2));
        rects.add(Rect.fromLTWH(i * cell, 0, cell, cell));
        tp.dispose();
      }
    });
    return _GlyphAtlas(img, rects);
  }
}

/// Collects sprites, then draws them all in one GPU call.
class _Batch {
  final _xf = <double>[], _src = <double>[], _col = <int>[];

  void add(Rect src, double x, double y, Color color, {double scale = 1, double rot = 0}) {
    final sc = math.cos(rot) * scale, ss = math.sin(rot) * scale;
    final ax = src.width / 2, ay = src.height / 2;
    _xf.addAll([sc, ss, x - sc * ax + ss * ay, y - ss * ax - sc * ay]);
    _src.addAll([src.left, src.top, src.right, src.bottom]);
    _col.add(color.toARGB32());
  }

  static final _paint = Paint()..filterQuality = FilterQuality.low;

  void draw(Canvas c, ui.Image img) {
    if (_col.isEmpty) return;
    c.drawRawAtlas(img, Float32List.fromList(_xf), Float32List.fromList(_src), Int32List.fromList(_col), BlendMode.modulate, null, _paint);
  }
}

Rect _full(ui.Image i) => Rect.fromLTWH(0, 0, i.width.toDouble(), i.height.toDouble());

class ScenePainter extends CustomPainter {
  ScenePainter({required this.theme, required this.clock, required this.pulse})
      : super(repaint: Listenable.merge([clock, pulse, SceneQuality.value]));

  final LumoraTheme theme;
  final ValueListenable<double> clock;
  final ValueListenable<PulseValue> pulse;

  double get _q => SceneQuality.value.value;

  @override
  void paint(Canvas canvas, Size s) {
    if (s.isEmpty) return;
    final t = clock.value;
    final l = pulse.value.level;
    final b = pulse.value.beat;
    switch (theme.scene) {
      case Scene.dust:
        _dust(canvas, s, t, l, b);
      case Scene.asciiRain:
        _ascii(canvas, s, t, l, b);
      case Scene.pixelBars:
        _pixels(canvas, s, t, l, b);
      case Scene.grid:
        _grid(canvas, s, t, l, b);
      case Scene.sunburst:
        _sunburst(canvas, s, t, l, b);
      case Scene.vuBars:
        _vu(canvas, s, t, l, b);
      case Scene.bokeh:
        _bokeh(canvas, s, t, l, b);
      case Scene.petals:
        _petals(canvas, s, t, l, b);
      case Scene.fireflies:
        _fireflies(canvas, s, t, l, b);
      case Scene.waves:
        _waves(canvas, s, t, l, b);
      case Scene.inkDrift:
        _ink(canvas, s, t, l, b);
      case Scene.letters:
        _letters(canvas, s, t, l, b);
      case Scene.lightLeak:
        _leak(canvas, s, t, l, b);
      case Scene.bubbles:
        _bubbles(canvas, s, t, l, b);
      case Scene.projector:
        _projector(canvas, s, t, l, b);
      case Scene.corona:
        _corona(canvas, s, t, l, b);
    }
  }

  Color get _a => theme.accent;
  Color get _a2 => theme.accent2;

  // Lumora: warm dust rising through lamp light.
  void _dust(Canvas c, Size s, double t, double l, double b) {
    final lamp = Offset(s.width * .5, s.height * 1.02);
    final r = s.longestSide * (.62 + l * .12 + b * .04);
    c.drawCircle(lamp, r, Paint()..shader = ui.Gradient.radial(lamp, r, [_a.withValues(alpha: .10 + l * .10 + b * .05), _a.withValues(alpha: 0)]));
    final img = _Sprites.dot(), src = _full(img), batch = _Batch();
    final n = ((s.width * s.height / 16000).clamp(30, 110) * _q).toInt();
    for (var i = 0; i < n; i++) {
      final speed = (10 + 26 * _h(i, 3)) * (1 + l * 1.6);
      final y = s.height + 20 - _fract(_h(i, 2) + t * speed / (s.height + 40)) * (s.height + 40);
      final x = _h(i, 1) * s.width + math.sin(t * .35 + i) * 18;
      final rad = .8 + 1.8 * _h(i, 4) + b * 1.2 * _h(i, 5);
      final high = (1 - y / s.height).clamp(0.0, 1.0);
      final a = (.12 + .45 * _h(i, 6)) * (.45 + l * .8) * (.4 + .6 * (1 - high));
      batch.add(src, x, y, _a.withValues(alpha: a.clamp(0.0, 1.0)), scale: rad / 15);
    }
    batch.draw(c, img);
  }

  // Terminal / Amber CRT: ASCII rain that speeds up with the music.
  static const _rain = '01#*+=<>/\\|:;~^%&\$@?!♪♫ABCDEFXYZ';
  void _ascii(Canvas c, Size s, double t, double l, double b) {
    final atlas = _Sprites.glyphs(_rain, theme.displayFont, 17);
    final n = atlas.rects.length, batch = _Batch();
    const cw = 18.0, rowH = 19.0, trail = 11;
    const alphas = [.10, .22, .38, .75];
    final cols = (s.width / cw).ceil();
    final gap = 1 - .65 * _q; // fewer columns at lower quality
    for (var col = 0; col < cols; col++) {
      if (_h(col, 9) < gap) continue;
      final speed = (55 + 110 * _h(col, 1)) * (1 + l * 2.2 + b * .8);
      final span = s.height + trail * rowH * 2;
      final head = _fract(_h(col, 2) + t * speed / span) * span - trail * rowH;
      for (var k = 0; k < trail; k++) {
        final y = head - k * rowH;
        if (y < -rowH || y > s.height) continue;
        final level = k == 0 ? 3 : (k < 3 ? 2 : (k < 7 ? 1 : 0));
        final gi = ((_h(col, k + 10) * n) + t * (3 + 5 * _h(col, 3))).floor() % n;
        batch.add(atlas.rects[gi], col * cw + cw / 2, y + rowH / 2, theme.text.withValues(alpha: alphas[level]));
      }
    }
    batch.draw(c, atlas.image);
  }

  // Pocket: 8-bit equalizer and falling pixel notes, as batched square points.
  static const _quaver = [Offset(0, 3), Offset(1, 3), Offset(0, 4), Offset(1, 4), Offset(2, 0), Offset(2, 1), Offset(2, 2), Offset(2, 3), Offset(3, 0)];
  void _pixels(Canvas c, Size s, double t, double l, double b) {
    const px = 8.0;
    final cells = <double>[];
    final bars = (s.width / (px * 3)).floor();
    for (var i = 0; i < bars; i++) {
      final wob = .5 + .5 * math.sin(t * (2 + 3 * _h(i, 1)) + i * .7);
      final hgt = ((.12 + (.25 + .75 * l) * wob + b * .2 * _h(i, 2)) * s.height * .32 / px).floor();
      for (var k = 0; k < hgt; k++) {
        final y = s.height - (k + .5) * px - 2;
        cells.addAll([i * px * 3 + px * .5, y, i * px * 3 + px * 1.5, y]);
      }
    }
    c.drawRawPoints(ui.PointMode.points, Float32List.fromList(cells),
        Paint()..color = theme.textDim.withValues(alpha: .22)..strokeWidth = px - 2..strokeCap = StrokeCap.square);
    final notes = <double>[];
    for (var i = 0; i < (14 * _q).round(); i++) {
      final x = (_h(i, 4) * s.width / px).floor() * px;
      final y = ((_fract(_h(i, 5) + t * (.04 + .05 * _h(i, 6)) * (1 + l)) * (s.height * .7)) / px).floor() * px;
      for (final o in _quaver) {
        notes.addAll([x + o.dx * px / 2 + px / 4, y + o.dy * px / 2 + px / 4]);
      }
    }
    c.drawRawPoints(ui.PointMode.points, Float32List.fromList(notes),
        Paint()..color = theme.text.withValues(alpha: .18)..strokeWidth = px / 2..strokeCap = StrokeCap.square);
  }

  // Cyber: perspective grid rushing toward you, glitch bars on beats.
  void _grid(Canvas c, Size s, double t, double l, double b) {
    final horizon = s.height * .58;
    final vp = Offset(s.width * .5, horizon);
    final line = Paint()
      ..color = _a.withValues(alpha: .10 + l * .18)
      ..strokeWidth = 1;
    for (var i = -14; i <= 14; i++) {
      c.drawLine(vp, Offset(s.width * .5 + i * s.width * .09, s.height), line);
    }
    final speed = .18 + l * .6;
    for (var i = 0; i < 14; i++) {
      final z = _fract(i / 14 + t * speed);
      final y = horizon + (s.height - horizon) * z * z;
      c.drawLine(Offset(0, y), Offset(s.width, y), line..color = _a.withValues(alpha: ((.04 + .22 * z) * (.6 + l)).clamp(0.0, 1.0)));
    }
    c.drawLine(Offset(0, horizon), Offset(s.width, horizon), Paint()..color = _a.withValues(alpha: (.25 + l * .3).clamp(0.0, 1.0))..strokeWidth = 1.5);
    if (b > .2) {
      final g = Paint()..color = _a2.withValues(alpha: b * .45);
      final seed = (t * 20).floor();
      for (var i = 0; i < 4; i++) {
        c.drawRect(Rect.fromLTWH(_h(seed, i) * s.width * .6, _h(seed, i + 7) * s.height, 40 + 220 * _h(seed, i + 3), 3 + 5 * _h(seed, i + 5)), g);
      }
    }
    c.drawRect(Rect.fromLTWH(16, s.height - 20, 40, 4), Paint()..color = _a2);
  }

  // Retro '70s: a slowly turning sunburst with stacked stripes.
  void _sunburst(Canvas c, Size s, double t, double l, double b) {
    final o = Offset(s.width * .5, s.height * 1.08);
    final r = s.longestSide * 1.2;
    final rot = t * .05 * (1 + l * 1.5);
    const rays = 24;
    final even = Path(), odd = Path();
    for (var i = 0; i < rays; i++) {
      final a0 = rot + i * 2 * math.pi / rays;
      (i.isEven ? even : odd)
        ..moveTo(o.dx, o.dy)
        ..arcTo(Rect.fromCircle(center: o, radius: r), a0, math.pi / rays, false)
        ..close();
    }
    final a = .045 + l * .05 + b * .03;
    c.drawPath(even, Paint()..color = _a.withValues(alpha: a));
    c.drawPath(odd, Paint()..color = _a2.withValues(alpha: a));
    final colors = [_a2, _a, const Color(0xFFC4441E), const Color(0xFF7A2E16)];
    const w = 16.0;
    final corner = Offset(s.width, s.height);
    for (var i = 0; i < colors.length; i++) {
      c.drawArc(Rect.fromCircle(center: corner, radius: s.shortestSide * .34 - i * w), math.pi, math.pi / 2, false,
          Paint()..color = colors[i].withValues(alpha: .38)..style = PaintingStyle.stroke..strokeWidth = w);
    }
  }

  // Cassette: VU meter bars dancing along the bottom, tape stripes above.
  void _vu(Canvas c, Size s, double t, double l, double b) {
    const n = 36;
    final w = s.width / n;
    for (var i = 0; i < n; i++) {
      final shape = .55 + .45 * math.sin(t * (3 + 4 * _h(i, 1)) + i * 1.3);
      final hgt = s.height * .15 * (.08 + (.2 + .8 * l) * shape + b * .25 * _h(i, 2));
      final col = Color.lerp(_a2, _a, i / n)!;
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(i * w + 2, s.height - hgt, w - 4, hgt), const Radius.circular(2)),
          Paint()..color = col.withValues(alpha: .13));
    }
    final y0 = s.height * .74;
    final colors = [_a2, _a, const Color(0xFFD9381E)];
    for (var i = 0; i < colors.length; i++) {
      c.drawRect(Rect.fromLTWH(0, y0 + i * 9, s.width, 9), Paint()..color = colors[i].withValues(alpha: .26));
    }
  }

  // Vinyl Lounge / Jazz: soft bokeh drifting like smoke and stage lights.
  void _bokeh(Canvas c, Size s, double t, double l, double b) {
    final img = _Sprites.glow(), src = _full(img), batch = _Batch();
    for (var i = 0; i < (16 * _q).round(); i++) {
      final x = _fract(_h(i, 1) + t * .006 * (1 + _h(i, 2))) * (s.width + 200) - 100;
      final y = _h(i, 3) * s.height + math.sin(t * .2 + i) * 30;
      final r = (40 + 90 * _h(i, 4)) * (1 + b * .12);
      final a = ((.05 + .08 * _h(i, 5)) * (.6 + l * .9)).clamp(0.0, 1.0);
      batch.add(src, x, y, (i.isEven ? _a : _a2).withValues(alpha: a), scale: r / 32);
    }
    batch.draw(c, img);
  }

  // Sakura: petals tumbling down, faster when the song is loud.
  void _petals(Canvas c, Size s, double t, double l, double b) {
    final img = _Sprites.petal(), src = _full(img), batch = _Batch();
    for (var i = 0; i < (38 * _q).round(); i++) {
      final fall = (.03 + .05 * _h(i, 1)) * (1 + l * 1.2);
      final y = _fract(_h(i, 2) + t * fall) * (s.height + 40) - 20;
      final x = _h(i, 3) * s.width + math.sin(t * (.6 + _h(i, 4)) + i) * 40;
      final col = (i % 3 == 0 ? _a2 : _a).withValues(alpha: .22 + .25 * _h(i, 6));
      batch.add(src, x, y, col, scale: (10 + 6 * _h(i, 7)) / 30, rot: t * (1 + _h(i, 5)) + i);
    }
    batch.draw(c, img);
  }

  // Forest: fireflies that blink brighter on the beat.
  void _fireflies(Canvas c, Size s, double t, double l, double b) {
    final glow = _Sprites.glow(), dot = _Sprites.dot();
    final halo = _Batch(), core = _Batch();
    for (var i = 0; i < (42 * _q).round(); i++) {
      final x = _h(i, 1) * s.width + math.sin(t * (.2 + .3 * _h(i, 2)) + i) * 50;
      final y = _h(i, 3) * s.height + math.cos(t * (.15 + .25 * _h(i, 4)) + i * 2) * 40;
      final blink = (.5 + .5 * math.sin(t * (1.2 + 2 * _h(i, 5)) + i * 3)).clamp(0.0, 1.0);
      final a = ((.08 + .5 * blink) * (.5 + l * .7) + b * .25 * _h(i, 6)).clamp(0.0, 1.0);
      final r = 2.0 + 2.5 * blink;
      halo.add(_full(glow), x, y, _a.withValues(alpha: a * .35), scale: r * 5 / 32);
      core.add(_full(dot), x, y, _a2.withValues(alpha: (a * 1.4).clamp(0.0, 1.0)), scale: r * .6 / 15);
    }
    halo.draw(c, glow);
    core.draw(c, dot);
  }

  // Tide: layered waves whose height follows the music.
  void _waves(Canvas c, Size s, double t, double l, double b) {
    final step = _q < .6 ? 18.0 : 10.0;
    for (var k = 0; k < 5; k++) {
      final base = s.height * (.62 + k * .08);
      final amp = 8 + 26 * l + 10 * b + k * 3;
      final path = Path()..moveTo(0, s.height);
      for (var x = 0.0; x <= s.width + step; x += step) {
        path.lineTo(x, base + math.sin(x / (120 + k * 30) + t * (.6 + k * .15)) * amp + math.sin(x / 47 + t * 1.3) * amp * .25);
      }
      path
        ..lineTo(s.width, s.height)
        ..close();
      c.drawPath(path, Paint()..color = (k.isEven ? _a : _a2).withValues(alpha: .05 + .03 * k));
    }
  }

  // Paper: a halftone field that swells like ink on wet paper.
  // Dots are bucketed into a few sizes and drawn as batched round points.
  void _ink(Canvas c, Size s, double t, double l, double b) {
    final step = _q < .6 ? 30.0 : 22.0;
    final cols = (s.width / step).ceil() + 1, rows = (s.height / step).ceil() + 1;
    final sx = [for (var i = 0; i < cols; i++) math.sin(i * step / 140 + t * .4)];
    final cy = [for (var j = 0; j < rows; j++) math.cos(j * step / 160 - t * .3)];
    const buckets = 5;
    final pts = List.generate(buckets, (_) => <double>[]);
    final maxR = 2.2 + l * 3 + b * .8;
    for (var j = 0; j < rows; j++) {
      final y = j * step, depth = y / s.height;
      for (var i = 0; i < cols; i++) {
        final f = .5 + .5 * sx[i] * cy[j];
        final r = (f * (2.2 + l * 3) + b * .8) * depth;
        if (r <= .4) continue;
        final k = ((r / maxR) * buckets).floor().clamp(0, buckets - 1);
        pts[k].addAll([i * step, y]);
      }
    }
    final paint = Paint()
      ..color = _a.withValues(alpha: .10)
      ..strokeCap = StrokeCap.round;
    for (var k = 0; k < buckets; k++) {
      if (pts[k].isEmpty) continue;
      paint.strokeWidth = 2 * maxR * (k + .5) / buckets;
      c.drawRawPoints(ui.PointMode.points, Float32List.fromList(pts[k]), paint);
    }
  }

  // Typewriter: stray letters drifting up the page.
  static const _alphabet = 'abcdefghijklmnopqrstuvwxyz&?;';
  void _letters(Canvas c, Size s, double t, double l, double b) {
    final atlas = _Sprites.glyphs(_alphabet, theme.displayFont, 28);
    final batch = _Batch(), color = theme.text.withValues(alpha: .07);
    for (var i = 0; i < (40 * _q).round(); i++) {
      final y = s.height - _fract(_h(i, 1) + t * (.012 + .02 * _h(i, 2)) * (1 + l)) * (s.height + 40);
      final x = _h(i, 3) * s.width;
      batch.add(atlas.rects[(_h(i, 5) * atlas.rects.length).floor()], x, y, color,
          scale: 1 + b * .25 * _h(i, 4), rot: math.sin(t * .3 + i) * .3);
    }
    batch.draw(c, atlas.image);
    c.drawLine(Offset(s.width * .08, 0), Offset(s.width * .08, s.height), Paint()..color = _a.withValues(alpha: .15)..strokeWidth = 1);
  }

  // Polaroid: warm light leaks sliding across the frame.
  void _leak(Canvas c, Size s, double t, double l, double b) {
    final spots = [
      (Offset(s.width * (.1 + .1 * math.sin(t * .1)), s.height * .15), _a2),
      (Offset(s.width * (.9 - .08 * math.cos(t * .08)), s.height * (.8 + .05 * math.sin(t * .2))), _a),
      (Offset(s.width * (.5 + .3 * math.sin(t * .05)), -s.height * .1), const Color(0xFFE76F51)),
    ];
    final img = _Sprites.glow(), batch = _Batch();
    for (final (o, col) in spots) {
      final r = s.longestSide * (.45 + l * .1 + b * .04);
      batch.add(_full(img), o.dx, o.dy, col.withValues(alpha: (.16 + l * .1).clamp(0.0, 1.0)), scale: r / 32);
    }
    batch.draw(c, img);
  }

  // Y2K: glossy bubbles floating up.
  void _bubbles(Canvas c, Size s, double t, double l, double b) {
    final img = _Sprites.bubble(_a), src = _full(img), batch = _Batch();
    final tint = Colors.white.withValues(alpha: (.55 + l * .3).clamp(0.0, 1.0));
    for (var i = 0; i < (26 * _q).round(); i++) {
      final r = (8 + 30 * _h(i, 1)) * (1 + b * .2);
      final y = s.height + r - _fract(_h(i, 2) + t * (.02 + .03 * _h(i, 3)) * (1 + l)) * (s.height + r * 2);
      final x = _h(i, 4) * s.width + math.sin(t * .5 + i) * 25;
      batch.add(src, x, y, tint, scale: r / 30);
    }
    batch.draw(c, img);
  }

  // Noir: projector beam, flicker, scratches and dust.
  void _projector(Canvas c, Size s, double t, double l, double b) {
    final frame = (t * 14).floor();
    final flick = .8 + .2 * _h(frame, 1);
    final top = Offset(s.width * .5, -s.height * .15);
    final r = s.longestSide * (.95 + l * .1);
    c.drawCircle(top, r, Paint()..shader = ui.Gradient.radial(top, r, [theme.text.withValues(alpha: ((.07 + l * .06 + b * .05) * flick).clamp(0.0, 1.0)), theme.text.withValues(alpha: 0)]));
    final p = Paint()..color = theme.text.withValues(alpha: .10)..strokeWidth = 1;
    for (var i = 0; i < 3; i++) {
      if (_h(frame, i + 3) > .55) {
        final x = _h(frame, i + 6) * s.width;
        c.drawLine(Offset(x, 0), Offset(x + 6 * (_h(frame, i + 9) - .5), s.height), p);
      }
    }
    final img = _Sprites.dot(), batch = _Batch(), dust = theme.text.withValues(alpha: .12);
    for (var i = 0; i < 18; i++) {
      batch.add(_full(img), _h(frame + i, 11) * s.width, _h(frame + i, 12) * s.height, dust, scale: (.8 + 1.5 * _h(frame + i, 13)) / 15);
    }
    batch.draw(c, img);
  }

  // Eclipse: a corona ring breathing with the music.
  void _corona(Canvas c, Size s, double t, double l, double b) {
    final o = Offset(s.width * .78, s.height * .22);
    final r = s.shortestSide * .26;
    final glowR = r * (1.6 + l * .5 + b * .2);
    c.drawCircle(o, glowR, Paint()..shader = ui.Gradient.radial(o, glowR, [_a.withValues(alpha: 0), _a.withValues(alpha: (.12 + l * .18).clamp(0.0, 1.0)), _a.withValues(alpha: 0)], [.55, .64, 1]));
    for (var i = 0; i < 3; i++) {
      final start = t * (.2 + i * .13) + i * 2;
      c.drawArc(Rect.fromCircle(center: o, radius: r * (1.02 + i * .04)), start, math.pi * (.35 + .4 * l), false,
          Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5 + 2 * l..strokeCap = StrokeCap.round..color = _a.withValues(alpha: (.25 + .4 * l).clamp(0.0, 1.0)));
    }
    c.drawCircle(o, r, Paint()..color = theme.bg);
  }

  @override
  bool shouldRepaint(ScenePainter old) => old.theme != theme;
}
