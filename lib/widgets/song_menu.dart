import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/player.dart';
import '../data/db.dart';
import '../data/providers.dart';
import '../theme/theme_controller.dart';
import 'art.dart';

void _say(BuildContext context, String text) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
}

/// Asks for a playlist name. Null when cancelled or left empty.
Future<String?> askPlaylistName(BuildContext context, {String title = 'New playlist', String initial = '', String action = 'Create'}) async {
  final c = TextEditingController(text: initial);
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        maxLength: 60,
        decoration: const InputDecoration(hintText: 'Name'),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, c.text), child: Text(action)),
      ],
    ),
  );
  c.dispose();
  final n = name?.trim() ?? '';
  return n.isEmpty ? null : n;
}

/// Press and hold (or right-click) a song: queue it, keep it in a playlist, or hide its folder.
Future<void> showSongMenu(BuildContext context, WidgetRef ref, Track track, {int? playlistId}) async {
  final t = ref.read(themeProvider);
  final folder = p.dirname(track.path);
  final player = ref.read(playerProvider.notifier);
  final playing = ref.read(playerProvider).current != null;
  Widget item(IconData icon, String title, String value, {String? sub}) => ListTile(
    leading: Icon(icon, color: t.accent),
    title: Text(title),
    subtitle: sub == null ? null : Text(sub, style: TextStyle(color: t.textDim)),
    onTap: () => Navigator.pop(context, value),
  );
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Artwork(path: track.artPath, size: 44),
            title: Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t.textDim),
            ),
          ),
          const Divider(height: 8),
          if (playing) item(Icons.playlist_play_rounded, 'Play next', 'next'),
          if (playing) item(Icons.queue_music_rounded, 'Add to queue', 'queue'),
          item(Icons.playlist_add_rounded, 'Add to playlist', 'playlist'),
          if (playlistId != null) item(Icons.playlist_remove_rounded, 'Remove from this playlist', 'remove'),
          item(
            Icons.visibility_off_outlined,
            'Hide this folder',
            'hide',
            sub: 'Keeps every song in “${p.basename(folder)}” out of the library. Show it again in Settings.',
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (!context.mounted) return;
  switch (choice) {
    case 'next':
      await player.addNext(track);
      if (context.mounted) _say(context, 'Plays next');
    case 'queue':
      await player.append(track);
      if (context.mounted) _say(context, 'Added to the queue');
    case 'playlist':
      await addToPlaylist(context, ref, track);
    case 'remove':
      await ref.read(dbProvider).removeFromPlaylist(playlistId!, track.path);
    case 'hide':
      await ref.read(scanProvider.notifier).setHidden(folder, true);
  }
}

/// Picks one of your playlists (or makes a new one) and adds the song to it.
Future<void> addToPlaylist(BuildContext context, WidgetRef ref, Track track) async {
  final t = ref.read(themeProvider);
  final db = ref.read(dbProvider);
  final lists = await db.watchPlaylists().first;
  if (!context.mounted) return;
  final picked = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .7),
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'Add to playlist',
                style: TextStyle(color: t.text, fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
            ListTile(
              leading: Icon(Icons.add_rounded, color: t.accent),
              title: const Text('New playlist'),
              onTap: () => Navigator.pop(context, -1),
            ),
            for (final l in lists)
              ListTile(
                leading: Artwork(path: l.artPath, size: 40),
                title: Text(l.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(l.count == 1 ? '1 song' : '${l.count} songs', style: TextStyle(color: t.textDim)),
                onTap: () => Navigator.pop(context, l.id),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
  if (picked == null || !context.mounted) return;
  var id = picked;
  var name = lists.where((l) => l.id == picked).firstOrNull?.name;
  if (picked == -1) {
    name = await askPlaylistName(context);
    if (name == null) return;
    id = await db.createPlaylist(name);
  }
  final added = await db.addToPlaylist(id, track.path);
  if (context.mounted) _say(context, added ? 'Added to $name' : 'Already in $name');
}
