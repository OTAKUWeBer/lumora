import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/player.dart';
import '../../data/db.dart';
import '../../data/providers.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/art.dart';

/// Smart playlists built from your own listening. Manual playlists arrive in milestone 7.
class PlaylistsScreen extends ConsumerStatefulWidget {
  const PlaylistsScreen({super.key});

  @override
  ConsumerState<PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends ConsumerState<PlaylistsScreen> {
  int _sel = 0;

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(themeProvider);
    final lists = <(String, String, AsyncValue<List<Track>>)>[
      ('Favourites', 'Songs you hearted', ref.watch(favoritesProvider)),
      ('Glowing', 'Your most played, brightest first', ref.watch(mostPlayedProvider)),
    ];
    final (title, sub, data) = lists[_sel];
    final tracks = data.value ?? const <Track>[];
    final maxPlays = tracks.fold<int>(0, (m, x) => x.playCount > m ? x.playCount : m);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
          child: Text(t.heading('Playlists'), style: t.display(40)),
        ),
        SizedBox(
          height: 92,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            scrollDirection: Axis.horizontal,
            itemCount: lists.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, i) {
              final on = i == _sel;
              return GestureDetector(
                onTap: () => setState(() => _sel = i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  width: 210,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: on ? t.accent : t.surface,
                    borderRadius: t.borderRadius,
                    border: t.borderWidth > 0 ? Border.all(color: t.textDim, width: t.borderWidth) : null,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        t.heading(lists[i].$1),
                        style: TextStyle(color: on ? t.onAccent : t.text, fontWeight: FontWeight.w700, fontSize: 16),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        lists[i].$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: on ? t.onAccent.withValues(alpha: .75) : t.textDim, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
          child: Row(
            children: [
              Text('${tracks.length} songs', style: TextStyle(color: t.textDim)),
              const Spacer(),
              if (tracks.isNotEmpty)
                TextButton.icon(
                  onPressed: () => ref.read(playerProvider.notifier).playQueue(tracks),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(t.heading('Play')),
                ),
            ],
          ),
        ),
        Expanded(
          child: tracks.isEmpty
              ? Center(
                  child: Text(
                    _sel == 0 ? 'Tap the heart on a song to keep it here.' : 'Play some music and your favourites will start to glow.',
                    style: TextStyle(color: t.textDim),
                  ),
                )
              : ListView.builder(
                  key: ValueKey(title + sub),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  itemCount: tracks.length,
                  itemExtent: 64,
                  itemBuilder: (_, i) => TrackTile(track: tracks[i], queue: tracks, index: i, maxPlays: maxPlays),
                ),
        ),
      ],
    );
  }
}
