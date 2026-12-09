import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/player.dart';
import '../../core/pulse.dart';
import '../../data/db.dart';
import '../../online/controller.dart';
import '../../online/online.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/art.dart';
import 'lrc.dart';

final lyricsProvider = FutureProvider.autoDispose.family<Lyrics?, String>((ref, path) async {
  final online = onlineFor(path);
  if (online == null) return loadLyrics(path);
  final text = await lyricsOnline(online.videoId);
  if (text == null || text.trim().isEmpty) return null;
  final l = parseLrc(text);
  return l.lines.isEmpty ? null : l;
});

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
                      child: i == idx && l.lines[i].text.trim().isNotEmpty
                          ? _Karaoke(
                              key: ValueKey(i),
                              units: _units(l, i),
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

/// One sung unit: a word, or a single character in scripts written without spaces.
class _Unit {
  const _Unit(this.text, this.start, this.end, {required this.space});
  final String text;
  final Duration start, end;
  final bool space; // a space follows it
}

final _cjk = RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff\uac00-\ud7af\uff66-\uff9f]');

/// Timed units for line [i]: the file's own word timings when it has them
/// (enhanced LRC), otherwise spread over the line by length, the way it is sung.
List<_Unit> _units(Lyrics l, int i) {
  final line = l.lines[i];
  // The next line starting is a hard stop; otherwise a line can't outlast a long pause.
  final next = i + 1 < l.lines.length ? l.lines[i + 1].start : line.start + const Duration(seconds: 30);
  Duration clampEnd(Duration end, Duration from) => end > next ? (next > from ? next : from) : end;
  if (line.words.isNotEmpty) {
    // Real word timings: each word lasts until the next one starts, and the last one
    // about as long as it takes to say, not until the next line.
    return [
      for (var k = 0; k < line.words.length; k++)
        _Unit(
          line.words[k].text.trimRight(),
          line.words[k].start,
          k + 1 < line.words.length
              ? line.words[k + 1].start
              : clampEnd(
                  line.words[k].start + Duration(milliseconds: math.max(400, line.words[k].text.trim().length * 120)),
                  line.words[k].start,
                ),
          space: line.words[k].text.endsWith(' ') || line.words[k].text.endsWith('\t'),
        ),
    ];
  }
  // Split into words, and CJK into single characters.
  final parts = <(String, bool)>[];
  for (final m in RegExp(r'\S+').allMatches(line.text)) {
    final w = m.group(0)!;
    if (_cjk.hasMatch(w)) {
      final buf = StringBuffer();
      for (final ch in w.runes.map(String.fromCharCode)) {
        if (_cjk.hasMatch(ch)) {
          if (buf.isNotEmpty) parts.add((buf.toString(), false));
          buf.clear();
          parts.add((ch, false));
        } else {
          buf.write(ch);
        }
      }
      if (buf.isNotEmpty) parts.add((buf.toString(), false));
      parts[parts.length - 1] = (parts.last.$1, true);
    } else {
      parts.add((w, true));
    }
  }
  if (parts.isEmpty) return const [];
  // Only the line's start is known. Sing it at a natural pace (about 0.45 s a word,
  // 0.3 s a CJK character, never under 1.8 s) and stop early if the next line comes
  // first. Stretching it over the whole gap made words light up late.
  var cjkChars = 0, words = 0;
  for (final (w, _) in parts) {
    if (_cjk.hasMatch(w)) {
      cjkChars++;
    } else {
      words++;
    }
  }
  final paceMs = math.max(1800, words * 450 + cjkChars * 300 + 800);
  final sungMs = math.max(1, clampEnd(line.start + Duration(milliseconds: paceMs), line.start).inMilliseconds - line.start.inMilliseconds).toDouble();
  final chars = parts.fold<int>(0, (n, x) => n + x.$1.length + (x.$2 ? 1 : 0));
  final out = <_Unit>[];
  var at = 0.0;
  for (final (w, sp) in parts) {
    final len = sungMs * (w.length + (sp ? 1 : 0)) / chars;
    out.add(_Unit(w, line.start + Duration(milliseconds: at.round()), line.start + Duration(milliseconds: (at + len).round()), space: sp));
    at += len;
  }
  return out;
}

/// The line being sung: each word fills with the accent colour as it is sung, with a
/// soft moving edge and a small lift on the current word. Runs off a ticker that
/// extrapolates between the player's position updates, so the sweep is smooth.
class _Karaoke extends ConsumerStatefulWidget {
  const _Karaoke({super.key, required this.units, required this.offsetMs, required this.base, required this.lit});
  final List<_Unit> units;
  final int offsetMs;
  final TextStyle base, lit;

  @override
  ConsumerState<_Karaoke> createState() => _KaraokeState();
}

class _KaraokeState extends ConsumerState<_Karaoke> with SingleTickerProviderStateMixin {
  late final _ticker = createTicker((_) => setState(() {}));
  final _since = Stopwatch()..start();
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _last = ref.read(positionProvider).value ?? Duration.zero;
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(positionProvider, (_, v) {
      _last = v.value ?? _last;
      _since.reset();
      if (!_ticker.isActive) setState(() {}); // paused / no animations: follow updates
    });
    final playing = ref.watch(playerProvider.select((s) => s.playing));
    final smooth = ref.watch(motionProvider);
    // Frame by frame only while the song plays with animations on.
    final run = playing && smooth;
    if (run && !_ticker.isActive) {
      _since.reset();
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
    // Between updates, move on by the time passed (never more than half a second).
    final ahead = playing ? Duration(milliseconds: _since.elapsedMilliseconds.clamp(0, 500)) : Duration.zero;
    final pos = _last + ahead - Duration(milliseconds: widget.offsetMs);
    final size = widget.base.fontSize ?? 26;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        for (final u in widget.units)
          Padding(
            padding: EdgeInsets.only(right: u.space ? size * .28 : 0),
            child: _Word(u: u, pos: pos, smooth: smooth, base: widget.base, lit: widget.lit),
          ),
      ],
    );
  }
}

class _Word extends StatelessWidget {
  const _Word({required this.u, required this.pos, required this.smooth, required this.base, required this.lit});
  final _Unit u;
  final Duration pos;
  final bool smooth;
  final TextStyle base, lit;

  @override
  Widget build(BuildContext context) {
    final len = (u.end - u.start).inMilliseconds.clamp(1, 1 << 30);
    final raw = ((pos - u.start).inMilliseconds / len).clamp(0.0, 1.0);
    final p = smooth ? raw : (raw > 0 ? 1.0 : 0.0);
    final singing = raw > 0 && raw < 1;
    final text = Text(u.text, style: base.copyWith(color: Colors.white));
    final litColor = lit.color ?? Colors.white, baseColor = base.color ?? Colors.white;
    Widget w = p <= 0
        ? Text(u.text, style: base)
        : p >= 1
        ? Text(u.text, style: lit)
        : ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (r) => LinearGradient(
              colors: [litColor, litColor, baseColor, baseColor],
              stops: [0, p, (p + .12).clamp(0, 1), 1],
            ).createShader(r),
            child: text,
          );
    if (smooth) {
      // Lift and glow while the word is sung, easing back down after.
      final lift = singing ? Curves.easeOut.transform((raw * 3).clamp(0, 1)) : 0.0;
      w = Transform.translate(
        offset: Offset(0, -2.5 * lift),
        child: DecoratedBox(
          decoration: BoxDecoration(
            boxShadow: singing ? [BoxShadow(color: litColor.withValues(alpha: .18 * lift), blurRadius: 18)] : const [],
          ),
          child: w,
        ),
      );
    }
    return w;
  }
}
