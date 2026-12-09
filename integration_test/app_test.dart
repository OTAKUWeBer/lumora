// Runs the real app on the desktop: scans a folder, plays a song, opens Now Playing,
// shows synced lyrics and cycles every theme.
//
//   flutter test integration_test -d windows --dart-define=LUMORA_TEST_MUSIC=<folder>
import 'package:drift/drift.dart' show InsertMode;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lumora/core/paths.dart';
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
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

const musicDir = String.fromEnvironment('LUMORA_TEST_MUSIC');

Future<void> settle(WidgetTester t, [int frames = 20]) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

/// Android: the test runner reinstalls the app, so the harness grants access via adb
/// while we wait here.
Future<void> waitForAccess(WidgetTester t) async {
  if (!Platform.isAndroid) return;
  for (var i = 0; i < 60 && !await Permission.audio.isGranted; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
  }
  expect(await Permission.audio.isGranted, isTrue, reason: 'READ_MEDIA_AUDIO not granted');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Never touch the real library, settings or caches of the Lumora on this machine.
  dataDirOverride = '${Directory.systemTemp.path}${Platform.pathSeparator}lumora_it';
  SharedPreferences.setPrefix('lumora_it.');

  testWidgets('scan, play, now playing, lyrics, themes', (tester) async {
    expect(musicDir, isNotEmpty, reason: 'pass --dart-define=LUMORA_TEST_MUSIC=<folder>');
    MediaKit.ensureInitialized();
    await waitForAccess(tester);
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear(); // every run starts from default settings (test keys only)
    await prefs.setBool('seeded_folders', true);
    final c = ProviderContainer(overrides: [prefsProvider.overrideWithValue(prefs)]);
    final db = c.read(dbProvider);
    await db.into(db.folders).insert(FoldersCompanion.insert(path: musicDir), mode: InsertMode.insertOrIgnore);

    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const LumoraApp()));
    await tester.runAsync(() => c.read(scanProvider.notifier).rescan());
    await settle(tester);

    // Library lists every format.
    for (final title in ['Headlights', 'Overpass', 'Last Exit', 'Cream Stock', 'Vermilion', 'Stamp']) {
      expect(find.text(title), findsWidgets, reason: '$title should be in the library');
    }

    // Tap a song → it really plays.
    await tester.tap(find.text('Headlights').first);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 3)));
    await settle(tester, 5);
    final s = c.read(playerProvider);
    expect(s.current?.title, 'Headlights');
    expect(s.playing, isTrue);
    final pos = c.read(playerProvider.notifier).player.state.position;
    expect(pos, greaterThan(const Duration(milliseconds: 500)), reason: 'audio position should advance');
    debugPrint('▶ playing ${s.current?.title} at $pos of ${s.duration}');

    // Mini player is docked at the bottom.
    expect(find.text('The Lamps'), findsWidgets);

    // Next / previous across formats (mp3 → flac).
    await tester.runAsync(() => c.read(playerProvider.notifier).next());
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await settle(tester, 5);
    debugPrint('⏭ next is ${c.read(playerProvider).current?.title}, playing=${c.read(playerProvider).playing}');
    expect(c.read(playerProvider).playing, isTrue);
    await tester.runAsync(() async {
      final p = c.read(playerProvider.notifier);
      await p.jump(c.read(playerProvider).queue.indexWhere((x) => x.title == 'Headlights'));
    });
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));

    // Library search filters in place.
    await tester.enterText(find.byType(TextField).first, 'ivy');
    await settle(tester, 5);
    expect(find.text('Cream Stock'), findsWidgets);
    expect(find.text('Overpass'), findsNothing);
    await tester.enterText(find.byType(TextField).first, '');
    await settle(tester, 5);

    // Tap the docked mini player → Now Playing; L shows lyrics.
    await tester.tap(find.byKey(const ValueKey('mini-player')));
    await settle(tester);
    expect(find.text('NOW PLAYING'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await settle(tester);
    expect(find.textContaining('Two hundred twenty hertz'), findsOneWidget, reason: 'sidecar .lrc should load');

    // Every theme renders without throwing, on Now Playing and in the library.
    for (final th in lumoraThemes) {
      c.read(themeProvider.notifier).select(th);
      await settle(tester, 6);
      expect(tester.takeException(), isNull, reason: 'theme ${th.id}');
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    for (final th in lumoraThemes) {
      c.read(themeProvider.notifier).select(th);
      await settle(tester, 4);
      expect(tester.takeException(), isNull, reason: 'theme ${th.id}');
    }
    c.read(themeProvider.notifier).select(lumoraThemes.first);

    // ── playback scenarios ──
    final pl = c.read(playerProvider.notifier);
    Future<void> wait(int ms) => tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
    String playingUri() => LumoraPlayer.key(pl.player.state.playlist.medias[pl.player.state.playlist.index].uri);
    String shownUri() => LumoraPlayer.key(c.read(playerProvider).current!.path);
    final all = c.read(tracksProvider).value!;

    // Shuffle: what the app shows must be what libmpv plays, through several skips.
    await tester.runAsync(() => pl.playQueue(all));
    await wait(800);
    await tester.runAsync(pl.toggleShuffle);
    await wait(500);
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(pl.next);
      await wait(700);
      await tester.pump();
      expect(shownUri(), playingUri(), reason: 'shuffle: shown song != playing song (skip $i)');
    }
    await tester.runAsync(pl.toggleShuffle);
    await wait(500);
    expect(shownUri(), playingUri(), reason: 'after unshuffle');

    // Add next: lands right after the current song.
    final cur = c.read(playerProvider).index;
    final extra = all.firstWhere((x) => x.path != c.read(playerProvider).current!.path);
    await tester.runAsync(() => pl.addNext(extra));
    await wait(500);
    expect(c.read(playerProvider).queue[cur + 1].path, extra.path);
    expect(c.read(playerProvider).queue.length, all.length + 1);

    // A song deleted from disk (or unreadable) mid-queue is skipped, playback continues.
    final ghost = all.first.copyWith(path: '${all.first.path}.deleted.mp3', id: -1);
    final real = all.firstWhere((x) => x.title == 'Headlights');
    final other = all.firstWhere((x) => x.title != 'Headlights');
    await tester.runAsync(() => pl.playQueue([ghost, real, other]));
    await wait(3000);
    await tester.pump();
    expect(c.read(playerProvider).current?.title, 'Headlights', reason: 'stuck on a missing file');
    expect(pl.player.state.playing, isTrue);

    // Everything broken: no endless skip loop, no crash.
    await tester.runAsync(() => pl.playQueue([ghost, ghost.copyWith(path: '${ghost.path}2')]));
    await wait(2500);
    expect(tester.takeException(), isNull);

    // Hammer next/previous: no exception, ends in a sane state.
    await tester.runAsync(() => pl.playQueue(all));
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(i.isEven ? pl.next : pl.previous);
    }
    await wait(1500);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(shownUri(), playingUri(), reason: 'after rapid skipping');

    // Seek far past the end and before the start.
    await tester.runAsync(() => pl.seek(const Duration(hours: 5)));
    await tester.runAsync(() => pl.seek(Duration.zero));
    await wait(500);
    expect(tester.takeException(), isNull);

    // Empty queue request is ignored.
    await tester.runAsync(() => pl.playQueue(const []));

    await tester.runAsync(() => pl.player.stop());
    await settle(tester, 3);
  });
}
