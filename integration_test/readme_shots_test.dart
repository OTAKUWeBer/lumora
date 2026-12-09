// Takes the README screenshots from the real app, playing real songs from LUMORA_TEST_MUSIC.
// Run: flutter test integration_test/readme_shots_test.dart -d windows --dart-define=LUMORA_TEST_MUSIC=<folder> --dart-define=LUMORA_SHOTS=<folder> --dart-define=LUMORA_SHOT_SONG=<title>
//
//   flutter test integration_test/screens_test.dart -d windows \
//     --dart-define=LUMORA_TEST_MUSIC=<folder> --dart-define=LUMORA_SHOTS=<out folder>
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show InsertMode;
import 'package:flutter/material.dart';
import 'package:lumora/online/controller.dart';
import 'package:lumora/core/paths.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lumora/core/player.dart';
import 'package:lumora/data/db.dart';
import 'package:lumora/data/providers.dart';
import 'package:lumora/main.dart';
import 'package:lumora/theme/theme_controller.dart';
import 'package:lumora/theme/themes.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:shared_preferences/shared_preferences.dart';

const musicDir = String.fromEnvironment('LUMORA_TEST_MUSIC');
const shotsDir = String.fromEnvironment('LUMORA_SHOTS');
const song = String.fromEnvironment('LUMORA_SHOT_SONG');

Future<void> settle(WidgetTester t, [int frames = 12]) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> shot(WidgetTester t, String name) async {
  await settle(t, 10);
  await t.runAsync(() async {
    final rv = t.binding.renderViews.first;
    final layer = rv.debugLayer! as OffsetLayer;
    final img = await layer.toImage(Offset.zero & t.view.physicalSize);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$shotsDir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

Future<void> go(WidgetTester t, String label) async {
  final byText = find.text(label);
  await t.tap(byText.evaluate().isNotEmpty ? byText.first : find.byTooltip(label).first);
  await settle(t);
}

Future<void> openNowPlaying(WidgetTester t) async {
  await t.tap(find.byKey(const ValueKey('mini-player')));
  await settle(t, 15);
}

Future<void> back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await settle(t);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Never touch the real library, settings or caches of the Lumora on this machine.
  dataDirOverride = '${Directory.systemTemp.path}${Platform.pathSeparator}lumora_readme';
  SharedPreferences.setPrefix('lumora_readme.');
  // A fresh library every run, holding only the songs in LUMORA_TEST_MUSIC.
  final old = Directory(dataDirOverride!);
  if (old.existsSync()) old.deleteSync(recursive: true);

  testWidgets('readme screenshots', (t) async {
    Directory(shotsDir).createSync(recursive: true);
    MediaKit.ensureInitialized();
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear(); // every run starts from default settings (test keys only)
    await prefs.setBool('seeded_folders', true);
    await prefs.remove('theme');
    await prefs.remove('font');
    final c = ProviderContainer(overrides: [prefsProvider.overrideWithValue(prefs)]);
    final db = c.read(dbProvider);
    await db.into(db.folders).insert(FoldersCompanion.insert(path: musicDir), mode: InsertMode.insertOrIgnore);

    Future<void> size(Size logical, double dpr) async {
      t.view.devicePixelRatio = dpr;
      t.view.physicalSize = logical * dpr;
      await settle(t, 6);
    }

    await size(const Size(1440, 900), 1);
    await t.pumpWidget(UncontrolledProviderScope(container: c, child: const LumoraApp()));
    await t.runAsync(() => c.read(scanProvider.notifier).rescan());
    await settle(t);

    final tracks = c.read(tracksProvider).value!;
    final at = tracks.indexWhere((x) => x.title.toLowerCase().contains(song.toLowerCase()));
    Future<void> wait(int ms) => t.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
    await t.runAsync(() async {
      final player = c.read(playerProvider.notifier);
      await player.playQueue(tracks, start: at < 0 ? 0 : at);
      await Future<void>.delayed(const Duration(seconds: 3));
      await player.seek(const Duration(seconds: 47)); // well into the first verse, so lyrics are moving
      await Future<void>.delayed(const Duration(seconds: 2));
    });

    // ── desktop ──
    await shot(t, 'library');
    await openNowPlaying(t);
    await shot(t, 'now-playing');
    await t.sendKeyEvent(LogicalKeyboardKey.keyL);
    await wait(2500);
    await shot(t, 'lyrics');
    await t.sendKeyEvent(LogicalKeyboardKey.keyL);
    await settle(t);
    // A different song on each theme.
    Future<void> play(String title, [int seconds = 45]) => t.runAsync(() async {
      final player = c.read(playerProvider.notifier);
      final i = tracks.indexWhere((x) => x.title.toLowerCase().contains(title.toLowerCase()));
      if (i >= 0) await player.jump(i);
      await Future<void>.delayed(const Duration(seconds: 2));
      await player.seek(Duration(seconds: seconds));
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    });
    const themed = {
      'seventies': 'Get Lucky',
      'cyber': 'Take on Me',
      'terminal': 'Believer',
      'cassette': 'Bohemian Rhapsody',
      'sakura': 'Levitating',
      'tide': 'Viva La Vida',
    };
    for (final e in themed.entries) {
      c.read(themeProvider.notifier).select(themeById(e.key));
      await play(e.value);
      await settle(t);
      await shot(t, 'theme_${e.key}');
    }
    c.read(themeProvider.notifier).select(themeById('lumora'));
    await back(t);
    await play(song, 47);
    await go(t, 'Online');
    await t.enterText(find.byType(TextField).first, 'the weeknd');
    await t.runAsync(() => c.read(onlineProvider.notifier).search('the weeknd'));
    for (var i = 0; i < 8; i++) {
      await wait(500); // covers load from the network
      await t.pump();
    }
    await shot(t, 'online');

    // ── phone ──
    await size(const Size(412, 892), 2);
    await go(t, 'Library');
    await play('Heat Waves', 50);
    await shot(t, 'phone_library');
    await openNowPlaying(t);
    await shot(t, 'phone_now-playing');
    await play('Do I Wanna Know', 55);
    await t.tap(find.byTooltip('Lyrics (L)'));
    await wait(2500);
    await shot(t, 'phone_lyrics');
    await back(t);

    await t.runAsync(() => c.read(playerProvider.notifier).player.stop());
    t.view.reset();
  });
}
