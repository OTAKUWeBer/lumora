// Covers and tags for every format, through Lumora's own runner (so the Windows
// fallback through the OS is live).
//
//   flutter test integration_test/art_test.dart -d windows --dart-define=LUMORA_TEST_ART=<folder>
import 'dart:io';

import 'package:drift/drift.dart' show InsertMode;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lumora/data/db.dart';
import 'package:lumora/data/scanner.dart';
import 'package:path/path.dart' as p;

const artDir = String.fromEnvironment('LUMORA_TEST_ART');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('every format gets its cover, folder art, OS fallback', (t) async {
    expect(artDir, isNotEmpty);
    final tmp = Directory.systemTemp.createTempSync('lumora_art_');
    final db = LumoraDb(NativeDatabase.memory());
    await t.runAsync(() async {
      await db.into(db.folders).insert(FoldersCompanion.insert(path: artDir), mode: InsertMode.insertOrIgnore);
      await LibraryScanner(db, p.join(tmp.path, 'art')).scan().drain<void>();
    });
    final rows = (await t.runAsync(() => db.select(db.tracks).get()))!;
    final byName = {for (final r in rows) p.basename(r.path): r};
    for (final r in rows) {
      debugPrint('ART ${p.basename(r.path)} title=${r.title} art=${r.artPath != null} ms=${r.durationMs}');
    }
    const noArt = {'tone.wav', 'raw.aac', 'wv.wv'};
    for (final e in byName.entries) {
      if (noArt.contains(e.key)) continue;
      expect(e.value.artPath, isNotNull, reason: '${e.key} should have a cover');
      expect(File(e.value.artPath!).lengthSync(), greaterThan(64));
    }
    if (Platform.isWindows) {
      expect(byName['wma.wma']!.title, 'T', reason: 'WMA tags through Windows');
      expect(byName['wma.wma']!.durationMs, greaterThan(2000));
    }
    expect(byName['plain.wav']!.artPath, isNotNull, reason: 'Folder.JPG, any letter case');
    await t.runAsync(db.close);
    tmp.deleteSync(recursive: true);
  });
}
