import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../online/controller.dart';
import '../../online/models.dart' show onlineSupported;
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/player.dart';
import '../../data/db.dart';
import '../../app/startup.dart';
import '../../data/providers.dart';
import '../../data/scanner.dart';
import '../../theme/lumora_theme.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/art.dart';
import '../../widgets/brand.dart';
import '../../widgets/focus_tap.dart';

Future<void> pickFolder(WidgetRef ref) async {
  // ignore: deprecated_member_use — Lumora scans by file path, which this returns.
  final dir = await FilePicker.getDirectoryPath(dialogTitle: 'Choose a music folder');
  if (dir != null) await ref.read(scanProvider.notifier).addFolder(dir);
}

/// Ctrl+F lands here from anywhere.
final librarySearchFocus = FocusNode(debugLabel: 'library search');

final libraryQueryProvider = StateProvider<String>((_) => '');

bool _matches(Track t, String q) =>
    t.title.toLowerCase().contains(q) ||
    t.artist.toLowerCase().contains(q) ||
    t.album.toLowerCase().contains(q) ||
    (t.genre?.toLowerCase().contains(q) ?? false);

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final tracksAsync = ref.watch(tracksProvider);
    final tracks = tracksAsync.value ?? const [];
    final scan = ref.watch(scanProvider);
    final scanning = scan != null && !scan.finished;
    final q = ref.watch(libraryQueryProvider).trim().toLowerCase();

    if (!tracksAsync.hasValue) return const SizedBox.shrink(); // database still opening: don't flash "empty"
    final access = ref.watch(musicAccessProvider).value ?? true;
    if (tracks.isEmpty && !access) {
      return EmptyState(
        art: 'empty_library',
        title: 'Lumora needs to see your music',
        body: 'Allow access to audio files so Lumora can find the songs on this phone.',
        action: FilledButton(onPressed: () => requestMusicAccess(ref), child: const Text('Allow access')),
      );
    }
    if (tracks.isEmpty) {
      return EmptyState(
        art: 'empty_library',
        title: scanning ? 'Reading your music…' : 'Your library is empty',
        body: scanning
            ? '${scan.done} of ${scan.total} songs'
            : Platform.isAndroid
            ? 'No songs on this phone yet. Add a folder Android has not indexed, or find a song in the Online tab.'
            : 'Point Lumora at a folder of music, or find a song in the Online tab.',
        action: scanning ? null : FilledButton(onPressed: () => pickFolder(ref), child: const Text('Add music folder')),
      );
    }

    // On a PC window the title, search and refresh share one line, and Play all /
    // Shuffle sit beside the tabs, so the top of the page isn't half empty.
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final tabs = TabBar(
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      tabs: [
        Tab(text: t.heading('Songs')),
        Tab(text: t.heading('Albums')),
        Tab(text: t.heading('Artists')),
      ],
    );
    return DefaultTabController(
      length: 3,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Header(theme: t, count: tracks.length, scan: scan, wide: wide),
          if (!wide) const _SearchBar(),
          // The songs are kept while access is gone, but can't play until it's back.
          if (!access) _AccessBar(theme: t),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: q.isEmpty
                  ? Column(
                      key: const ValueKey('browse'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: EdgeInsets.fromLTRB(12, 0, wide ? 24 : 12, 0),
                          child: wide
                              ? Row(
                                  children: [
                                    tabs,
                                    const Spacer(),
                                    _PlayButtons(tracks: tracks),
                                  ],
                                )
                              : tabs,
                        ),
                        Expanded(
                          child: TabBarView(
                            children: [
                              _Songs(buttons: !wide),
                              const _Albums(),
                              const _Artists(),
                            ],
                          ),
                        ),
                      ],
                    )
                  : _Results(key: const ValueKey('results'), query: q),
            ),
          ),
        ],
      ),
    );
  }
}

class _AccessBar extends ConsumerWidget {
  const _AccessBar({required this.theme});
  final LumoraTheme theme;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
    margin: const EdgeInsets.fromLTRB(20, 4, 20, 6),
    padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
    decoration: BoxDecoration(
      color: theme.surfaceAlt,
      borderRadius: theme.borderRadius,
      border: Border.all(color: theme.accent.withValues(alpha: .35)),
    ),
    child: Row(
      children: [
        Expanded(
          child: Text("Lumora can't read your music right now.", style: TextStyle(color: theme.text, fontSize: 13.5)),
        ),
        TextButton(onPressed: () => requestMusicAccess(ref), child: const Text('Allow access')),
      ],
    ),
  );
}

class _Header extends ConsumerWidget {
  const _Header({required this.theme, required this.count, required this.scan, required this.wide});
  final LumoraTheme theme;
  final int count;
  final ScanProgress? scan;
  final bool wide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = scan;
    final scanning = s != null && !s.finished;
    final countText = Text(
      scanning
          ? 'scanning ${s.done}/${s.total}'
          : count == 1
          ? '1 song'
          : '$count songs',
      style: theme.mono(13),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final refresh = IconButton(
      tooltip: 'Refresh library',
      onPressed: scanning ? null : () => ref.read(scanProvider.notifier).rescan(),
      icon: scanning
          ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: theme.accent))
          : Icon(Icons.refresh_rounded, color: theme.textDim),
    );
    if (wide) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 22, 20, 8),
        child: Row(
          children: [
            Text(theme.heading('Library'), style: theme.display(40)),
            const SizedBox(width: 14),
            countText,
            const SizedBox(width: 32),
            const Expanded(child: _SearchBar(padding: EdgeInsets.zero)),
            const SizedBox(width: 12),
            refresh,
          ],
        ),
      ).animate().fadeIn(duration: 350.ms).slideY(begin: .15, curve: Curves.easeOutCubic);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 22, 16, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(
            flex: 3,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(theme.heading('Library'), style: theme.display(40)),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(child: countText),
          refresh,
        ],
      ),
    ).animate().fadeIn(duration: 350.ms).slideY(begin: .15, curve: Curves.easeOutCubic);
  }
}

class _SearchBar extends ConsumerStatefulWidget {
  const _SearchBar({this.padding = const EdgeInsets.fromLTRB(20, 8, 20, 6)});
  final EdgeInsets padding;

  @override
  ConsumerState<_SearchBar> createState() => _SearchBarState();
}

class _SearchBarState extends ConsumerState<_SearchBar> {
  late final _c = TextEditingController(text: ref.read(libraryQueryProvider));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _clear() {
    _c.clear();
    ref.read(libraryQueryProvider.notifier).state = '';
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(themeProvider);
    final has = ref.watch(libraryQueryProvider).isNotEmpty;
    return Padding(
      padding: widget.padding,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): _clear},
          child: TextField(
            controller: _c,
            focusNode: librarySearchFocus,
            onChanged: (v) => ref.read(libraryQueryProvider.notifier).state = v,
            style: TextStyle(color: t.text, fontSize: 15),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
              hintText: 'Search songs, artists, albums',
              prefixIcon: Padding(
                padding: const EdgeInsets.all(12),
                child: MaskIcon('nav_search', size: 20, color: t.textDim),
              ),
              suffixIcon: has
                  ? IconButton(
                      tooltip: 'Clear (Esc)',
                      icon: Icon(Icons.close_rounded, color: t.textDim, size: 20),
                      onPressed: _clear,
                    )
                  : MediaQuery.sizeOf(context).width < 700
                  ? null // a keyboard shortcut means nothing on a phone
                  : Padding(
                      padding: const EdgeInsets.only(right: 14),
                      child: Center(
                        widthFactor: 1,
                        child: Text('Ctrl F', style: t.mono(11, color: t.textDim.withValues(alpha: .6))),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Live results while typing: matching albums on top, then songs.
class _Results extends ConsumerWidget {
  const _Results({super.key, required this.query});
  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final songs = (ref.watch(tracksProvider).value ?? const <Track>[]).where((x) => _matches(x, query)).toList();
    final albums = (ref.watch(albumsProvider).value ?? const <AlbumRow>[])
        .where((a) => a.album.toLowerCase().contains(query) || a.artist.toLowerCase().contains(query))
        .toList();

    if (songs.isEmpty && albums.isEmpty) {
      final typed = ref.read(libraryQueryProvider).trim();
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Nothing in your library matches “$typed”', style: TextStyle(color: t.textDim)),
            if (onlineSupported) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => ref.read(openOnlineProvider.notifier).state = typed,
                icon: const Icon(Icons.public_rounded, size: 18),
                label: const Text('Search online instead'),
              ),
            ],
          ],
        ),
      );
    }
    // Songs first: with the phone keyboard open there is only room for a few rows,
    // and a song is what people search for most. Scrolling hides the keyboard.
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (songs.isNotEmpty) ...[
          _label(t, 'Songs · ${songs.length}'),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            sliver: SliverFixedExtentList(
              itemExtent: 64,
              delegate: SliverChildBuilderDelegate(
                (_, i) => TrackTile(track: songs[i], queue: songs, index: i, maxPlays: 0),
                childCount: songs.length,
              ),
            ),
          ),
        ],
        if (albums.isNotEmpty) ...[
          _label(t, 'Albums · ${albums.length}'),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 196,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                scrollDirection: Axis.horizontal,
                itemCount: albums.length,
                separatorBuilder: (_, _) => const SizedBox(width: 16),
                itemBuilder: (_, i) => SizedBox(width: 140, child: _AlbumCard(album: albums[i])),
              ),
            ),
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  Widget _label(LumoraTheme t, String s) => SliverPadding(
    padding: const EdgeInsets.fromLTRB(24, 14, 24, 10),
    sliver: SliverToBoxAdapter(
      child: Text(
        s.toUpperCase(),
        style: TextStyle(color: t.textDim, letterSpacing: 2, fontSize: 11.5, fontWeight: FontWeight.w600),
      ),
    ),
  );
}

class _PlayButtons extends ConsumerWidget {
  const _PlayButtons({required this.tracks});
  final List<Track> tracks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    // Wraps instead of overflowing with wide fonts (Pocket) on narrow phones.
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        FilledButton.icon(
          onPressed: () => ref.read(playerProvider.notifier).playQueue(tracks),
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(t.heading('Play all')),
        ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: t.text,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            shape: RoundedRectangleBorder(borderRadius: t.borderRadius),
            side: BorderSide(color: t.textDim.withValues(alpha: .45)),
          ),
          onPressed: () => ref.read(playerProvider.notifier).playQueue([...tracks]..shuffle()),
          icon: const Icon(Icons.shuffle_rounded, size: 18),
          label: Text(t.heading('Shuffle')),
        ),
      ],
    );
  }
}

class _Songs extends ConsumerWidget {
  const _Songs({this.buttons = true});
  final bool buttons;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(tracksProvider).value ?? const [];
    final maxPlays = tracks.fold<int>(0, (m, t) => t.playCount > m ? t.playCount : m);
    final t = ref.watch(themeProvider);
    return Column(
      children: [
        if (buttons)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
            child: _PlayButtons(tracks: tracks),
          ),
        if (!buttons) const _ColumnHeads(),
        Expanded(
          child: RefreshIndicator(
            color: t.accent,
            backgroundColor: t.surfaceAlt,
            onRefresh: () => ref.read(scanProvider.notifier).rescan(),
            child: ListView.builder(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
              itemCount: tracks.length,
              itemExtent: 64,
              itemBuilder: (_, i) => TrackTile(track: tracks[i], queue: tracks, index: i, maxPlays: maxPlays),
            ),
          ),
        ),
      ],
    );
  }
}

class _Albums extends ConsumerWidget {
  const _Albums();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final albums = ref.watch(albumsProvider).value ?? const [];
    return GridView.builder(
      padding: const EdgeInsets.all(20),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 190,
        mainAxisSpacing: 22,
        crossAxisSpacing: 18,
        childAspectRatio: .74,
      ),
      itemCount: albums.length,
      // Only the first screenful animates in; cards scrolled into view appear at once.
      itemBuilder: (_, i) => i < 24
          ? _AlbumCard(album: albums[i]).animate().fadeIn(delay: (20 * i).ms, duration: 300.ms).slideY(begin: .08, curve: Curves.easeOutCubic)
          : _AlbumCard(album: albums[i]),
    );
  }
}

class _AlbumCard extends ConsumerWidget {
  const _AlbumCard({required this.album});
  final AlbumRow album;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final a = album;
    return _Hoverable(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AlbumScreen(album: a))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (_, c) => Hero(
              tag: 'album:${a.album}|${a.artist}',
              child: Artwork(path: a.artPath, size: c.maxWidth),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            a.album,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: t.text, fontWeight: FontWeight.w600),
          ),
          Text(
            a.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: t.textDim, fontSize: 12.5),
          ),
        ],
      ),
    );
  }
}

/// Lifts slightly under the mouse.
class _Hoverable extends StatefulWidget {
  const _Hoverable({required this.child, required this.onTap});
  final Widget child;
  final VoidCallback onTap;

  @override
  State<_Hoverable> createState() => _HoverableState();
}

class _HoverableState extends State<_Hoverable> {
  bool _h = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _h = true),
    onExit: (_) => setState(() => _h = false),
    child: FocusTap(
      onTap: widget.onTap,
      child: AnimatedScale(scale: _h ? 1.035 : 1, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic, child: widget.child),
    ),
  );
}

final _albumTracksProvider = FutureProvider.family<List<Track>, (String, String)>((ref, k) {
  ref.watch(tracksProvider); // refresh after favourites / rescans
  return ref.read(dbProvider).albumTracks(k.$1, k.$2);
});

class AlbumScreen extends ConsumerWidget {
  const AlbumScreen({super.key, required this.album});
  final AlbumRow album;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final tracks = ref.watch(_albumTracksProvider((album.album, album.artist))).value ?? const [];
    final wide = MediaQuery.sizeOf(context).width > 700;
    final cover = Hero(
      tag: 'album:${album.album}|${album.artist}',
      child: Artwork(path: album.artPath, size: wide ? 220 : 180),
    );
    final meta = Column(
      crossAxisAlignment: wide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        Text(t.heading(album.album), textAlign: wide ? TextAlign.start : TextAlign.center, style: t.display(36)),
        const SizedBox(height: 6),
        Text([album.artist, if (album.year != null) '${album.year}', '${album.count} songs'].join(' · '), style: TextStyle(color: t.textDim)),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => ref.read(playerProvider.notifier).playQueue(tracks),
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(t.heading('Play')),
        ),
      ],
    );
    return Scaffold(
      appBar: AppBar(backgroundColor: Colors.transparent, foregroundColor: t.text),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      cover,
                      const SizedBox(width: 28),
                      Expanded(child: meta),
                    ],
                  )
                : Column(children: [cover, const SizedBox(height: 18), meta]),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < tracks.length; i++) TrackTile(track: tracks[i], queue: tracks, index: i, maxPlays: 0, showAlbum: false),
        ],
      ),
    );
  }
}

/// Title / Album / Time labels over the song list on a wide window, lined up with [TrackTile].
class _ColumnHeads extends ConsumerWidget {
  const _ColumnHeads();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final style = TextStyle(color: t.textDim, letterSpacing: 1.6, fontSize: 11, fontWeight: FontWeight.w600);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
      child: LayoutBuilder(
        builder: (_, c) => Row(
          children: [
            const SizedBox(width: 44 + 16),
            Expanded(child: Text('TITLE', style: style)),
            SizedBox(
              width: TrackTile.albumWidth(c.maxWidth + 24),
              child: Text('ALBUM', style: style),
            ),
            SizedBox(
              width: TrackTile.endWidth,
              child: Text('TIME', textAlign: TextAlign.end, style: style),
            ),
          ],
        ),
      ),
    );
  }
}

/// One artist: the album artist when a file names one, so features don't split an album.
class _Artist {
  _Artist(this.name);
  final String name;
  final tracks = <Track>[];
  final albums = <String>{};
  String? art;
}

final _compilation = RegExp(r'^(various( artists)?|va|v\.a\.)$', caseSensitive: false);

/// Grouped once per library change, not on every rebuild.
final _artistsProvider = Provider<List<_Artist>>((ref) => _artists(ref.watch(tracksProvider).value ?? const []));

List<_Artist> _artists(List<Track> tracks) {
  final by = <String, _Artist>{};
  for (final t in tracks) {
    // The album artist keeps an album together despite guest features, except on compilations.
    final aa = t.albumArtist?.trim() ?? '';
    final name = aa.isEmpty || _compilation.hasMatch(aa) ? t.artist : aa;
    final a = by.putIfAbsent(name.toLowerCase(), () => _Artist(name));
    a.tracks.add(t);
    a.albums.add(t.album);
    a.art ??= t.artPath;
  }
  return by.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

class _Artists extends ConsumerWidget {
  const _Artists();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final artists = ref.watch(_artistsProvider);
    if (artists.isEmpty) {
      return Center(child: Text('No artists yet', style: TextStyle(color: t.textDim)));
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
      itemCount: artists.length,
      itemExtent: 72,
      itemBuilder: (_, i) {
        final a = artists[i];
        final songs = a.tracks.length == 1 ? '1 song' : '${a.tracks.length} songs';
        final albums = a.albums.length == 1 ? '1 album' : '${a.albums.length} albums';
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          leading: ClipOval(child: Artwork(path: a.art, size: 48)),
          title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('$songs · $albums', style: TextStyle(color: t.textDim, fontSize: 12.5)),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ArtistScreen(name: a.name))),
        );
      },
    );
  }
}

/// Every song by one artist, album by album.
class ArtistScreen extends ConsumerWidget {
  const ArtistScreen({super.key, required this.name});
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final a = ref.watch(_artistsProvider).where((x) => x.name.toLowerCase() == name.toLowerCase()).firstOrNull;
    final tracks = [...?a?.tracks]
      ..sort((x, y) {
        final c = x.album.toLowerCase().compareTo(y.album.toLowerCase());
        if (c != 0) return c;
        return (x.discNo ?? 0) * 1000 + (x.trackNo ?? 0) - ((y.discNo ?? 0) * 1000 + (y.trackNo ?? 0));
      });
    final p = ref.read(playerProvider.notifier);
    return Scaffold(
      appBar: AppBar(backgroundColor: Colors.transparent, foregroundColor: t.text),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(
              children: [
                ClipOval(child: Artwork(path: a?.art, size: 96)),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t.heading(name), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.display(30)),
                      const SizedBox(height: 4),
                      Text(
                        [
                          tracks.length == 1 ? '1 song' : '${tracks.length} songs',
                          if (a != null) a.albums.length == 1 ? '1 album' : '${a.albums.length} albums',
                        ].join(' · '),
                        style: TextStyle(color: t.textDim),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (tracks.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Row(
                children: [
                  FilledButton.icon(onPressed: () => p.playQueue(tracks), icon: const Icon(Icons.play_arrow_rounded), label: Text(t.heading('Play'))),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: () => p.playQueue([...tracks]..shuffle()),
                    icon: const Icon(Icons.shuffle_rounded, size: 18),
                    label: Text(t.heading('Shuffle')),
                  ),
                ],
              ),
            ),
          for (var i = 0; i < tracks.length; i++) TrackTile(track: tracks[i], queue: tracks, index: i, maxPlays: 0),
        ],
      ),
    );
  }
}
