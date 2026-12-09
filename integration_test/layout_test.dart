import 'dart:io';
// Layout sweep: every theme × every screen × phone/desktop × normal/largest text.
// Any overflow or exception fails the test with the exact combination.
//
//   flutter test integration_test/layout_test.dart -d windows --dart-define=LUMORA_TEST_MUSIC=<folder>
import 'package:drift/drift.dart' show InsertMode;
import 'package:flutter/material.dart';
import 'package:lumora/core/paths.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lumora/data/db.dart';
import 'package:lumora/data/providers.dart';
import 'package:lumora/features/library/library_screen.dart';
import 'package:lumora/features/now_playing/now_playing.dart';
import 'package:lumora/features/settings/themes_screen.dart';
import 'package:lumora/core/player.dart';
import 'package:lumora/main.dart';
import 'package:lumora/theme/theme_controller.dart';
import 'package:lumora/theme/themes.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:shared_preferences/shared_preferences.dart';

const musicDir = String.fromEnvironment('LUMORA_TEST_MUSIC');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Never touch the real library, settings or caches of the Lumora on this machine.
  dataDirOverride = '${Directory.systemTemp.path}${Platform.pathSeparator}lumora_it';
  SharedPreferences.setPrefix('lumora_it.');

  testWidgets('no overflow anywhere', (t) async {
    MediaKit.ensureInitialized();
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear(); // every run starts from default settings (test keys only)
    await prefs.setBool('seeded_folders', true);
    await prefs.setBool('motion', false); // still frames: faster, and layout is what we test
    final c = ProviderContainer(overrides: [prefsProvider.overrideWithValue(prefs)]);
    final db = c.read(dbProvider);
    await db.into(db.folders).insert(FoldersCompanion.insert(path: musicDir), mode: InsertMode.insertOrIgnore);
    await t.pumpWidget(UncontrolledProviderScope(container: c, child: const LumoraApp()));
    await t.runAsync(() => c.read(scanProvider.notifier).rescan());
    await t.pump(const Duration(milliseconds: 300));
    final tracks = c.read(tracksProvider).value!;
    await t.runAsync(() => c.read(playerProvider.notifier).playQueue(tracks));

    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    final failures = <String>[];
    Future<void> check(String where) async {
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 120));
      }
      final e = t.takeException();
      if (e != null) failures.add('$where: ${e.toString().split('\n').first}');
    }

    Future<void> tab(String label) async {
      // Some themes upper-case headings; phone nav may show icons only (tooltip).
      final want = label.toLowerCase();
      final f = find.byWidgetPredicate(
        (w) => (w is Text && w.data?.toLowerCase() == want) || (w is Tooltip && w.message?.toLowerCase() == want),
      );
      if (f.evaluate().isEmpty) {
        failures.add('cannot find "$label"');
        return;
      }
      await t.tap(f.first, warnIfMissed: false);
    }

    const sizes = {'phone360': (Size(360, 740), 3.0), 'phone412': (Size(412, 915), 2.6), 'desktop': (Size(1280, 800), 1.0)};
    for (final MapEntry(key: sizeName, value: (size, dpr)) in sizes.entries) {
      t.view.devicePixelRatio = dpr;
      t.view.physicalSize = size * dpr;
      for (final scale in [1.0, 1.25]) {
        c.read(textScaleProvider.notifier).set(scale);
        for (final th in lumoraThemes) {
          c.read(themeProvider.notifier).select(th);
          final at = '$sizeName x$scale ${th.id}';
          await tab('Library');
          await check('$at library');
          c.read(libraryQueryProvider.notifier).state = 'a';
          await check('$at search');
          c.read(libraryQueryProvider.notifier).state = '';
          await tab('Albums');
          await check('$at albums');
          await tab('Songs');
          await tab('Playlists');
          await check('$at playlists');
          await tab('Settings');
          await check('$at settings');
          await t.drag(find.byType(Scrollable).first, const Offset(0, -2000), warnIfMissed: false);
          await check('$at settings-bottom');
          nav.push(MaterialPageRoute<void>(builder: (_) => const ThemesScreen()));
          await check('$at themes');
          nav.pop();
          nav.push(NowPlayingScreen.route());
          await check('$at now-playing');
          await t.sendKeyEvent(LogicalKeyboardKey.keyL);
          await check('$at lyrics');
          nav.pop();
          await check('$at back');
        }
      }
    }
    c.read(textScaleProvider.notifier).set(1);
    await t.runAsync(() => c.read(playerProvider.notifier).player.stop());
    t.view.reset();
    expect(failures, isEmpty, reason: failures.join('\n'));
  });
}
