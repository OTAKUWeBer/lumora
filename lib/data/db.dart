import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import '../core/paths.dart';

part 'db.g.dart';

class Tracks extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get path => text().unique()();
  TextColumn get title => text()();
  TextColumn get artist => text().withDefault(const Constant('Unknown artist'))();
  TextColumn get album => text().withDefault(const Constant('Unknown album'))();
  TextColumn get albumArtist => text().nullable()();
  TextColumn get genre => text().nullable()();
  IntColumn get trackNo => integer().nullable()();
  IntColumn get discNo => integer().nullable()();
  IntColumn get year => integer().nullable()();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  TextColumn get artPath => text().nullable()();
  IntColumn get fileModified => integer()();
  BoolColumn get favorite => boolean().withDefault(const Constant(false))();
  IntColumn get playCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastPlayed => dateTime().nullable()();
  DateTimeColumn get addedAt => dateTime().withDefault(currentDateAndTime)();
}

class Folders extends Table {
  TextColumn get path => text()();
  @override
  Set<Column> get primaryKey => {path};
}

/// A playlist you made yourself. (Named so it doesn't clash with media_kit's Playlist.)
@DataClassName('SavedPlaylist')
class Playlists extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// One song in a playlist. Kept by file path, not track id, so a playlist survives a
/// full rescan and an SD card that was out for a while.
class PlaylistSongs extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get playlistId => integer()();
  TextColumn get path => text()();
  IntColumn get position => integer()();
}

class PlaylistInfo {
  PlaylistInfo(this.id, this.name, this.count, this.artPath);
  final int id;
  final String name;
  final int count;
  final String? artPath;
}

class AlbumRow {
  AlbumRow(this.album, this.artist, this.artPath, this.year, this.count);
  final String album, artist;
  final String? artPath;
  final int? year;
  final int count;
}

@DriftDatabase(tables: [Tracks, Folders, Playlists, PlaylistSongs])
class LumoraDb extends _$LumoraDb {
  LumoraDb([QueryExecutor? e])
    : super(
        e ??
            driftDatabase(
              name: 'lumora',
              // App data folder, not the user's Documents.
              native: DriftNativeOptions(databasePath: () async => dataPath('lumora.sqlite')),
            ),
      );

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.createTable(playlists);
        await m.createTable(playlistSongs);
      }
    },
    // Playlist lookups go by playlist and by song; without these, big playlists slow down.
    beforeOpen: (_) async {
      await customStatement('CREATE INDEX IF NOT EXISTS playlist_songs_order ON playlist_songs (playlist_id, position)');
      await customStatement('CREATE INDEX IF NOT EXISTS playlist_songs_path ON playlist_songs (path)');
    },
  );

  Stream<List<Track>> watchTracks() => (select(tracks)..orderBy([(t) => OrderingTerm(expression: t.title.collate(Collate.noCase))])).watch();

  Stream<List<Track>> watchFavorites() =>
      (select(tracks)
            ..where((t) => t.favorite.equals(true))
            ..orderBy([(t) => OrderingTerm(expression: t.title.collate(Collate.noCase))]))
          .watch();

  Stream<List<Track>> watchMostPlayed() =>
      (select(tracks)
            ..where((t) => t.playCount.isBiggerThanValue(0))
            ..orderBy([(t) => OrderingTerm.desc(t.playCount)])
            ..limit(50))
          .watch();

  Stream<List<AlbumRow>> watchAlbums() {
    final artist = coalesce([tracks.albumArtist, tracks.artist]);
    final art = tracks.artPath.max();
    final year = tracks.year.max();
    final count = tracks.id.count();
    final q = selectOnly(tracks)
      ..addColumns([tracks.album, artist, art, year, count])
      ..groupBy([tracks.album, artist])
      ..orderBy([OrderingTerm(expression: tracks.album.collate(Collate.noCase))]);
    return q.watch().map(
      (rows) => [for (final r in rows) AlbumRow(r.read(tracks.album)!, r.read(artist) ?? '', r.read(art), r.read(year), r.read(count) ?? 0)],
    );
  }

  Future<List<Track>> albumTracks(String album, String artist) =>
      (select(tracks)
            ..where((t) => t.album.equals(album) & coalesce([t.albumArtist, t.artist]).equals(artist))
            ..orderBy([(t) => OrderingTerm(expression: t.discNo), (t) => OrderingTerm(expression: t.trackNo)]))
          .get();

  /// The songs the user likes most: most played, then favourites, then most recently played.
  Future<List<Track>> topTracks(int n) =>
      (select(tracks)
            ..orderBy([
              (t) => OrderingTerm.desc(t.playCount),
              (t) => OrderingTerm.desc(t.favorite),
              (t) => OrderingTerm(expression: t.lastPlayed, mode: OrderingMode.desc, nulls: NullsOrder.last),
            ])
            ..limit(n))
          .get();

  Future<List<Track>> search(String q) {
    // Escape LIKE wildcards so "50%" or "a_b" match literally.
    final esc = q.replaceAll('!', '!!').replaceAll('%', '!%').replaceAll('_', '!_');
    final like = '%$esc%';
    Expression<bool> m(GeneratedColumn<String> c) => c.like(like, escapeChar: '!');
    return (select(tracks)
          ..where((t) => m(t.title) | m(t.artist) | m(t.album) | m(t.genre))
          ..limit(200))
        .get();
  }

  // ── your playlists ───────────────────────────────────────
  /// Playlists with how many of their songs are in the library, and the first one's art.
  Stream<List<PlaylistInfo>> watchPlaylists() =>
      customSelect(
        'SELECT p.id, p.name, '
        '(SELECT COUNT(*) FROM playlist_songs s JOIN tracks t ON t.path = s.path WHERE s.playlist_id = p.id) AS n, '
        '(SELECT t.art_path FROM playlist_songs s JOIN tracks t ON t.path = s.path '
        ' WHERE s.playlist_id = p.id AND t.art_path IS NOT NULL ORDER BY s.position LIMIT 1) AS art '
        'FROM playlists p ORDER BY p.created_at',
        readsFrom: {playlists, playlistSongs, tracks},
      ).watch().map(
        (rows) => [for (final r in rows) PlaylistInfo(r.read<int>('id'), r.read<String>('name'), r.read<int>('n'), r.readNullable<String>('art'))],
      );

  /// A playlist's songs in order; songs no longer in the library are skipped.
  Stream<List<Track>> watchPlaylistTracks(int id) {
    final q = select(playlistSongs).join([innerJoin(tracks, tracks.path.equalsExp(playlistSongs.path))])
      ..where(playlistSongs.playlistId.equals(id))
      ..orderBy([OrderingTerm(expression: playlistSongs.position)]);
    return q.watch().map((rows) => [for (final r in rows) r.readTable(tracks)]);
  }

  Future<int> createPlaylist(String name) => into(playlists).insert(PlaylistsCompanion.insert(name: name));

  Future<void> renamePlaylist(int id, String name) => (update(playlists)..where((p) => p.id.equals(id))).write(PlaylistsCompanion(name: Value(name)));

  Future<void> deletePlaylist(int id) => transaction(() async {
    await (delete(playlistSongs)..where((s) => s.playlistId.equals(id))).go();
    await (delete(playlists)..where((p) => p.id.equals(id))).go();
  });

  /// Adds a song at the end; false if it was already there.
  Future<bool> addToPlaylist(int id, String path) => transaction(() async {
    final there = await (select(playlistSongs)..where((s) => s.playlistId.equals(id) & s.path.equals(path))).getSingleOrNull();
    if (there != null) return false;
    final last = playlistSongs.position.max();
    final row =
        await (selectOnly(playlistSongs)
              ..addColumns([last])
              ..where(playlistSongs.playlistId.equals(id)))
            .getSingle();
    await into(playlistSongs).insert(PlaylistSongsCompanion.insert(playlistId: id, path: path, position: (row.read(last) ?? -1) + 1));
    return true;
  });

  Future<void> removeFromPlaylist(int id, String path) => (delete(playlistSongs)..where((s) => s.playlistId.equals(id) & s.path.equals(path))).go();

  Future<void> toggleFavorite(Track t) => (update(tracks)..where((x) => x.id.equals(t.id))).write(TracksCompanion(favorite: Value(!t.favorite)));

  Future<void> markPlayed(int id) => customUpdate(
    'UPDATE tracks SET play_count = play_count + 1, last_played = ? WHERE id = ?',
    variables: [Variable(DateTime.now()), Variable(id)],
    updates: {tracks},
  );
}
