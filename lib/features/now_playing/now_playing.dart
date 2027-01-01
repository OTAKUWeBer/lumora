import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/device.dart';
import '../../core/player.dart';
import '../../core/volume.dart';
import '../../online/controller.dart';
import '../../core/pulse.dart';
import '../../data/db.dart';
import '../../data/providers.dart';
import '../../theme/backdrop.dart';
import '../../theme/lumora_theme.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/focus_tap.dart';
import '../../widgets/art.dart';
import '../lyrics/lyrics_view.dart';
import '../../core/sleep.dart';
import '../../core/sound.dart';
import 'extras.dart';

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
    final p = ref.read(playerProvider.notifier);
    final volume = ref.read(volumeProvider.notifier);

    final record = _SpinRecord(track: track, playing: s.playing);
    final info = _Info(track: track, theme: t);
    final controls = _Controls(state: s, theme: t, wide: wide);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ThemedBackdrop(
        theme: t,
        child: SafeArea(
          child: CallbackShortcuts(
            // This screen is a route of its own, so the library's Ctrl shortcuts don't reach
            // it: they are repeated here, along with plain keys for the usual player moves.
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
              const SingleActivator(LogicalKeyboardKey.keyL): () => setState(() => _lyrics = !_lyrics),
              const SingleActivator(LogicalKeyboardKey.space): p.toggle,
              const SingleActivator(LogicalKeyboardKey.keyK): p.toggle,
              // On a TV the arrows belong to the remote's moving between buttons.
              if (!Device.tv) ...{
                const SingleActivator(LogicalKeyboardKey.arrowRight): () => p.seekBy(const Duration(seconds: 10)),
                const SingleActivator(LogicalKeyboardKey.arrowLeft): () => p.seekBy(const Duration(seconds: -10)),
                const SingleActivator(LogicalKeyboardKey.arrowUp): () => volume.nudge(.05),
                const SingleActivator(LogicalKeyboardKey.arrowDown): () => volume.nudge(-.05),
              },
              const SingleActivator(LogicalKeyboardKey.arrowRight, shift: true): p.next,
              const SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true): p.previous,
              const SingleActivator(LogicalKeyboardKey.keyM): volume.toggleMute,
              const SingleActivator(LogicalKeyboardKey.keyS): p.toggleShuffle,
              const SingleActivator(LogicalKeyboardKey.keyR): p.cycleRepeat,
              const SingleActivator(LogicalKeyboardKey.keyQ): () => showUpNext(context),
              const SingleActivator(LogicalKeyboardKey.space, control: true): p.toggle,
              const SingleActivator(LogicalKeyboardKey.arrowRight, control: true): p.next,
              const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true): p.previous,
              const SingleActivator(LogicalKeyboardKey.arrowUp, control: true): () => volume.nudge(.05),
              const SingleActivator(LogicalKeyboardKey.arrowDown, control: true): () => volume.nudge(-.05),
              const SingleActivator(LogicalKeyboardKey.keyM, control: true): volume.toggleMute,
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
                          // Desktop: record on the left; title (and lyrics) on the right;
                          // every control in one bar along the bottom.
                          ? Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 48),
                              child: Row(
                                children: [
                                  Expanded(child: Center(child: record)),
                                  const SizedBox(width: 40),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        if (_lyrics) const SizedBox(height: 8),
                                        info,
                                        if (_lyrics) ...[const SizedBox(height: 8), Expanded(child: LyricsView(track: track))],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 24),
                              child: Column(
                                children: [
                                  Expanded(
                                    child: AnimatedSwitcher(
                                      duration: const Duration(milliseconds: 350),
                                      child: _lyrics ? LyricsView(key: const ValueKey('l'), track: track) : Center(key: const ValueKey('r'), child: record),
                                    ),
                                  ),
                                  info,
                                ],
                              ),
                            ),
                    ),
                    Padding(
                      padding: wide ? const EdgeInsets.fromLTRB(40, 8, 40, 20) : const EdgeInsets.fromLTRB(16, 10, 16, 16),
                      child: Center(
                        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1100), child: controls),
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

class _TopBar extends ConsumerWidget {
  const _TopBar({required this.theme, required this.lyrics, required this.onLyrics});
  final LumoraTheme theme;
  final bool lyrics;
  final VoidCallback onLyrics;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Close (Esc)',
          icon: Icon(Icons.keyboard_arrow_down_rounded, color: theme.text, size: 30),
          onPressed: () => Navigator.pop(context),
        ),
        IconButton(
          tooltip: 'Sleep timer',
          icon: Icon(Icons.bedtime_outlined, color: ref.watch(sleepProvider).on ? theme.accent : theme.text, size: 22),
          onPressed: () => showSleepTimer(context),
        ),
        // The title takes what room is left, so the bar fits any width: it shrinks a little
        // on a narrow phone, and is left out when there is no room for it at all.
        Expanded(
          child: LayoutBuilder(
            builder: (_, c) => c.maxWidth < 54 + 70
                ? const SizedBox.shrink()
                : Padding(
                    // The buttons on the right take 54 more than those on the left: this keeps the title centred.
                    padding: const EdgeInsets.only(left: 54),
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'NOW PLAYING',
                          maxLines: 1,
                          style: TextStyle(color: theme.textDim, fontSize: 11, letterSpacing: 2.4, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
          ),
        ),
        IconButton(
          tooltip: 'Sound: speed, equalizer, fades',
          icon: Icon(
            Icons.tune_rounded,
            color: (() {
              final s = ref.watch(soundProvider);
              return s.speed != 1 || s.eqOn || s.fade > 0 ? theme.accent : theme.text;
            })(),
            size: 22,
          ),
          onPressed: () => showSound(context),
        ),
        IconButton(
          tooltip: 'Up next',
          icon: Icon(Icons.queue_music_rounded, color: theme.text, size: 24),
          onPressed: () => showUpNext(context),
        ),
        _LyricsButton(theme: theme, on: lyrics, onTap: onLyrics),
      ],
    ),
  );
}

/// Lyrics are what people open most, so this one button sits on a gold disc,
/// with a sing-along microphone.
class _LyricsButton extends StatelessWidget {
  const _LyricsButton({required this.theme, required this.on, required this.onTap});
  final LumoraTheme theme;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: on ? 'Hide lyrics (L)' : 'Lyrics (L)',
    onPressed: onTap,
    icon: AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: on ? theme.accent : Color.alphaBlend(theme.accent.withValues(alpha: .16), theme.bg),
        border: Border.all(color: theme.accent.withValues(alpha: on ? 1 : .5)),
      ),
      // The grille is cut in the disc's colour.
      child: CustomPaint(
        painter: _MicPainter(on ? theme.onAccent : theme.accent, on ? theme.accent : Color.alphaBlend(theme.accent.withValues(alpha: .16), theme.bg)),
      ),
    ),
  );
}

/// A handheld microphone tilted to the right: solid head with grille lines, a collar, a tapered handle.
class _MicPainter extends CustomPainter {
  const _MicPainter(this.color, this.cut);
  final Color color;

  /// The disc's colour, for the grille lines cut into the head.
  final Color cut;

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 38; // drawn on a 38-unit grid, the disc's size
    final head = Offset(22 * u, 15.5 * u);
    final r = 5.6 * u;
    const along = Offset(-0.7071, 0.7071); // from the head down the handle
    const across = Offset(0.7071, 0.7071);
    final fill = Paint()..color = color;
    Offset pt(double t, double w) => head + along * t + across * w;
    Path quad(double t0, double w0, double t1, double w1) => Path()
      ..moveTo(pt(t0, w0).dx, pt(t0, w0).dy)
      ..lineTo(pt(t1, w1).dx, pt(t1, w1).dy)
      ..lineTo(pt(t1, -w1).dx, pt(t1, -w1).dy)
      ..lineTo(pt(t0, -w0).dx, pt(t0, -w0).dy)
      ..close();

    canvas.drawCircle(head, r, fill);
    final grille = Paint()
      ..color = cut
      ..strokeWidth = 1.1 * u;
    for (final t in [-1.9 * u, 1.9 * u]) {
      final half = math.sqrt(r * r - t * t) - .6 * u;
      canvas.drawLine(head + along * t + across * half, head + along * t - across * half, grille);
    }
    canvas.drawPath(quad(r + .9 * u, 3.3 * u, r + 2.6 * u, 3.3 * u), fill); // collar
    canvas.drawPath(quad(r + 3.4 * u, 2.4 * u, r + 12.5 * u, 1.5 * u), fill); // handle
    canvas.drawCircle(pt(r + 12.5 * u, 0), 1.5 * u, fill);
  }

  @override
  bool shouldRepaint(_MicPainter old) => old.color != color || old.cut != cut;
}

class _Info extends ConsumerWidget {
  const _Info({required this.track, required this.theme});
  final Track track;
  final LumoraTheme theme;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Only this song's heart: not a rebuild whenever anything in the library changes.
    final favorite = ref.watch(
      tracksProvider.select((v) {
        for (final x in v.value ?? const <Track>[]) {
          if (x.id == track.id) return x.favorite;
        }
        return track.favorite;
      }),
    );
    Track live() => ref.read(tracksProvider).value?.firstWhere((x) => x.id == track.id, orElse: () => track) ?? track;
    final online = onlineFor(track.path);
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
        if (online != null)
          // A streamed song is not in the library, so it can't be a favourite yet:
          // offer to keep it instead.
          Builder(
            builder: (context) {
              final job = ref.watch(onlineProvider.select((s) => s.jobs[online.url]));
              return switch (job?.state) {
                JobState.done => Tooltip(
                  message: 'In your library',
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Icon(Icons.check_circle_rounded, color: theme.accent, size: 26),
                  ),
                ),
                JobState.queued || JobState.working => const Padding(
                  padding: EdgeInsets.all(11),
                  child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
                ),
                _ => IconButton(
                  iconSize: 26,
                  tooltip: 'Download to your library',
                  icon: Icon(Icons.download_rounded, color: theme.textDim),
                  onPressed: () => ref.read(onlineProvider.notifier).download(online),
                ),
              };
            },
          )
        else
          IconButton(
            iconSize: 26,
            tooltip: favorite ? 'Remove from favourites' : 'Add to favourites',
            icon: Icon(favorite ? Icons.favorite : Icons.favorite_border, color: favorite ? theme.accent : theme.textDim),
            onPressed: () => ref.read(dbProvider).toggleFavorite(live()),
          ).animate(key: ValueKey(favorite)).scale(begin: const Offset(.7, .7), duration: 300.ms, curve: Curves.easeOutBack),
      ],
    );
  }
}

/// Dragging previews the time and seeks once on release, instead of firing a seek
/// for every pixel (which makes libmpv stutter). Only this bar rebuilds on position ticks.
class _SeekBar extends ConsumerStatefulWidget {
  const _SeekBar({required this.duration, required this.theme, this.stream = false, this.inline = false});
  final Duration duration;
  final LumoraTheme theme;

  /// An online song: the bar also shows how much of it has loaded.
  final bool stream;

  /// Times on either side of the bar (desktop) instead of underneath it.
  final bool inline;

  @override
  ConsumerState<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends ConsumerState<_SeekBar> {
  double? _drag;

  /// Where a seek was asked to go. Shown until the player reports being there, so the
  /// thumb doesn't jump back to the old spot for a moment after letting go.
  double? _target;
  Timer? _targetEnd;

  @override
  void dispose() {
    _targetEnd?.cancel();
    super.dispose();
  }

  void _seek(double v) {
    ref.read(playerProvider.notifier).seek(Duration(milliseconds: v.round()));
    _targetEnd?.cancel();
    // An online song may take a while to get there: give up waiting after a few seconds.
    _targetEnd = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _target = null);
    });
    setState(() {
      _drag = null;
      _target = v;
    });
  }

  @override
  Widget build(BuildContext context) {
    final dur = widget.duration;
    final max = dur.inMilliseconds.toDouble().clamp(1.0, double.infinity);
    final live = (ref.watch(positionProvider).value ?? Duration.zero).inMilliseconds.toDouble();
    if (_target != null && (live - _target!).abs() < 1000) {
      _target = null; // arrived: follow the player again
      _targetEnd?.cancel();
    }
    final shown = (_drag ?? _target ?? live).clamp(0.0, max);
    final pos = Duration(milliseconds: shown.round());
    final left = dur - pos;
    final loaded = widget.stream ? (ref.watch(bufferedProvider).value ?? Duration.zero).inMilliseconds.toDouble().clamp(0.0, max) : null;
    final slider = SliderTheme(
      data: SliderTheme.of(context).copyWith(secondaryActiveTrackColor: widget.theme.textDim.withValues(alpha: .45)),
      child: Slider(
        value: shown,
        max: max,
        secondaryTrackValue: loaded,
        semanticFormatterCallback: (v) => '${fmt(Duration(milliseconds: v.round()))} of ${fmt(dur)}',
        onChanged: (v) => setState(() => _drag = v),
        onChangeEnd: _seek,
      ),
    );
    final elapsed = fmt(pos);
    final remaining = '-${fmt(left.isNegative ? Duration.zero : left)}';
    if (widget.inline) {
      return Row(
        children: [
          SizedBox(
            width: 52,
            child: Text(elapsed, textAlign: TextAlign.right, style: widget.theme.mono(12)),
          ),
          Expanded(child: slider),
          SizedBox(width: 52, child: Text(remaining, style: widget.theme.mono(12))),
        ],
      );
    }
    return Column(
      children: [
        slider,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Row(
            children: [
              Text(elapsed, style: widget.theme.mono(12)),
              const Spacer(),
              Text(remaining, style: widget.theme.mono(12)),
            ],
          ),
        ),
      ],
    );
  }
}

/// The control bar. Desktop: seek bar across the bottom, then shuffle/repeat on the
/// left, transport in the middle and volume on the right. Phone: stacked, with the
/// volume slider as the last row.
class _Controls extends ConsumerWidget {
  const _Controls({required this.state, required this.theme, required this.wide});
  final NowState state;
  final LumoraTheme theme;
  final bool wide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.read(playerProvider.notifier);
    final stream = onlineFor(state.current?.path ?? '') != null;
    final shuffle = IconButton(
      tooltip: 'Shuffle',
      icon: Icon(Icons.shuffle_rounded, color: state.shuffle ? theme.accent : theme.textDim),
      onPressed: p.toggleShuffle,
    );
    final repeat = IconButton(
      tooltip: 'Repeat',
      icon: Icon(
        state.repeat == RepeatMode2.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
        color: state.repeat == RepeatMode2.off ? theme.textDim : theme.accent,
      ),
      onPressed: p.cycleRepeat,
    );
    final prev = IconButton(
      tooltip: 'Previous',
      iconSize: 34,
      icon: Icon(Icons.skip_previous_rounded, color: theme.text),
      onPressed: p.previous,
    );
    final next = IconButton(
      tooltip: 'Next',
      iconSize: 34,
      icon: Icon(Icons.skip_next_rounded, color: theme.text),
      onPressed: p.next,
    );

    if (wide) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SeekBar(duration: state.duration, theme: theme, stream: stream, inline: true),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(child: Row(children: [shuffle, const SizedBox(width: 4), repeat])),
              prev,
              const SizedBox(width: 14),
              PlayButton(playing: state.playing, size: 64, onTap: p.toggle),
              const SizedBox(width: 14),
              next,
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: VolumeControl(theme: theme, width: 140),
                ),
              ),
            ],
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _SeekBar(duration: state.duration, theme: theme, stream: stream),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            shuffle,
            prev,
            PlayButton(playing: state.playing, size: 68, onTap: p.toggle),
            next,
            repeat,
          ],
        ),
        const SizedBox(height: 4),
        LayoutBuilder(
          builder: (_, c) => VolumeControl(theme: theme, width: (c.maxWidth - 72).clamp(80, 300).toDouble()),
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

  /// Waiting for audio for longer than a blink (an online song loading, a slow connection).
  /// Opening a file waits a few milliseconds too: that never shows.
  bool _waiting = false;
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    ref.listenManual<AsyncValue<bool>>(bufferingProvider, (_, b) {
      _wait?.cancel();
      if (b.value ?? false) {
        _wait = Timer(const Duration(milliseconds: 400), () {
          if (mounted) setState(() => _waiting = true);
        });
      } else if (_waiting) {
        setState(() => _waiting = false);
      }
    }, fireImmediately: true);
  }

  @override
  void didUpdateWidget(PlayButton old) {
    super.didUpdateWidget(old);
    widget.playing ? _c.forward() : _c.reverse();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(themeProvider);
    final spinner = widget.playing && _waiting;
    return Semantics(
      button: true,
      label: widget.playing ? 'Pause' : 'Play',
      onTap: widget.onTap,
      excludeSemantics: true,
      child: FocusTap(
        onTap: widget.onTap,
        radius: t.radius == 0 ? 0 : widget.size / 2,
        color: t.text,
        child: GestureDetector(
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
              child: Stack(
                alignment: Alignment.center,
                children: [
                  AnimatedIcon(icon: AnimatedIcons.play_pause, progress: _c, color: t.onAccent, size: widget.size * .48),
                  // Waiting for the audio: a ring turns around the glyph.
                  if (spinner)
                    SizedBox.square(
                      dimension: widget.size * .82,
                      child: CircularProgressIndicator(strokeWidth: widget.size > 50 ? 2.5 : 2, color: t.onAccent.withValues(alpha: .7)),
                    ),
                ],
              ),
            ),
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
                      child: RepaintBoundary(
                        child: _Record(size: size, art: widget.track.artPath, theme: t),
                      ),
                    ),
                  ),
                ),
                // Swipe the cover sideways to skip, like the mini player (the record scrubs).
                GestureDetector(
                  onHorizontalDragEnd: (d) {
                    final v = d.primaryVelocity ?? 0;
                    final p = ref.read(playerProvider.notifier);
                    if (v < -350) p.next();
                    if (v > 350) p.previous();
                  },
                  child: _BeatGlow(
                    theme: t,
                    radius: t.radius * .7,
                    child: _Sleeve(art: widget.track.artPath, size: sleeve, theme: t),
                  ),
                ),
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
    if (!theme.beatSync || !ref.watch(motionProvider) || !ref.watch(reactiveProvider)) {
      return art;
    }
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
            Positioned.fill(
              child: Opacity(opacity: (p.level * .75 + p.beat * .3).clamp(0.0, 1.0), child: halo),
            ),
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
