import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import '../data/db.dart';
import '../data/providers.dart';
import '../theme/theme_controller.dart';

/// Asks for permissions on first run, adds the usual music folders, and refreshes the library.
Future<void> startup(Ref ref) async {
  final prefs = ref.read(prefsProvider);
  final db = ref.read(dbProvider);

  if (Platform.isAndroid) {
    // Android 13+ uses READ_MEDIA_AUDIO; older versions use storage.
    final audio = await Permission.audio.request();
    if (!audio.isGranted) await Permission.storage.request();
    await Permission.notification.request();
    ref.invalidate(musicAccessProvider);
  }

  if (prefs.getBool('seeded_folders') != true) {
    final candidates = <String>[
      if (Platform.isAndroid) ...['/storage/emulated/0/Music', '/storage/emulated/0/Download', '/storage/emulated/0/Audio'],
      if (Platform.isWindows) p.join(Platform.environment['USERPROFILE'] ?? '', 'Music'),
      if (Platform.isLinux) p.join(Platform.environment['HOME'] ?? '', 'Music'),
    ];
    for (final c in candidates) {
      if (Directory(c).existsSync()) {
        await db.into(db.folders).insert(FoldersCompanion.insert(path: c), mode: InsertMode.insertOrIgnore);
      }
    }
    await prefs.setBool('seeded_folders', true);
  }
  // Many people keep songs in Downloads on a computer: look there too (once, so removing
  // it in Settings sticks). A phone needs no folders: it finds songs anywhere.
  if (!Platform.isAndroid && prefs.getBool('seeded_downloads') != true) {
    final home = Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'] ?? '';
    final downloads = p.join(home, 'Downloads');
    if (home.isNotEmpty && Directory(downloads).existsSync()) {
      await db.into(db.folders).insert(FoldersCompanion.insert(path: downloads), mode: InsertMode.insertOrIgnore);
    }
    await prefs.setBool('seeded_downloads', true);
  }

  await ref.read(scanProvider.notifier).rescan();
}

final startupProvider = FutureProvider<void>(startup);

/// Android: can we read audio files? Desktop: always yes.
final musicAccessProvider = FutureProvider<bool>((ref) async {
  if (!Platform.isAndroid) return true;
  return await Permission.audio.isGranted || await Permission.storage.isGranted;
});

/// Asks again, or opens the app's system settings if the user said "don't ask again".
Future<void> requestMusicAccess(WidgetRef ref) async {
  final audio = await Permission.audio.request();
  var s = audio;
  if (!s.isGranted) s = await Permission.storage.request();
  // After two refusals Android stops asking: only its settings page can give access now.
  if (!s.isGranted && (audio.isPermanentlyDenied || s.isPermanentlyDenied)) await openAppSettings();
  ref.invalidate(musicAccessProvider);
  if (s.isGranted) await ref.read(scanProvider.notifier).rescan();
}
