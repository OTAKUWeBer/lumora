import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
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

  /// Android: our reader failed, ask the OS (main isolate, platform channel).
  bool needsTags = false;
}

/// Walks the library folders, reads tags for new or changed files in a background isolate,
/// caches one cover per album, and drops tracks whose files are gone.
class LibraryScanner {
  LibraryScanner(this.db, this.artDir, {this.full = false, this.hidden = const [], this.rules = const LibraryRules()});
  final LumoraDb db;
  final String artDir;

  /// Folders whose songs stay out of the library, whatever finds them.
  final List<String> hidden;

  /// What is left out by default; each can be switched off in Settings.
  final LibraryRules rules;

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
      final songs = await _walk(dir);
      if (songs == null) continue; // there, but can't be read right now (permission, network drive)
      reachable.add(folder);
      found.addAll(songs);
    }
    // On a phone, every song Android knows of, wherever it is. The folders above still
    // count, for anything Android hasn't indexed yet (a download a moment ago, say).
    final phone = Platform.isAndroid ? await _phoneSongs(rules.shortClips ? 30000 : 0) : null;
    final everywhere = phone?.songs;
    if (everywhere != null) found.addAll(everywhere);
    // Android lists no songs at all while it rebuilds its index: then only a song whose
    // file is really gone counts as deleted, so favourites and play counts survive it.
    final indexEmpty = everywhere != null && everywhere.isEmpty && known.isNotEmpty;

    bool under(String path, String root) => p.isWithin(root, path) || p.equals(root, path);
    found.removeWhere((k, _) => hidden.any((h) => under(k, h)) || rules.leavesOut(k) || (phone?.short.contains(k) ?? false));
    final removed = [
      for (final k in known.keys)
        if (!found.containsKey(k) &&
            (indexEmpty
                ? !File(k).existsSync()
                : everywhere != null
                // not on the phone any more, or hidden; kept while its SD card is out
                ? Directory(_storageRoot(k)).existsSync()
                // gone from a folder we could read, or no longer inside any library folder
                : (reachable.any((r) => under(k, r)) || !folders.any((r) => under(k, r)))))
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
      var parsed = await _parseInIsolate([for (final e in slice) (e.key, e.value)], artDir);
      if (Platform.isAndroid) parsed = await _androidFill(parsed);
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
  /// files and folders. A file or folder that vanishes or can't be read is skipped, never fatal.
  /// Null when [dir] itself can't be read: its songs are kept, not taken as deleted.
  static Future<Map<String, int>?> _walk(Directory dir) async {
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
        if (identical(d, dir)) return null;
        continue;
      }
      if (entries.any((e) => e is File && p.basename(e.path).toLowerCase() == '.nomedia')) continue;
      for (final e in entries) {
        final name = p.basename(e.path);
        // Hidden: macOS "._song.mp3" leftovers, a download still being written.
        if (name.startsWith('.')) continue;
        if (e is Directory) {
          pending.add(e);
        } else if (e is File && audioExtensions.contains(p.extension(name).toLowerCase())) {
          try {
            final s = e.statSync();
            if (s.size > 0) out[e.path] = s.modified.millisecondsSinceEpoch; // empty: a failed copy, not a song
          } catch (_) {}
        }
      }
    }
    return out;
  }

  static const _channel = MethodChannel('lumora/decode');

  /// Android's own list of songs on the phone and SD cards, with each file's modified time,
  /// and the clips it left out for being shorter than [minMs].
  /// Null when it can't be read, so the library is left as it is rather than emptied.
  static Future<({Map<String, int> songs, Set<String> short})?> _phoneSongs(int minMs) async {
    List<String> paths;
    Set<String> short;
    try {
      final r = await _channel.invokeMapMethod<String, Object?>('songs', {'minMs': minMs});
      if (r == null) return null;
      paths = [...(r['songs'] as List? ?? const []).whereType<String>()];
      short = {...(r['short'] as List? ?? const []).whereType<String>()};
    } catch (_) {
      return null;
    }
    final songs = await Isolate.run(() {
      final out = <String, int>{};
      for (final path in paths) {
        if (!audioExtensions.contains(p.extension(path).toLowerCase())) continue;
        try {
          final s = File(path).statSync();
          if (s.type == FileSystemEntityType.file && s.size > 0) out[path] = s.modified.millisecondsSinceEpoch;
        } catch (_) {}
      }
      return out;
    });
    return (songs: songs, short: short);
  }

  /// The storage a phone path lives on: /storage/emulated/0, or an SD card's /storage/XXXX-XXXX.
  static String _storageRoot(String path) {
    final parts = p.split(path);
    if (parts.length > 3 && parts[1] == 'storage') {
      return p.joinAll(parts.take(parts[2] == 'emulated' ? 4 : 3));
    }
    return p.dirname(path);
  }

  /// Android: for songs with no cover (or tags our reader can't parse), ask the phone.
  /// MediaStore also finds folder art (cover.jpg, AlbumArt.jpg) that Android won't let
  /// a music app read directly.
  Future<List<_Parsed>> _androidFill(List<_Parsed> parsed) async {
    final out = <_Parsed>[];
    for (final t in parsed) {
      if (t.artPath != null && !t.needsTags) {
        out.add(t);
        continue;
      }
      Map<Object?, Object?>? r;
      try {
        r = await _channel.invokeMapMethod<Object?, Object?>('meta', {'in': t.path, 'art': t.artPath == null});
      } catch (_) {}
      if (r == null) {
        out.add(t);
        continue;
      }
      String? str(String k) {
        final v = r![k];
        return v is String && v.trim().isNotEmpty ? v.trim() : null;
      }

      final art = r['art'];
      final artPath = t.artPath ?? (art is Uint8List ? storeArt(art, artDir) : null);
      final use = t.needsTags;
      out.add(
        _Parsed(
          t.path,
          t.modified,
          (use ? str('title') : null) ?? t.title,
          use ? str('artist') : t.artist,
          use ? str('album') : t.album,
          use ? str('albumArtist') : t.albumArtist,
          use ? str('genre') : t.genre,
          t.trackNo,
          t.discNo,
          t.year,
          use ? (int.tryParse(str('durationMs') ?? '') ?? t.durationMs) : t.durationMs,
          artPath,
        ),
      );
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
Future<List<_Parsed>> _parseInIsolate(List<(String, int)> files, String artDir) => Isolate.run(() {
  final covers = <String, String?>{};
  return [for (final (path, modified) in files) _parse(path, modified, artDir, covers)];
});

/// Saves cover bytes once, keyed by content, so identical art is stored once and
/// per-song art stays per-song. Returns the cached file's path.
String? storeArt(List<int> bytes, String artDir) {
  if (bytes.length < 64) return null;
  final png = bytes[0] == 0x89 && bytes[1] == 0x50;
  final f = File(p.join(artDir, '${md5.convert(bytes)}.${png ? 'png' : 'jpg'}'));
  try {
    if (!f.existsSync()) {
      f.parent.createSync(recursive: true);
      // Write then rename, so a crash never leaves a half-written cover behind.
      final tmp = File('${f.path}.part')..writeAsBytesSync(bytes, flush: true);
      tmp.renameSync(f.path);
    }
    return f.path;
  } catch (_) {
    return null;
  }
}

_Parsed _parse(String path, int modified, String artDir, Map<String, String?> covers) {
  final fallbackTitle = p.basenameWithoutExtension(path);
  String? clean(String? s) => (s == null || s.trim().isEmpty) ? null : s.trim();
  String? folder() => covers.putIfAbsent(p.dirname(path), () => _folderCover(p.dirname(path), artDir));
  try {
    final m = readMetadata(File(path), getImage: true);
    String? artPath;
    if (m.pictures.isNotEmpty) {
      final pic = m.pictures.firstWhere((x) => x.pictureType == PictureType.coverFront, orElse: () => m.pictures.first);
      artPath = storeArt(pic.bytes, artDir);
    }
    artPath ??= folder() ?? (Platform.isWindows ? _windowsCover(path, artDir) : null);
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
    // Lumora's tag reader doesn't know this format (WMA, raw AAC, ...): ask the OS.
    final w = Platform.isWindows ? _windowsTags(path) : null;
    final art = folder() ?? (Platform.isWindows ? _windowsCover(path, artDir) : null);
    return _Parsed(
      path,
      modified,
      clean(w?[0]) ?? fallbackTitle,
      clean(w?[1]),
      clean(w?[2]),
      clean(w?[3]),
      null,
      null,
      null,
      null,
      int.tryParse(w?[4] ?? '') ?? 0,
      art,
    )..needsTags = !Platform.isWindows;
  }
}

/// A cover image next to the songs (cover.jpg, Folder.jpg, AlbumArt_..._Large.jpg, ...),
/// copied into Lumora's own art cache. Names are matched case-insensitively, and only a
/// file we can actually read counts (Android lists photos it won't let a music app open).
String? _folderCover(String dir, String artDir) {
  final List<File> images;
  try {
    images = [
      for (final e in Directory(dir).listSync(followLinks: false))
        if (e is File && RegExp(r'\.(jpe?g|png)$', caseSensitive: false).hasMatch(e.path)) e,
    ];
  } catch (_) {
    return null;
  }
  int rank(File f) {
    final n = p.basenameWithoutExtension(f.path).toLowerCase();
    const names = ['cover', 'folder', 'front', 'album', 'albumartsmall'];
    final i = names.indexOf(n);
    if (i >= 0) return i;
    if (n.startsWith('albumart') && n.endsWith('large')) return 0;
    if (n.startsWith('albumart') || n.startsWith('cover')) return 6;
    return -1;
  }

  final ranked = images.where((f) => rank(f) >= 0).toList()..sort((a, b) => rank(a) - rank(b));
  for (final f in ranked) {
    try {
      final bytes = f.readAsBytesSync();
      if (bytes.length > 64 && bytes.length < 30 * 1024 * 1024) return storeArt(bytes, artDir);
    } catch (_) {}
  }
  return null;
}

typedef _TagsC = ffi.Int32 Function(ffi.Pointer<Utf16>, ffi.Pointer<Utf16>, ffi.Int32);
typedef _TagsDart = int Function(ffi.Pointer<Utf16>, ffi.Pointer<Utf16>, int);

_TagsDart? _native(String name) {
  try {
    return ffi.DynamicLibrary.executable().lookupFunction<_TagsC, _TagsDart>(name);
  } catch (_) {
    return null; // running under a host that isn't Lumora's own runner (unit tests)
  }
}

/// title, artist, album, album artist, duration ms, from Windows' own tag handlers.
List<String>? _windowsTags(String path) {
  final f = _native('lumora_shell_tags');
  if (f == null) return null;
  const cap = 4096;
  final a = path.toNativeUtf16(), out = calloc<ffi.Uint16>(cap).cast<Utf16>();
  try {
    if (f(a, out, cap) != 0) return null;
    final parts = out.toDartString().split('\t');
    return parts.length == 5 ? parts : null;
  } finally {
    calloc
      ..free(a)
      ..free(out);
  }
}

/// The cover Windows Explorer would show for the file, if it has one.
String? _windowsCover(String path, String artDir) {
  final f = _native('lumora_shell_cover');
  if (f == null) return null;
  final tmp = p.join(Directory.systemTemp.path, 'lumora_cover_${Isolate.current.hashCode}_${path.hashCode}.png');
  final a = path.toNativeUtf16(), b = tmp.toNativeUtf16();
  try {
    if (f(a, b, 600) != 0) return null;
    return storeArt(File(tmp).readAsBytesSync(), artDir);
  } catch (_) {
    return null;
  } finally {
    calloc
      ..free(a)
      ..free(b);
    try {
      File(tmp).deleteSync();
    } catch (_) {}
  }
}

/// Audio that isn't music, left out of the library unless switched back on in Settings.
class LibraryRules {
  const LibraryRules({this.chatAudio = true, this.recordings = true, this.shortClips = true});

  /// WhatsApp voice notes and audio sent in chats.
  final bool chatAudio;

  /// Call recordings and voice recorder files.
  final bool recordings;

  /// Clips under 30 seconds (on a phone, where Android knows every file's length).
  final bool shortClips;

  static const _recordingFolders = {
    'recordings',
    'call recordings',
    'callrecordings',
    'call recorder',
    'callrecorder',
    'call_rec',
    'sound_recorder',
    'soundrecorder',
    'voice recorder',
    'voicerecorder',
    'recorder',
    'voice recordings',
  };

  bool leavesOut(String path) {
    final folders = p.split(p.dirname(path)).map((s) => s.toLowerCase());
    if (chatAudio && folders.any((f) => f.startsWith('whatsapp') || f == 'com.whatsapp' || f == 'com.whatsapp.w4b')) return true;
    if (recordings && folders.any(_recordingFolders.contains)) return true;
    return false;
  }
}
