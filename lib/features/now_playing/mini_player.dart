import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/player.dart';
import '../../core/volume.dart';
import '../../online/controller.dart';
import '../../widgets/focus_tap.dart';
import '../../widgets/live_bars.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/art.dart';
import 'now_playing.dart';

/// Docked player. Tap to open Now Playing; swipe sideways to skip.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final s = ref.watch(playerProvider);
    final track = s.current;
    final p = ref.read(playerProvider.notifier);

    return AnimatedSize(
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
      child: track == null
          ? const SizedBox(width: double.infinity)
          : GestureDetector(
              key: const ValueKey('mini-player'),
              onTap: () => Navigator.of(context).push(NowPlayingScreen.route()),
              onHorizontalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                if (v < -400) p.next();
                if (v > 400) p.previous();
              },
              onVerticalDragEnd: (d) {
                if ((d.primaryVelocity ?? 0) < -400) Navigator.of(context).push(NowPlayingScreen.route());
              },
              // Reachable from a TV remote too: OK opens Now Playing.
              child: FocusTap(
                onTap: () => Navigator.of(context).push(NowPlayingScreen.route()),
                radius: t.radius,
                color: t.accent,
                child: Container(
                  margin: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                  decoration: BoxDecoration(
                    color: t.surfaceAlt,
                    borderRadius: t.borderRadius,
                    border: t.borderWidth > 0 ? Border.all(color: t.textDim.withValues(alpha: .5), width: t.borderWidth) : null,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: t.isDark ? .35 : .1),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 300),
                              child: Artwork(key: ValueKey(track.artPath), path: track.artPath, size: 46),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      LiveBars(color: t.accent, playing: s.playing, size: 12),
                                      const SizedBox(width: 7),
                                      Expanded(
                                        child: Text(
                                          track.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(color: t.text, fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                    ],
                                  ),
                                  Text(
                                    track.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: t.textDim, fontSize: 12.5),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Previous',
                              icon: Icon(Icons.skip_previous_rounded, color: t.text),
                              onPressed: p.previous,
                            ),
                            PlayButton(playing: s.playing, size: 42, onTap: p.toggle),
                            IconButton(
                              tooltip: 'Next',
                              icon: Icon(Icons.skip_next_rounded, color: t.text),
                              onPressed: p.next,
                            ),
                            if (MediaQuery.sizeOf(context).width >= 760) ...[const SizedBox(width: 8), VolumeControl(theme: t, width: 110)],
                          ],
                        ),
                      ),
                      _Progress(
                        color: t.accent,
                        track: t.textDim.withValues(alpha: .15),
                        durationMs: s.duration.inMilliseconds,
                        stream: onlineFor(track.path) != null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class _Progress extends ConsumerWidget {
  const _Progress({required this.color, required this.track, required this.durationMs, required this.stream});
  final Color color, track;
  final int durationMs;

  /// The song playing is online: it may be waiting for the network.
  final bool stream;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // An online song getting ready to play (tapped in Online), or the one playing
    // waiting for its connection: the line runs to show something is happening.
    // Only once Online has been opened: watching it would start it (and its tool check).
    final preparing = ref.exists(onlineProvider) && ref.watch(onlineProvider.select((o) => o.loading.isNotEmpty));
    final waiting = stream && (ref.watch(bufferingProvider).value ?? false);
    final pos = ref.watch(positionProvider).value ?? Duration.zero;
    final f = durationMs <= 0 ? 0.0 : (pos.inMilliseconds / durationMs).clamp(0.0, 1.0);
    return SizedBox(
      height: 2.5,
      child: LinearProgressIndicator(value: preparing || waiting ? null : f, color: color, backgroundColor: track),
    );
  }
}
