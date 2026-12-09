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
        body: scanning ? '${scan.done} of ${scan.total} songs' : 'Point Lumora at a folder of music, or find a song in the Online tab.',
        action: scanning ? null : FilledButton(onPressed: () => pickFolder(ref), child: const Text('Add music folder')),
      );
    }

    return DefaultTabController(
      length: 2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Header(theme: t, count: tracks.length, scan: scan),
          const _SearchBar(),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: q.isEmpty
                  ? Column(
                      key: const ValueKey('browse'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: TabBar(
                            isScrollable: true,
                            tabAlignment: TabAlignment.start,
                            tabs: [
                              Tab(text: t.heading('Songs')),
                              Tab(text: t.heading('Albums')),
                            ],
                          ),
                        ),
                        const Expanded(child: TabBarView(children: [_Songs(), _Albums()])),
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

class _Header extends ConsumerWidget {
  const _Header({required this.theme, required this.count, required this.scan});
  final LumoraTheme theme;
  final int count;
  final ScanProgress? scan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = scan;
    final scanning = s != null && !s.finished;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 22, 16, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(
            flex: 3,
            child: FittedBox(fit: BoxFit.scaleDown, child: Text(theme.heading('Library'), style: theme.display(40))),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              scanning
                  ? 'scanning ${s.done}/${s.total}'
                  : count == 1
                  ? '1 song'
                  : '$count songs',
              style: theme.mono(13),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            tooltip: 'Refresh library',
            onPressed: scanning ? null : () => ref.read(scanProvider.notifier).rescan(),
            icon: scanning
                ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: theme.accent))
                : Icon(Icons.refresh_rounded, color: theme.textDim),
          ),
        ],
      ),
    ).animate().fadeIn(duration: 350.ms).slideY(begin: .15, curve: Curves.easeOutCubic);
  }
}

class _SearchBar extends ConsumerStatefulWidget {
  const _SearchBar();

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
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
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

class _Songs extends ConsumerWidget {
  const _Songs();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(tracksProvider).value ?? const [];
    final maxPlays = tracks.fold<int>(0, (m, t) => t.playCount > m ? t.playCount : m);
    final t = ref.watch(themeProvider);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          // Wraps instead of overflowing with wide fonts (Pocket) on narrow phones.
          child: Wrap(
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
          ),
        ),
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
    child: GestureDetector(
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _h ? 1.035 : 1,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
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
        Text(
          [album.artist, if (album.year != null) '${album.year}', '${album.count} songs'].join(' · '),
          style: TextStyle(color: t.textDim),
        ),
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
          for (var i = 0; i < tracks.length; i++) TrackTile(track: tracks[i], queue: tracks, index: i, maxPlays: 0),
        ],
      ),
    );
  }
}
