import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lumora/data/db.dart';

void main() {
  late LumoraDb db;
  setUp(() async {
    db = LumoraDb(NativeDatabase.memory());
    for (final n in ['a', 'b', 'c']) {
      await db.into(db.tracks).insert(TracksCompanion.insert(path: '/m/$n.mp3', title: n, fileModified: 0));
    }
  });
  tearDown(() => db.close());

  test('songs keep their order, no doubles, and leave when removed', () async {
    final id = await db.createPlaylist('Gym');
    expect(await db.addToPlaylist(id, '/m/c.mp3'), isTrue);
    expect(await db.addToPlaylist(id, '/m/a.mp3'), isTrue);
    expect(await db.addToPlaylist(id, '/m/c.mp3'), isFalse);
    expect([for (final t in await db.watchPlaylistTracks(id).first) t.title], ['c', 'a']);

    await db.removeFromPlaylist(id, '/m/c.mp3');
    expect([for (final t in await db.watchPlaylistTracks(id).first) t.title], ['a']);
  });

  test('a song missing from the library is skipped, and comes back with it', () async {
    final id = await db.createPlaylist('Car');
    await db.addToPlaylist(id, '/m/b.mp3');
    await (db.delete(db.tracks)..where((t) => t.path.equals('/m/b.mp3'))).go();
    expect(await db.watchPlaylistTracks(id).first, isEmpty);
    expect((await db.watchPlaylists().first).single.count, 0);

    await db.into(db.tracks).insert(TracksCompanion.insert(path: '/m/b.mp3', title: 'b', fileModified: 0));
    expect((await db.watchPlaylistTracks(id).first).single.title, 'b');
  });

  test('rename and delete', () async {
    final id = await db.createPlaylist('Old');
    await db.addToPlaylist(id, '/m/a.mp3');
    await db.renamePlaylist(id, 'New');
    expect((await db.watchPlaylists().first).single.name, 'New');
    await db.deletePlaylist(id);
    expect(await db.watchPlaylists().first, isEmpty);
    expect(await db.select(db.playlistSongs).get(), isEmpty);
  });

  test('the same song added 1000 times at once is stored once', () async {
    final id = await db.createPlaylist('Spam');
    final added = await Future.wait([for (var i = 0; i < 1000; i++) db.addToPlaylist(id, '/m/a.mp3')]);
    expect(added.where((x) => x).length, 1);
    expect((await db.watchPlaylistTracks(id).first).length, 1);
  });

  test('odd names are stored as typed', () async {
    for (final name in ["Robert'); DROP TABLE tracks;--", '🔥 Late night 🌙', '"quotes" & <tags>', '   ']) {
      final id = await db.createPlaylist(name);
      expect((await db.watchPlaylists().first).firstWhere((p) => p.id == id).name, name);
    }
    expect((await db.select(db.tracks).get()).length, 3);
  });

  test('200 playlists of 2000 songs stay fast, and deleting them all leaves nothing behind', () async {
    await db.batch((b) {
      for (var i = 0; i < 2000; i++) {
        b.insert(db.tracks, TracksCompanion.insert(path: '/big/$i.mp3', title: 's$i', fileModified: 0));
      }
    });
    final ids = [for (var i = 0; i < 200; i++) await db.createPlaylist('P$i')];
    await db.batch((b) {
      for (final id in ids) {
        for (var i = 0; i < 2000; i++) {
          b.insert(db.playlistSongs, PlaylistSongsCompanion.insert(playlistId: id, path: '/big/$i.mp3', position: i));
        }
      }
    });
    final sw = Stopwatch()..start();
    final all = await db.watchPlaylists().first;
    final one = await db.watchPlaylistTracks(ids.last).first;
    sw.stop();
    expect(all.length, 200);
    expect(all.every((p) => p.count == 2000), isTrue);
    expect(one.length, 2000);
    expect(sw.elapsedMilliseconds, lessThan(1500), reason: 'took ${sw.elapsedMilliseconds} ms');

    for (final id in ids) {
      await db.deletePlaylist(id);
    }
    expect(await db.select(db.playlistSongs).get(), isEmpty);
    expect(await db.watchPlaylists().first, isEmpty);
  });
}
