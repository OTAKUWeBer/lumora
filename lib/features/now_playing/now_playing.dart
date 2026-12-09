import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/player.dart';
import '../../core/pulse.dart';
import '../../data/db.dart';
import '../../data/providers.dart';
import '../../theme/backdrop.dart';
import '../../theme/lumora_theme.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/art.dart';
import '../lyrics/lyrics_view.dart';

class NowPlayingScreen extends ConsumerStatefulWidget {
  const NowPlayingScreen({super.key});

  static Route<void> route() => PageRouteBuilder(
    transitionDuration: const Duration(milliseconds: 520),
    reverseTransitionDuration: const Duration(milliseconds: 380),
    pageBuilder: (_, _, _) => const NowPlayingScreen(),
    transitionsBuilder: (_, a, _, child) {
      final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      return FadeTransition(
        opacity: c,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, .06), end: Offset.zero).animate(c),
          child: child,
        ),
      );
    },
  );

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingState();
}

class _NowPlayingState extends ConsumerState<NowPlayingScreen> {
  bool _lyrics = false;

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(themeProvider);
    final s = ref.watch(playerProvider);
    final track = s.current;
    if (track == null) {
      return Scaffold(
        body: Center(
          child: TextButton(onPressed: () => Navigator.pop(context), child: const Text('Nothing playing')),
        ),
      );
    }
    final wide = MediaQuery.sizeOf(context).width > 900;

    final record = _SpinRecord(track: track, playing: s.playing);
    final info = _Info(track: track, theme: t);
    final controls = _Controls(state: s, theme: t);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ThemedBackdrop(
        theme: t,
        child: SafeArea(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
              const SingleActivator(LogicalKeyboardKey.keyL): () => setState(() => _lyrics = !_lyrics),
            },
            child: Focus(
              autofocus: true,
              child: GestureDetector(
                onVerticalDragEnd: (d) {
                  if ((d.primaryVelocity ?? 0) > 600) Navigator.pop(context);
                },
                child: Column(
                  children: [
                    _TopBar(theme: t, lyrics: _lyrics, onLyrics: () => setState(() => _lyrics = !_lyrics)),
                    Expanded(
                      child: wide
                          ? Row(
                              children: [
                                Expanded(child: Center(child: record)),
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 48),
                                    child: _lyrics
                                        ? LyricsView(track: track)
                                        : Column(
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [info, const SizedBox(height: 28), controls],
                                          ),
                                  ),
                                ),
                              ],
                            )
                          : Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 24),
                              child: Column(
                                children: [
                                  Expanded(
                                    child: AnimatedSwitcher(
                                      duration: const Duration(milliseconds: 350),
                                      child: _lyrics
                                          ? LyricsView(key: const ValueKey('l'), track: track)
                                          : Center(key: const ValueKey('r'), child: record),
                                    ),
                                  ),
                                  info,
                                  const SizedBox(height: 18),
                                  controls,
                                  const SizedBox(height: 24),
                                ],
                              ),
                            ),
                    ),
                    if (wide && _lyrics)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(48, 0, 48, 24),
                        child: Row(
                          children: [
                            Expanded(child: info),
                            Expanded(child: controls),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.theme, required this.lyrics, required this.onLyrics});
  final LumoraTheme theme;
  final bool lyrics;
  final VoidCallback onLyrics;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Close (Esc)',
          icon: Icon(Icons.keyboard_arrow_down_rounded, color: theme.text, size: 30),
          onPressed: () => Navigator.pop(context),
        ),
        const Spacer(),
        Text(
          'NOW PLAYING',
          style: TextStyle(color: theme.textDim, fontSize: 11, letterSpacing: 2.4, fontWeight: FontWeight.w600),
        ),
        const Spacer(),
        IconButton(
          tooltip: 'Lyrics (L)',
          icon: Image.asset('assets/icons/nav_lyrics.png', width: 22, color: lyrics ? theme.accent : theme.text),
          onPressed: onLyrics,
        ),
      ],
    ),
  );
}

class _Info extends ConsumerWidget {
  const _Info({required this.track, required this.theme});
  final Track track;
  final LumoraTheme theme;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(tracksProvider).value?.firstWhere((x) => x.id == track.id, orElse: () => track) ?? track;
    return Row(
      children: [
        Expanded(
          child: AnimatedSwitcher(
          layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, ?cur]),
            duration: const Duration(milliseconds: 400),
            transitionBuilder: (c, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(begin: const Offset(.05, 0), end: Offset.zero).animate(a),
                child: c,
              ),
            ),
            child: Column(
              key: ValueKey(track.id),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(theme.heading(track.title), maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.display(30)),
                const SizedBox(height: 6),
                Text(
                  '${track.artist} — ${track.album}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: theme.textDim, fontSize: 15),
                ),
              ],
            ),
          ),
        ),
        IconButton(
          iconSize: 26,
          icon: Icon(live.favorite ? Icons.favorite : Icons.favorite_border, color: live.favorite ? theme.accent : theme.textDim),
          onPressed: () => ref.read(dbProvider).toggleFavorite(live),
        ).animate(key: ValueKey(live.favorite)).scale(begin: const Offset(.7, .7), duration: 300.ms, curve: Curves.easeOutBack),
      ],
    );
  }
}

/// Dragging previews the time and seeks once on release, instead of firing a seek
/// for every pixel (which makes libmpv stutter). Only this bar rebuilds on position ticks.
class _SeekBar extends ConsumerStatefulWidget {
  const _SeekBar({required this.duration, required this.theme});
  final Duration duration;
  final LumoraTheme theme;

  @override
  ConsumerState<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends ConsumerState<_SeekBar> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final dur = widget.duration;
    final max = dur.inMilliseconds.toDouble().clamp(1.0, double.infinity);
    final live = ref.watch(positionProvider).value ?? Duration.zero;
    final shown = _drag ?? live.inMilliseconds.toDouble();
    final pos = Duration(milliseconds: shown.clamp(0, max).round());
    final left = dur - pos;
    return Column(
      children: [
        Slider(
          value: shown.clamp(0, max),
          max: max,
          onChanged: (v) => setState(() => _drag = v),
          onChangeEnd: (v) {
            ref.read(playerProvider.notifier).seek(Duration(milliseconds: v.round()));
            setState(() => _drag = null);
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Row(
            children: [
              Text(fmt(pos), style: widget.theme.mono(12)),
              const Spacer(),
              Text('-${fmt(left.isNegative ? Duration.zero : left)}', style: widget.theme.mono(12)),
            ],
          ),
        ),
      ],
    );
  }
}

class _Controls extends ConsumerWidget {
  const _Controls({required this.state, required this.theme});
  final NowState state;
  final LumoraTheme theme;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.read(playerProvider.notifier);
    return Column(
      children: [
        _SeekBar(duration: state.duration, theme: theme),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            IconButton(
              tooltip: 'Shuffle',
              icon: Icon(Icons.shuffle_rounded, color: state.shuffle ? theme.accent : theme.textDim),
              onPressed: p.toggleShuffle,
            ),
            IconButton(
              iconSize: 34,
              icon: Icon(Icons.skip_previous_rounded, color: theme.text),
              onPressed: p.previous,
            ),
            PlayButton(playing: state.playing, size: 72, onTap: p.toggle),
            IconButton(
              iconSize: 34,
              icon: Icon(Icons.skip_next_rounded, color: theme.text),
              onPressed: p.next,
            ),
            IconButton(
              tooltip: 'Repeat',
              icon: Icon(
                state.repeat == RepeatMode2.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                color: state.repeat == RepeatMode2.off ? theme.textDim : theme.accent,
              ),
              onPressed: p.cycleRepeat,
            ),
          ],
        ),
      ],
    );
  }
}

/// Play/pause that morphs between the two glyphs.
class PlayButton extends ConsumerStatefulWidget {
  const PlayButton({super.key, required this.playing, required this.onTap, this.size = 56});
  final bool playing;
  final VoidCallback onTap;
  final double size;

  @override
  ConsumerState<PlayButton> createState() => _PlayButtonState();
}

class _PlayButtonState extends ConsumerState<PlayButton> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 260), value: widget.playing ? 1 : 0);
  bool _down = false;

  @override
  void didUpdateWidget(PlayButton old) {
    super.didUpdateWidget(old);
    widget.playing ? _c.forward() : _c.reverse();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(themeProvider);
    return GestureDetector(
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) {
        setState(() => _down = false);
        widget.onTap();
      },
      child: AnimatedScale(
        scale: _down ? .9 : 1,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutBack,
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(color: t.accent, borderRadius: BorderRadius.circular(t.radius == 0 ? 0 : widget.size / 2)),
          child: Center(
            child: AnimatedIcon(icon: AnimatedIcons.play_pause, progress: _c, color: t.onAccent, size: widget.size * .48),
          ),
        ),
      ),
    );
  }
}

/// The record spins while playing. Drag it around like a turntable to scrub.
class _SpinRecord extends ConsumerStatefulWidget {
  const _SpinRecord({required this.track, required this.playing});
  final Track track;
  final bool playing;

  @override
  ConsumerState<_SpinRecord> createState() => _SpinRecordState();
}

class _SpinRecordState extends ConsumerState<_SpinRecord> with SingleTickerProviderStateMixin {
  /// 33⅓ rpm → 1.8 s per turn.
  late final _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));
  double _dragAngle = 0;
  double? _lastAngle;
  Duration _dragStartPos = Duration.zero;
  static const _secondsPerTurn = 8.0;

  bool get _shouldSpin => widget.playing && ref.read(motionProvider) && ref.read(spinProvider);

  void _syncSpin() {
    if (_shouldSpin && !_spin.isAnimating && _lastAngle == null) {
      _spin.repeat();
    } else if (!_shouldSpin) {
      _spin.stop();
    }
  }

  @override
  void initState() {
    super.initState();
    _syncSpin();
  }

  @override
  void didUpdateWidget(_SpinRecord old) {
    super.didUpdateWidget(old);
    _syncSpin();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  double _angle(Offset local, double size) => math.atan2(local.dy - size / 2, local.dx - size / 2);

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(themeProvider);
    ref.listen(motionProvider, (_, _) => _syncSpin());
    ref.listen(spinProvider, (_, _) => _syncSpin());
    return LayoutBuilder(
      builder: (context, c) {
        // The song's cover is the hero; the record slides out from behind it while playing.
        final spread = c.maxWidth < 520 ? 1.18 : 1.36;
        final sleeve = (math.min(c.maxWidth / spread, c.maxHeight) * .94).clamp(150.0, 440.0);
        final size = sleeve * .94;
        final out = widget.playing || _lastAngle != null;
        return Center(
          child: SizedBox(
            width: sleeve * spread,
            height: sleeve,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 650),
                  curve: Curves.easeOutBack,
                  left: out ? sleeve * (spread - 1) * 1.1 : sleeve * .06,
                  top: (sleeve - size) / 2,
                  child: GestureDetector(
                    onPanStart: (d) {
                      _spin.stop();
                      _lastAngle = _angle(d.localPosition, size);
                      _dragAngle = 0;
                      _dragStartPos = ref.read(playerProvider.notifier).player.state.position;
                    },
                    onPanUpdate: (d) {
                      final a = _angle(d.localPosition, size);
                      var delta = a - _lastAngle!;
                      if (delta > math.pi) delta -= 2 * math.pi;
                      if (delta < -math.pi) delta += 2 * math.pi;
                      _lastAngle = a;
                      setState(() => _dragAngle += delta);
                      if ((_dragAngle / (math.pi / 4)).floor() != ((_dragAngle - delta) / (math.pi / 4)).floor()) {
                        HapticFeedback.selectionClick();
                      }
                    },
                    onPanEnd: (_) {
                      final secs = _dragAngle / (2 * math.pi) * _secondsPerTurn;
                      var target = _dragStartPos + Duration(milliseconds: (secs * 1000).round());
                      if (target < Duration.zero) target = Duration.zero;
                      ref.read(playerProvider.notifier).seek(target);
                      _lastAngle = null;
                      _syncSpin();
                    },
                    child: AnimatedBuilder(
                      animation: _spin,
                      builder: (_, child) => Transform.rotate(angle: _spin.value * 2 * math.pi + _dragAngle, child: child),
                      child: RepaintBoundary(child: _Record(size: size, art: widget.track.artPath, theme: t)),
                    ),
                  ),
                ),
                _BeatGlow(theme: t, radius: t.radius * .7, child: _Sleeve(art: widget.track.artPath, size: sleeve, theme: t)),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The album cover, large, like a record sleeve.
/// The cover breathes with the song: a soft accent halo that swells with loudness
/// and a tiny bump on every beat.
class _BeatGlow extends ConsumerWidget {
  const _BeatGlow({required this.theme, required this.radius, required this.child});
  final LumoraTheme theme;
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final art = RepaintBoundary(child: child);
    if (!ref.watch(motionProvider) || !ref.watch(reactiveProvider)) return art;
    final pulse = ref.watch(pulseProvider);
    // The blurred halo is painted once and cached; each beat only changes its
    // opacity and the scale, which the GPU composites without re-blurring.
    final halo = RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [BoxShadow(color: theme.accent.withValues(alpha: .6), blurRadius: 60, spreadRadius: 6)],
        ),
      ),
    );
    return ValueListenableBuilder<PulseValue>(
      valueListenable: pulse,
      builder: (_, p, _) => Transform.scale(
        scale: 1 + p.beat * .018,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(child: Opacity(opacity: (p.level * .75 + p.beat * .3).clamp(0.0, 1.0), child: halo)),
            art,
          ],
        ),
      ),
    );
  }
}

class _Sleeve extends StatelessWidget {
  const _Sleeve({required this.art, required this.size, required this.theme});
  final String? art;
  final double size;
  final LumoraTheme theme;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(theme.radius * .7),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: theme.isDark ? .55 : .25),
          blurRadius: 40,
          offset: const Offset(0, 18),
        ),
      ],
    ),
    child: AnimatedSwitcher(
      duration: const Duration(milliseconds: 520),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: ScaleTransition(scale: Tween(begin: .96, end: 1.0).animate(a), child: child),
      ),
      child: Artwork(key: ValueKey(art), path: art, size: size, radius: theme.radius * .7),
    ),
  );
}

class _Record extends StatelessWidget {
  const _Record({required this.size, required this.art, required this.theme});
  final double size;
  final String? art;
  final LumoraTheme theme;

  @override
  Widget build(BuildContext context) {
    final vinyl = theme.isDark ? const Color(0xFF0B0A09) : const Color(0xFF1A1816);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: vinyl,
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .45), blurRadius: 30, offset: const Offset(0, 14))],
            ),
          ),
          CustomPaint(size: Size.square(size), painter: _Grooves()),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 500),
            child: ClipOval(
              key: ValueKey(art),
              child: Artwork(path: art, size: size * .36, radius: 0),
            ),
          ),
          Container(
            width: size * .035,
            height: size * .035,
            decoration: BoxDecoration(shape: BoxShape.circle, color: theme.bg),
          ),
        ],
      ),
    );
  }
}

class _Grooves extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final c = s.center(Offset.zero);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .6;
    for (var r = s.width * .23; r < s.width * .49; r += 3.2) {
      p.color = Colors.white.withValues(alpha: .035 + ((r * 7) % 5) / 160);
      canvas.drawCircle(c, r, p);
    }
    // the sheen that makes it read as vinyl while it turns
    final sheen = Paint()
      ..shader = SweepGradient(
        colors: [
          Colors.white.withValues(alpha: 0),
          Colors.white.withValues(alpha: .07),
          Colors.white.withValues(alpha: 0),
          Colors.white.withValues(alpha: 0),
          Colors.white.withValues(alpha: .07),
          Colors.white.withValues(alpha: 0),
        ],
        stops: const [0, .12, .25, .5, .62, .75],
      ).createShader(Rect.fromCircle(center: c, radius: s.width / 2));
    canvas.drawCircle(c, s.width * .49, sheen);
  }

  @override
  bool shouldRepaint(_) => false;
}
