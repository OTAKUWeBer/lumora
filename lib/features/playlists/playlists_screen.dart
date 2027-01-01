import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/player.dart';
import '../../data/db.dart';
import '../../data/providers.dart';
import '../../theme/lumora_theme.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/art.dart';
import '../../widgets/song_menu.dart';
import '../../widgets/focus_tap.dart';

/// Favourites and Glowing (built from your listening), then the playlists you made.
class PlaylistsScreen extends ConsumerStatefulWidget {
  const PlaylistsScreen({super.key});

  @override
  ConsumerState<PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends ConsumerState<PlaylistsScreen> {
  /// 'fav', 'glow', or the id of one of your playlists.
  Object _sel = 'fav';

  Future<void> _create() async {
    final name = await askPlaylistName(context);
    if (name == null) return;
    final id = await ref.read(dbProvider).createPlaylist(name);
    if (mounted) setState(() => _sel = id);
  }

  Future<void> _rename(PlaylistInfo l) async {
    final name = await askPlaylistName(context, title: 'Rename playlist', initial: l.name, action: 'Rename');
    if (name != null) await ref.read(dbProvider).renamePlaylist(l.id, name);
  }

  Future<void> _delete(PlaylistInfo l) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete “${l.name}”?'),
        content: const Text('The playlist goes away. The songs stay in your library.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (yes != true) return;
    await ref.read(dbProvider).deletePlaylist(l.id);
    if (mounted) setState(() => _sel = 'fav');
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(themeProvider);
    final listsAsync = ref.watch(playlistsProvider);
    final mine = listsAsync.value ?? const <PlaylistInfo>[];
    final own = _sel is int ? mine.where((l) => l.id == _sel).firstOrNull : null;
    final sel = _sel is int && own == null && listsAsync.hasValue ? 'fav' : _sel; // deleted elsewhere

    final AsyncValue<List<Track>> data = switch (sel) {
      'glow' => ref.watch(mostPlayedProvider),
      final int id => ref.watch(playlistTracksProvider(id)),
      _ => ref.watch(favoritesProvider),
    };
    final tracks = data.value ?? const <Track>[];
    final maxPlays = tracks.fold<int>(0, (m, x) => x.playCount > m ? x.playCount : m);
    final touch = Theme.of(context).platform == TargetPlatform.android;

    final cards = <Widget>[
      _Card(theme: t, title: 'Favourites', sub: 'Songs you hearted', on: sel == 'fav', onTap: () => setState(() => _sel = 'fav')),
      _Card(theme: t, title: 'Glowing', sub: 'Your most played', on: sel == 'glow', onTap: () => setState(() => _sel = 'glow')),
      for (final l in mine)
        _Card(
          theme: t,
          title: l.name,
          sub: l.count == 1 ? '1 song' : '${l.count} songs',
          art: l.artPath,
          on: sel == l.id,
          onTap: () => setState(() => _sel = l.id),
        ),
      _Card(theme: t, title: 'New playlist', sub: 'Make your own', icon: Icons.add_rounded, on: false, onTap: _create),
    ];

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
            itemCount: cards.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, i) => cards[i],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 12, 4),
          child: Row(
            children: [
              Text(tracks.length == 1 ? '1 song' : '${tracks.length} songs', style: TextStyle(color: t.textDim)),
              const Spacer(),
              if (tracks.isNotEmpty) ...[
                IconButton(
                  tooltip: 'Shuffle',
                  onPressed: () => ref.read(playerProvider.notifier).playQueue([...tracks]..shuffle()),
                  icon: Icon(Icons.shuffle_rounded, color: t.text),
                ),
                TextButton.icon(
                  onPressed: () => ref.read(playerProvider.notifier).playQueue(tracks),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(t.heading('Play')),
                ),
              ],
              if (own != null)
                PopupMenuButton<String>(
                  tooltip: 'Playlist options',
                  icon: Icon(Icons.more_vert_rounded, color: t.text),
                  onSelected: (v) => v == 'rename' ? _rename(own) : _delete(own),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'rename', child: Text('Rename')),
                    PopupMenuItem(value: 'delete', child: Text('Delete playlist')),
                  ],
                ),
            ],
          ),
        ),
        Expanded(
          child: tracks.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      switch (sel) {
                        'fav' => 'Tap the heart on a song to keep it here.',
                        'glow' => 'Play some music and your favourites will start to glow.',
                        _ => 'Empty for now. Press and hold a song${touch ? '' : ' (or right-click it)'} and choose Add to playlist.',
                      },
                      textAlign: TextAlign.center,
                      style: TextStyle(color: t.textDim),
                    ),
                  ),
                )
              : ListView.builder(
                  key: ValueKey(sel),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  itemCount: tracks.length,
                  itemExtent: 64,
                  itemBuilder: (_, i) => TrackTile(track: tracks[i], queue: tracks, index: i, maxPlays: maxPlays, playlistId: own?.id),
                ),
        ),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.theme, required this.title, required this.sub, required this.on, required this.onTap, this.art, this.icon});
  final LumoraTheme theme;
  final String title, sub;
  final bool on;
  final VoidCallback onTap;
  final String? art;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final t = theme;
    return FocusTap(
      onTap: onTap,
      radius: t.radius,
      color: t.text,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        width: 210,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: on ? t.accent : t.surface,
          borderRadius: t.borderRadius,
          border: t.borderWidth > 0
              ? Border.all(color: t.textDim, width: t.borderWidth)
              : icon != null
              ? Border.all(color: t.textDim.withValues(alpha: .35))
              : null,
        ),
        child: Row(
          children: [
            if (icon != null) ...[Icon(icon, color: t.accent, size: 28), const SizedBox(width: 12)],
            if (art != null) ...[Artwork(path: art, size: 48), const SizedBox(width: 12)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    t.heading(title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: on ? t.onAccent : t.text, fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: on ? t.onAccent.withValues(alpha: .75) : t.textDim, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
