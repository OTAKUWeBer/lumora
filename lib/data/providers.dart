import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import '../core/paths.dart';

import '../theme/theme_controller.dart';
import 'db.dart';
import 'scanner.dart';

final dbProvider = Provider<LumoraDb>((ref) {
  final db = LumoraDb();
  ref.onDispose(db.close);
  return db;
});

final tracksProvider = StreamProvider<List<Track>>((ref) => ref.watch(dbProvider).watchTracks());
final albumsProvider = StreamProvider<List<AlbumRow>>((ref) => ref.watch(dbProvider).watchAlbums());
final favoritesProvider = StreamProvider<List<Track>>((ref) => ref.watch(dbProvider).watchFavorites());
final mostPlayedProvider = StreamProvider<List<Track>>((ref) => ref.watch(dbProvider).watchMostPlayed());
final playlistsProvider = StreamProvider<List<PlaylistInfo>>((ref) => ref.watch(dbProvider).watchPlaylists());
final playlistTracksProvider = StreamProvider.autoDispose.family<List<Track>, int>((ref, id) => ref.watch(dbProvider).watchPlaylistTracks(id));
final foldersProvider = StreamProvider<List<Folder>>((ref) => ref.watch(dbProvider).select(ref.watch(dbProvider).folders).watch());

final scanProvider = NotifierProvider<ScanController, ScanProgress?>(ScanController.new);

class ScanController extends Notifier<ScanProgress?> {
  Future<void>? _running;
  bool _again = false;
  DateTime? _lastScan;

  /// For "came back to the app": skip if the library was read less than a minute ago,
  /// so alt-tabbing on desktop never re-walks a big library.
  Future<void> refreshIfStale() async {
    final last = _lastScan;
    if (last != null && DateTime.now().difference(last) < const Duration(minutes: 1)) return;
    await rescan();
  }

  @override
  ScanProgress? build() => null;

  Future<void> addFolder(String path) async {
    await ref.read(dbProvider).into(ref.read(dbProvider).folders).insert(FoldersCompanion.insert(path: path), mode: InsertMode.insertOrIgnore);
    await rescan();
  }

  Future<void> removeFolder(String path) async {
    final db = ref.read(dbProvider);
    await (db.delete(db.folders)..where((f) => f.path.equals(path))).go();
    await rescan();
  }

  /// Switches one of the "leave out" rules and refreshes the library.
  Future<void> setRule(String key, bool on) async {
    await ref.read(prefsProvider).setBool(key, on);
    ref.invalidate(libraryRulesProvider);
    await rescan();
  }

  /// Keeps a folder's songs out of the library (WhatsApp audio, say), or lets them back in.
  Future<void> setHidden(String path, bool hide) async {
    final now = [...ref.read(hiddenFoldersProvider)]..remove(path);
    if (hide) now.add(path);
    await ref.read(prefsProvider).setStringList('hidden_folders', now);
    ref.read(hiddenFoldersProvider.notifier).state = now;
    await rescan();
  }

  /// Bump when the scanner learns something new, so old libraries get re-read once.
  static const _scannerVersion = 3; // 3: OS fallback for covers and tags

  /// Safe to call any time. A request during a scan runs once more right after it,
  /// and every caller's future completes only after a scan that started after
  /// their request has finished (so "Add folder" and pull-to-refresh really wait).
  Future<void> rescan() {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = _loop();
  }

  Future<void> _loop() async {
    try {
      do {
        _again = false;
        await _scanOnce();
      } while (_again);
    } finally {
      _running = null;
    }
  }

  Future<void> _scanOnce() async {
    try {
      // Without music access (refused, or reset by Android for an app unused for months)
      // the phone reports no songs at all. Taken as "every song deleted", that would drop
      // favourites and play counts: leave the library as it is until access is back.
      if (Platform.isAndroid && !await Permission.audio.isGranted && !await Permission.storage.isGranted) return;
      _lastScan = DateTime.now();
      final prefs = ref.read(prefsProvider);
      final full = (prefs.getInt('scanner_version') ?? 0) < _scannerVersion;
      final scanner = LibraryScanner(
        ref.read(dbProvider),
        await dataPath('art'),
        full: full,
        hidden: ref.read(hiddenFoldersProvider),
        rules: ref.read(libraryRulesProvider),
      );
      await for (final s in scanner.scan()) {
        state = s;
      }
      if (full) await prefs.setInt('scanner_version', _scannerVersion);
    } catch (e, st) {
      debugPrint('Library scan failed: $e');
      debugPrintStack(stackTrace: st);
      state = ScanProgress(state?.done ?? 0, state?.total ?? 0, finished: true);
    }
  }
}

/// Folders kept out of the library.
final hiddenFoldersProvider = StateProvider<List<String>>((ref) => ref.read(prefsProvider).getStringList('hidden_folders') ?? const []);

/// What the library leaves out; all on unless switched off in Settings.
final libraryRulesProvider = Provider<LibraryRules>((ref) {
  final prefs = ref.read(prefsProvider);
  return LibraryRules(
    chatAudio: prefs.getBool('skip_chat_audio') ?? true,
    recordings: prefs.getBool('skip_recordings') ?? true,
    shortClips: prefs.getBool('skip_short') ?? true,
  );
});
