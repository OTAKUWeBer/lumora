import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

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

class AlbumRow {
  AlbumRow(this.album, this.artist, this.artPath, this.year, this.count);
  final String album, artist;
  final String? artPath;
  final int? year;
  final int count;
}

@DriftDatabase(tables: [Tracks, Folders])
class LumoraDb extends _$LumoraDb {
  LumoraDb([QueryExecutor? e])
    : super(
        e ??
            driftDatabase(
              name: 'lumora',
              // App data folder, not the user's Documents.
              native: DriftNativeOptions(databasePath: () async => p.join((await getApplicationSupportDirectory()).path, 'lumora.sqlite')),
            ),
      );

  @override
  int get schemaVersion => 1;

  Stream<List<Track>> watchTracks() =>
      (select(tracks)..orderBy([(t) => OrderingTerm(expression: t.title.collate(Collate.noCase))])).watch();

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
      (rows) => [
        for (final r in rows) AlbumRow(r.read(tracks.album)!, r.read(artist) ?? '', r.read(art), r.read(year), r.read(count) ?? 0),
      ],
    );
  }

  Future<List<Track>> albumTracks(String album, String artist) =>
      (select(tracks)
            ..where((t) => t.album.equals(album) & coalesce([t.albumArtist, t.artist]).equals(artist))
            ..orderBy([(t) => OrderingTerm(expression: t.discNo), (t) => OrderingTerm(expression: t.trackNo)]))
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

  Future<void> toggleFavorite(Track t) =>
      (update(tracks)..where((x) => x.id.equals(t.id))).write(TracksCompanion(favorite: Value(!t.favorite)));

  Future<void> markPlayed(int id) => customUpdate(
    'UPDATE tracks SET play_count = play_count + 1, last_played = ? WHERE id = ?',
    variables: [Variable(DateTime.now()), Variable(id)],
    updates: {tracks},
  );
}
