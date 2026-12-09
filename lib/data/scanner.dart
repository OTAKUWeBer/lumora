import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

import 'db.dart';

const audioExtensions = {
  '.mp3',
  '.mp2',
  '.flac',
  '.m4a',
  '.m4b',
  '.mp4',
  '.aac',
  '.alac',
  '.ogg',
  '.oga',
  '.opus',
  '.wav',
  '.aiff',
  '.aif',
  '.aifc',
  '.wma',
  '.ape',
  '.wv',
  '.tta',
  '.mpc',
  '.dsf',
  '.dff',
  '.mka',
  '.webm',
  '.ac3',
  '.eac3',
  '.dts',
  '.amr',
  '.3gp',
  '.caf',
  '.spx',
};

class ScanProgress {
  const ScanProgress(this.done, this.total, {this.finished = false});
  final int done, total;
  final bool finished;
}

/// Parsed tags, plain data so it can cross isolates.
class _Parsed {
  _Parsed(
    this.path,
    this.modified,
    this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.genre,
    this.trackNo,
    this.discNo,
    this.year,
    this.durationMs,
    this.artPath,
  );
  final String path;
  final int modified;
  final String title;
  final String? artist, album, albumArtist, genre, artPath;
  final int? trackNo, discNo, year;
  final int durationMs;
}

/// Walks the library folders, reads tags for new or changed files in a background isolate,
/// caches one cover per album, and drops tracks whose files are gone.
class LibraryScanner {
  LibraryScanner(this.db, this.artDir, {this.full = false});
  final LumoraDb db;
  final String artDir;

  /// Re-read every file, not only new or changed ones.
  final bool full;

  Stream<ScanProgress> scan() async* {
    final folders = (await db.select(db.folders).get()).map((f) => f.path).toList();
    final known = {for (final t in await db.select(db.tracks).get()) t.path: t.fileModified};

    final found = <String, int>{};
    // Folders we could actually read. Songs under a folder that is missing right now
    // (SD card out, USB drive unplugged, permission revoked) are kept, with their
    // favourites and play counts, until the folder is back or removed from settings.
    final reachable = <String>[];
    for (final folder in folders) {
      final dir = Directory(folder);
      if (!dir.existsSync()) continue;
      reachable.add(folder);
      found.addAll(await _walk(dir));
    }

    bool under(String path, String root) => p.isWithin(root, path) || p.equals(root, path);
    final removed = [
      for (final k in known.keys)
        if (!found.containsKey(k) &&
            // gone from a folder we could read, or no longer inside any library folder
            (reachable.any((r) => under(k, r)) || !folders.any((r) => under(k, r))))
          k,
    ];
    for (var i = 0; i < removed.length; i += 500) {
      final chunk = removed.sublist(i, (i + 500).clamp(0, removed.length));
      await (db.delete(db.tracks)..where((t) => t.path.isIn(chunk))).go();
    }

    final todo = [
      for (final e in found.entries)
        if (full || known[e.key] != e.value) MapEntry(e.key, e.value),
    ];
    yield ScanProgress(0, todo.length);

    const batch = 40;
    for (var i = 0; i < todo.length; i += batch) {
      final slice = todo.sublist(i, (i + batch).clamp(0, todo.length));
      final parsed = await _parseInIsolate([for (final e in slice) (e.key, e.value)], artDir);
      await db.batch((b) {
        for (final t in parsed) {
          final row = TracksCompanion.insert(
            path: t.path,
            title: t.title,
            artist: Value(t.artist ?? 'Unknown artist'),
            album: Value(t.album ?? 'Unknown album'),
            albumArtist: Value(t.albumArtist),
            genre: Value(t.genre),
            trackNo: Value(t.trackNo),
            discNo: Value(t.discNo),
            year: Value(t.year),
            durationMs: Value(t.durationMs),
            artPath: Value(t.artPath),
            fileModified: t.modified,
          );
          b.insert(
            db.tracks,
            row,
            onConflict: DoUpdate((_) => row.copyWith(favorite: const Value.absent()), target: [db.tracks.path]),
          );
        }
      });
      yield ScanProgress(i + slice.length, todo.length);
    }
    await _pruneArt();
    yield ScanProgress(todo.length, todo.length, finished: true);
  }

  /// Every audio file under [dir] with its modified time. Skips folders marked with
  /// `.nomedia` (Android's "not music": voice notes, ringtones, app caches) and hidden
  /// folders. A file or folder that vanishes or can't be read is skipped, never fatal.
  static Future<Map<String, int>> _walk(Directory dir) async {
    final out = <String, int>{};
    final pending = [dir];
    while (pending.isNotEmpty) {
      final d = pending.removeLast();
      final entries = <FileSystemEntity>[];
      try {
        await for (final e in d.list(followLinks: false)) {
          entries.add(e);
        }
      } catch (_) {
        continue;
      }
      if (entries.any((e) => e is File && p.basename(e.path).toLowerCase() == '.nomedia')) continue;
      for (final e in entries) {
        final name = p.basename(e.path);
        if (e is Directory) {
          if (!name.startsWith('.')) pending.add(e);
        } else if (e is File && audioExtensions.contains(p.extension(name).toLowerCase())) {
          try {
            out[e.path] = e.statSync().modified.millisecondsSinceEpoch;
          } catch (_) {}
        }
      }
    }
    return out;
  }

  /// Deletes cached covers no song points at any more.
  Future<void> _pruneArt() async {
    final dir = Directory(artDir);
    if (!dir.existsSync()) return;
    final used = {for (final t in await db.select(db.tracks).get()) ?t.artPath};
    try {
      for (final f in dir.listSync().whereType<File>()) {
        if (!used.contains(f.path)) f.deleteSync();
      }
    } catch (_) {}
  }
}

/// Top-level on purpose: a closure created inside a method would capture the scanner
/// (and its database connection), which cannot be sent to another isolate.
Future<List<_Parsed>> _parseInIsolate(List<(String, int)> files, String artDir) =>
    Isolate.run(() => [for (final (path, modified) in files) _parse(path, modified, artDir)]);

_Parsed _parse(String path, int modified, String artDir) {
  final fallbackTitle = p.basenameWithoutExtension(path);
  try {
    final m = readMetadata(File(path), getImage: true);
    String? artPath;
    if (m.pictures.isNotEmpty) {
      // The song's own cover: prefer the front cover, keyed by the image bytes so
      // identical art is stored once and per-song art stays per-song.
      final pic = m.pictures.firstWhere((x) => x.pictureType == PictureType.coverFront, orElse: () => m.pictures.first);
      final key = md5.convert(pic.bytes).toString();
      final ext = pic.mimetype.contains('png') ? 'png' : 'jpg';
      final f = File(p.join(artDir, '$key.$ext'));
      if (!f.existsSync()) {
        f.parent.createSync(recursive: true);
        // Write then rename, so a crash never leaves a half-written cover behind.
        final tmp = File('${f.path}.part')..writeAsBytesSync(pic.bytes, flush: true);
        tmp.renameSync(f.path);
      }
      artPath = f.path;
    } else {
      artPath = _folderCover(path);
    }
    String? clean(String? s) => (s == null || s.trim().isEmpty) ? null : s.trim();
    return _Parsed(
      path,
      modified,
      clean(m.title) ?? fallbackTitle,
      clean(m.artist),
      clean(m.album),
      clean(m.albumArtist),
      m.genres.isEmpty ? null : m.genres.first,
      m.trackNumber,
      m.discNumber,
      m.year?.year,
      m.duration?.inMilliseconds ?? 0,
      artPath,
    );
  } catch (_) {
    return _Parsed(path, modified, fallbackTitle, null, null, null, null, null, null, null, 0, _folderCover(path));
  }
}

String? _folderCover(String trackPath) {
  for (final n in const ['cover.jpg', 'cover.png', 'folder.jpg', 'folder.png', 'front.jpg', 'album.jpg']) {
    final f = File(p.join(p.dirname(trackPath), n));
    if (f.existsSync()) return f.path;
  }
  return null;
}
