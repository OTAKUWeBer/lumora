import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'live_bars.dart';

import '../core/player.dart';
import '../data/db.dart';
import '../data/providers.dart';
import '../theme/lumora_theme.dart';
import '../theme/theme_controller.dart';

/// Album art, or a themed record label when a track has none.
class Artwork extends StatelessWidget {
  const Artwork({super.key, required this.path, required this.size, this.radius});

  final String? path;
  final double size;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final t = ProviderScope.containerOf(context).read(themeProvider);
    final r = BorderRadius.circular(radius ?? (t.radius * .6));
    final cache = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return ClipRRect(
      borderRadius: r,
      child: SizedBox.square(
        dimension: size,
        child: path != null
            ? Image.file(File(path!), fit: BoxFit.cover, cacheWidth: cache, gaplessPlayback: true, errorBuilder: (_, _, _) => _Blank(t))
            : _Blank(t),
      ),
    );
  }
}

/// Shown when a song has no cover anywhere: a music-note logo in the theme's colours.
class _Blank extends StatelessWidget {
  const _Blank(this.t);
  final LumoraTheme t;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color.alphaBlend(t.accent.withValues(alpha: .22), t.surfaceAlt), t.surfaceAlt],
      ),
    ),
    child: LayoutBuilder(
      builder: (_, c) => Center(
        child: Icon(Icons.music_note_rounded, size: c.biggest.shortestSide * .46, color: t.accent.withValues(alpha: .85), semanticLabel: 'No cover'),
      ),
    ),
  );
}

String fmt(Duration d) {
  final m = d.inMinutes, s = d.inSeconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// One track row. The small dot "glows" brighter the more you play it.
class TrackTile extends ConsumerWidget {
  const TrackTile({super.key, required this.track, required this.queue, required this.index, required this.maxPlays, this.showAlbum = true});

  final Track track;
  final List<Track> queue;
  final int index;
  final int maxPlays;

  /// On a wide row the album gets its own column; inside an album it would only repeat.
  final bool showAlbum;

  /// Width of the album column for a row this wide (0: no column, the album stays under the title).
  static double albumWidth(double row) => row < 700 ? 0 : (row * .3).clamp(160.0, 380.0);

  /// Width kept for the play marker, heart and length at the end of a wide row.
  static const endWidth = 150.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final isCurrent = ref.watch(playerProvider.select((s) => s.current?.id == track.id));
    final heat = maxPlays == 0 ? 0.0 : (track.playCount / maxPlays).clamp(0.0, 1.0);
    final end = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isCurrent)
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: LiveBars(color: t.accent, playing: ref.watch(playerProvider.select((s) => s.playing))),
          ),
        if (heat > 0)
          Tooltip(
            message: 'Played ${track.playCount}×',
            child: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: t.accent.withValues(alpha: .25 + .75 * heat),
                boxShadow: [if (heat > .5) BoxShadow(color: t.accent.withValues(alpha: .5 * heat), blurRadius: 8)],
              ),
            ),
          ),
        IconButton(
          tooltip: track.favorite ? 'Remove from favourites' : 'Add to favourites',
          icon: Icon(track.favorite ? Icons.favorite : Icons.favorite_border, size: 19, color: track.favorite ? t.accent : t.textDim),
          onPressed: () => ref.read(dbProvider).toggleFavorite(track),
        ),
        Text(fmt(Duration(milliseconds: track.durationMs)), style: t.mono(12)),
      ],
    );
    return LayoutBuilder(
      builder: (context, c) {
        final albumW = showAlbum ? albumWidth(c.maxWidth) : 0.0;
        return GestureDetector(
          onSecondaryTap: () => _options(context, ref, t),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            leading: Artwork(path: track.artPath, size: 44),
            title: Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: isCurrent ? t.accent : t.text, fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w400),
            ),
            subtitle: Text(
              albumW == 0 ? '${track.artist} · ${track.album}' : track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t.textDim, fontSize: 12.5),
            ),
            trailing: albumW == 0
                ? end
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: albumW,
                        child: Text(
                          track.album,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: t.textDim, fontSize: 13),
                        ),
                      ),
                      SizedBox(
                        width: endWidth,
                        child: Align(alignment: Alignment.centerRight, child: end),
                      ),
                    ],
                  ),
            onTap: () => ref.read(playerProvider.notifier).playQueue(queue, start: index),
            // Press and hold (or right-click) for the song's options.
            onLongPress: () => _options(context, ref, t),
          ),
        );
      },
    );
  }

  Future<void> _options(BuildContext context, WidgetRef ref, LumoraTheme t) async {
    final folder = p.dirname(track.path);
    final hide = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.visibility_off_outlined, color: t.accent),
              title: const Text('Hide this folder'),
              subtitle: Text(
                'Keeps every song in “${p.basename(folder)}” out of the library. Show it again in Settings.',
                style: TextStyle(color: t.textDim),
              ),
              onTap: () => Navigator.pop(context, true),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (hide == true) await ref.read(scanProvider.notifier).setHidden(folder, true);
  }
}

/// A Codex line illustration with a message, tinted by the theme.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.art, required this.title, required this.body, this.action});

  final String art, title, body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = ProviderScope.containerOf(context).read(themeProvider);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset('assets/icons/$art.png', width: 170, color: t.textDim.withValues(alpha: .8), colorBlendMode: BlendMode.srcIn),
            const SizedBox(height: 20),
            Text(t.heading(title), textAlign: TextAlign.center, style: t.display(26)),
            const SizedBox(height: 8),
            Text(
              body,
              textAlign: TextAlign.center,
              style: TextStyle(color: t.textDim, height: 1.4),
            ),
            if (action != null) ...[const SizedBox(height: 22), action!],
          ],
        ),
      ),
    );
  }
}
