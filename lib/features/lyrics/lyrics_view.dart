import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/player.dart';
import '../../data/db.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/art.dart';
import 'lrc.dart';

final lyricsProvider = FutureProvider.autoDispose.family<Lyrics?, String>((ref, path) => loadLyrics(path));

/// Per-track timing nudge, saved so you only fix a file once.
final lyricOffsetProvider = StateProvider.family<int, String>((ref, path) => ref.read(prefsProvider).getInt('lrc_off:$path') ?? 0);

class LyricsView extends ConsumerWidget {
  const LyricsView({super.key, required this.track});
  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    return ref
        .watch(lyricsProvider(track.path))
        .when(
          loading: () => const SizedBox.shrink(),
          error: (_, _) => const SizedBox.shrink(),
          data: (l) => l == null
              ? EmptyState(
                  art: 'no_lyrics',
                  title: 'No lyrics yet',
                  body: 'Put a .lrc file with the same name next to this song, or embed lyrics in its tags, and they will appear here.',
                )
              : Column(
                  children: [
                    Expanded(
                      child: _Lines(lyrics: l, track: track),
                    ),
                    if (l.synced) _OffsetBar(path: track.path, color: t.textDim),
                  ],
                ),
        );
  }
}

class _OffsetBar extends ConsumerWidget {
  const _OffsetBar({required this.path, required this.color});
  final String path;
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final off = ref.watch(lyricOffsetProvider(path));
    void set(int v) {
      ref.read(lyricOffsetProvider(path).notifier).state = v;
      ref.read(prefsProvider).setInt('lrc_off:$path', v);
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          tooltip: 'Lyrics earlier',
          icon: Icon(Icons.remove, size: 18, color: color),
          onPressed: () => set(off - 250),
        ),
        Text('Sync ${off >= 0 ? '+' : ''}${(off / 1000).toStringAsFixed(2)} s', style: TextStyle(color: color, fontSize: 12)),
        IconButton(
          tooltip: 'Lyrics later',
          icon: Icon(Icons.add, size: 18, color: color),
          onPressed: () => set(off + 250),
        ),
      ],
    );
  }
}

class _Lines extends ConsumerStatefulWidget {
  const _Lines({required this.lyrics, required this.track});
  final Lyrics lyrics;
  final Track track;

  @override
  ConsumerState<_Lines> createState() => _LinesState();
}

class _LinesState extends ConsumerState<_Lines> {
  late List<GlobalKey> _keys = _make();
  int _active = -1;

  List<GlobalKey> _make() => List.generate(widget.lyrics.lines.length, (_) => GlobalKey());

  @override
  void didUpdateWidget(_Lines old) {
    super.didUpdateWidget(old);
    if (old.lyrics != widget.lyrics) {
      _keys = _make();
      _active = -1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(themeProvider);
    final l = widget.lyrics;
    final off = ref.watch(lyricOffsetProvider(widget.track.path));
    // Rebuild only when the active line changes, not on every position tick.
    final idx = l.synced
        ? ref.watch(positionProvider.select((v) => l.indexAt((v.value ?? Duration.zero) - Duration(milliseconds: off))))
        : -1;
    if (idx != _active && idx >= 0) {
      _active = idx;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _keys[idx].currentContext;
        if (c != null) Scrollable.ensureVisible(c, alignment: .4, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
      });
    }

    return ShaderMask(
      shaderCallback: (r) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.transparent, Colors.black, Colors.black, Colors.transparent],
        stops: [0, .12, .88, 1],
      ).createShader(r),
      blendMode: BlendMode.dstIn,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 120, horizontal: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < l.lines.length; i++)
              GestureDetector(
                key: _keys[i],
                behavior: HitTestBehavior.opaque,
                onTap: l.synced ? () => ref.read(playerProvider.notifier).seek(l.lines[i].start + Duration(milliseconds: off)) : null,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 300),
                  opacity: !l.synced || i == idx ? 1 : (i < idx ? .35 : .5),
                  child: AnimatedScale(
                    duration: const Duration(milliseconds: 350),
                    curve: Curves.easeOutBack,
                    scale: i == idx ? 1.0 : .94,
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      child: i == idx && l.lines[i].words.isNotEmpty
                          ? _Karaoke(
                              line: l.lines[i],
                              offsetMs: off,
                              base: t.display(26, color: t.textDim),
                              lit: t.display(26, color: t.accent),
                            )
                          : Text(
                              l.lines[i].text.isEmpty ? '♪' : l.lines[i].text,
                              style: t.display(26, color: i == idx ? t.accent : t.text),
                            ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Enhanced-LRC words fill in as they are sung.
/// Only this line follows the live position, and only rebuilds when a word lights up.
class _Karaoke extends ConsumerWidget {
  const _Karaoke({required this.line, required this.offsetMs, required this.base, required this.lit});
  final LyricLine line;
  final int offsetMs;
  final TextStyle base, lit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lit0 = ref.watch(positionProvider.select((v) {
      final pos = (v.value ?? Duration.zero) - Duration(milliseconds: offsetMs);
      return line.words.where((w) => w.start <= pos).length;
    }));
    return Text.rich(
      TextSpan(
        children: [for (var i = 0; i < line.words.length; i++) TextSpan(text: line.words[i].text, style: i < lit0 ? lit : base)],
      ),
    );
  }
}
