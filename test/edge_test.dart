// Edge cases: broken files, odd encodings, missing folders, deletes, hostile input.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lumora/core/energy.dart';
import 'package:lumora/core/player.dart';
import 'package:lumora/data/db.dart';
import 'package:lumora/data/scanner.dart';
import 'package:lumora/features/lyrics/lrc.dart';
import 'package:path/path.dart' as p;

void main() {
  group('scanner', () {
    late Directory root, music, art;
    late LumoraDb db;

    Future<void> scan() async {
      await for (final _ in LibraryScanner(db, art.path).scan()) {}
    }

    Future<List<Track>> all() => db.select(db.tracks).get();

    setUp(() async {
      root = Directory.systemTemp.createTempSync('lumora_scan_');
      music = Directory(p.join(root.path, 'Music'))..createSync();
      art = Directory(p.join(root.path, 'art'));
      db = LumoraDb(NativeDatabase.memory());
      await db.into(db.folders).insert(FoldersCompanion.insert(path: music.path));
    });

    tearDown(() async {
      await db.close();
      root.deleteSync(recursive: true);
    });

    File put(String rel, [List<int>? bytes]) {
      final f = File(p.join(music.path, rel))..createSync(recursive: true);
      f.writeAsBytesSync(bytes ?? List.generate(4096, (i) => (i * 7919) & 0xff));
      return f;
    }

    test('broken and unicode files are listed by file name, never crash; empty and hidden files are not songs', () async {
      put('corrupt.mp3');
      put('empty.flac', []);
      put('._corrupt.mp3'); // what macOS leaves beside a copied song
      put('.half-written.m4a'); // a download still being moved into place
      put('日本語 ñ émoji 🎵.mp3');
      put('Album/Deep/nested.opus');
      put('notes.txt');
      put('cover.jpg');
      await scan();
      final titles = (await all()).map((t) => t.title).toSet();
      expect(titles, {'corrupt', '日本語 ñ émoji 🎵', 'nested'});
      for (final t in await all()) {
        expect(t.artist, 'Unknown artist');
        expect(t.durationMs, 0);
      }
    });

    test('.nomedia and hidden folders are skipped', () async {
      put('keep.mp3');
      put('WhatsApp Voice/.nomedia', []);
      put('WhatsApp Voice/PTT-001.opus');
      put('.thumbnails/x.mp3');
      await scan();
      expect((await all()).map((t) => t.title), ['keep']);
    });

    test('a deleted file disappears, favourites survive a changed file', () async {
      final a = put('a.mp3');
      final b = put('b.mp3');
      await scan();
      final ta = (await all()).firstWhere((t) => t.title == 'a');
      await db.toggleFavorite(ta);
      await db.markPlayed(ta.id);
      b.deleteSync();
      a.setLastModifiedSync(DateTime.now().add(const Duration(minutes: 5)));
      await scan();
      final rows = await all();
      expect(rows.map((t) => t.title), ['a']);
      expect(rows.single.favorite, isTrue);
      expect(rows.single.playCount, 1);
    });

    test('songs on a folder that is missing right now are kept (SD card out)', () async {
      put('a.mp3');
      await scan();
      final t = (await all()).single;
      await db.toggleFavorite(t);
      final away = Directory(p.join(root.path, 'unplugged'));
      music.renameSync(away.path); // the drive is gone
      await scan();
      expect((await all()).single.favorite, isTrue, reason: 'favourite lost while the drive was out');
      away.renameSync(music.path); // and back
      await scan();
      expect((await all()).length, 1);
    });

    test('removing a folder from settings removes its songs', () async {
      put('a.mp3');
      await scan();
      await (db.delete(db.folders)..where((f) => f.path.equals(music.path))).go();
      await scan();
      expect(await all(), isEmpty);
    });

    test('a second scan with nothing changed re-reads nothing', () async {
      put('a.mp3');
      await scan();
      final progress = await LibraryScanner(db, art.path).scan().last;
      expect(progress.total, 0);
    });

    test('search treats % and _ literally', () async {
      put('100% Pure.mp3');
      put('100 Ways.mp3');
      put('snake_case.mp3');
      put('snakeXcase.mp3');
      await scan();
      expect((await db.search('100%')).map((t) => t.title), ['100% Pure']);
      expect((await db.search('snake_')).map((t) => t.title), ['snake_case']);
      expect(await db.search("'; DROP TABLE tracks; --"), isEmpty);
      expect((await all()).length, 4);
    });
  });

  group('lyrics', () {
    test('UTF-8 BOM, UTF-16 LE/BE and Latin-1 files all decode', () {
      const text = '[00:01.00]Café — naïve ♪';
      expect(decodeText([0xEF, 0xBB, 0xBF, ...utf8.encode(text)]), text);
      final le = <int>[0xFF, 0xFE];
      final be = <int>[0xFE, 0xFF];
      for (final u in text.codeUnits) {
        le.addAll([u & 0xff, u >> 8]);
        be.addAll([u >> 8, u & 0xff]);
      }
      expect(decodeText(le), text);
      expect(decodeText(be), text);
      expect(decodeText(latin1.encode('[00:01.00]Café')), '[00:01.00]Café');
    });

    test('hostile input never throws', () {
      final rnd = math.Random(7);
      for (var i = 0; i < 300; i++) {
        final s = String.fromCharCodes(List.generate(rnd.nextInt(400), (_) => rnd.nextInt(0x3000)));
        parseLrc(s);
      }
      parseLrc('[offset:99999999999999999999999]\n[00:01.00]x');
      parseLrc('[99:99.999]overflow\n[0:0]zero\n[00:01.00]<00:01.00>');
      parseLrc('[' * 10000);
      expect(const Lyrics([]).indexAt(const Duration(seconds: 5)), -1);
    });

    test('lines are sorted and repeated stamps expand', () {
      final l = parseLrc('[00:20.00]b\n[00:05.00][00:30.00]a');
      expect(l.lines.map((x) => x.text), ['a', 'b', 'a']);
      expect(l.indexAt(const Duration(seconds: 25)), 1);
    });

    test('sidecar lookup handles missing, huge and odd-case files', () async {
      final d = Directory.systemTemp.createTempSync('lumora_lrc_');
      try {
        final song = p.join(d.path, 'song.mp3');
        File(song).writeAsBytesSync([1, 2, 3]);
        expect(await loadSidecarLyrics(song), isNull);
        File(p.join(d.path, 'song.txt')).writeAsBytesSync(List.filled(3 * 1024 * 1024, 0x41));
        expect(await loadSidecarLyrics(song), isNull, reason: 'a 3 MB file is not lyrics');
        File(p.join(d.path, 'song.Lrc')).writeAsStringSync('[00:01.00]hello');
        expect((await loadSidecarLyrics(song))?.lines.single.text, 'hello');
        expect(await loadLyrics(p.join(d.path, 'missing.mp3')), isNull);
        // lyrics/ subfolder beside the song
        final other = p.join(d.path, 'Ikimonogakari - ブルーバード.mp3');
        File(other).writeAsBytesSync([1, 2, 3]);
        Directory(p.join(d.path, 'lyrics')).createSync();
        File(p.join(d.path, 'lyrics', 'Ikimonogakari - ブルーバード.lrc')).writeAsStringSync('[00:02.00]sora');
        expect((await loadSidecarLyrics(other))?.lines.single.text, 'sora');
      } finally {
        d.deleteSync(recursive: true);
      }
    });
  });

  group('energy', () {
    ByteData pcm(int n, double Function(int) f) {
      final b = ByteData(n * 2);
      for (var i = 0; i < n; i++) {
        b.setInt16(i * 2, (f(i).clamp(-1.0, 1.0) * 32767).round(), Endian.little);
      }
      return b;
    }

    test('silence has no beats and no level', () {
      final m = energyFromPcm(pcm(8000 * 5, (_) => 0), 8000)!;
      expect(m.every((v) => v == 0), isTrue);
    });

    test('tiny, garbage and bad-rate input is rejected, not crashed on', () {
      expect(energyFromPcm(pcm(10, (_) => .5), 8000), isNull);
      expect(energyFromPcm(pcm(8000, (_) => .5), 0), isNull);
      expect(energyFromWav(Uint8List.fromList(List.filled(100, 7))), isNull);
      expect(energyFromWav(Uint8List(0)), isNull);
    });

    test('works at 44.1 kHz too, and loud parts read louder', () {
      const rate = 44100;
      final m = energyFromPcm(pcm(rate * 4, (i) => (i < rate * 2 ? .02 : .6) * math.sin(i * .05)), rate)!;
      final quiet = m[20] & 0x7f, loud = m[80] & 0x7f;
      expect(loud, greaterThan(quiet + 40));
    });

    test('missing file returns null', () async {
      expect(
        await loadEnergy(p.join(Directory.systemTemp.path, 'nope_${DateTime.now().microsecondsSinceEpoch}.mp3'), Directory.systemTemp.path),
        isNull,
      );
    });
  });

  group('player paths', () {
    test('every spelling of one file maps to the same key', () {
      final keys = {
        LumoraPlayer.key(r'C:\Music\A b.mp3'),
        LumoraPlayer.key(r'\\?\C:\Music\A b.mp3'),
        LumoraPlayer.key('//?/C:/Music/A b.mp3'),
        LumoraPlayer.key('file:///C:/Music/A%20b.mp3'),
        if (Platform.isWindows) LumoraPlayer.key(r'c:\music\a B.MP3'),
      };
      expect(keys.length, 1, reason: '$keys');
      expect(LumoraPlayer.key(r'\\?\UNC\nas\share\x.mp3'), LumoraPlayer.key(r'\\nas\share\x.mp3'));
      expect(LumoraPlayer.key('/home/me/Music/a.mp3'), Platform.isWindows ? '/home/me/music/a.mp3' : '/home/me/Music/a.mp3');
    });
  });
}
