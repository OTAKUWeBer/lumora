// Renders the real app at desktop and phone sizes and saves screenshots for review.
//
//   flutter test integration_test/screens_test.dart -d windows \
//     --dart-define=LUMORA_TEST_MUSIC=<folder> --dart-define=LUMORA_SHOTS=<out folder>
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show InsertMode;
import 'package:flutter/material.dart';
import 'package:lumora/core/paths.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lumora/core/energy.dart';
import 'package:lumora/core/player.dart';
import 'package:lumora/core/pulse.dart';
import 'package:lumora/data/db.dart';
import 'package:lumora/data/providers.dart';
import 'package:lumora/main.dart';
import 'package:lumora/theme/theme_controller.dart';
import 'package:lumora/theme/themes.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:shared_preferences/shared_preferences.dart';

const musicDir = String.fromEnvironment('LUMORA_TEST_MUSIC');
const shotsDir = String.fromEnvironment('LUMORA_SHOTS');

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
  dataDirOverride = '${Directory.systemTemp.path}${Platform.pathSeparator}lumora_it';
  SharedPreferences.setPrefix('lumora_it.');

  testWidgets('screens', (t) async {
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
    await t.runAsync(() async {
      await c.read(playerProvider.notifier).playQueue(tracks, start: tracks.indexWhere((x) => x.title == 'Headlights'));
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    final probe = Directory('${Directory.systemTemp.path}/lumora_energy_test');
    if (probe.existsSync()) probe.deleteSync(recursive: true);
    for (final tr in tracks) {
      final sw = Stopwatch()..start();
      final map = await t.runAsync(() => loadEnergy(tr.path, probe.path));
      debugPrint('ENERGY ${tr.path.split('.').last} frames=${map?.length} beats=${map?.where((v) => v & 0x80 != 0).length} ${sw.elapsedMilliseconds}ms');
      if (tr.title == 'Headlights') expect(map, isNotNull, reason: 'native decode failed');
    }
    // The music pulse must actually move while a song plays (on a theme that follows
    // the beat; calm themes leave the pulse engine idle on purpose).
    c.read(themeProvider.notifier).select(themeById('cyber'));
    await settle(t);
    final pulse = c.read(pulseProvider);
    var peak = 0.0, beats = 0;
    for (var i = 0; i < 40; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
      peak = peak > pulse.value.level ? peak : pulse.value.level;
      if (pulse.value.beat > .9) beats++;
    }
    debugPrint('PULSE peak=${peak.toStringAsFixed(2)} beats=$beats');
    expect(peak, greaterThan(.05), reason: 'live loudness never moved');
    c.read(themeProvider.notifier).select(themeById('lumora'));
    await settle(t);

    // ── desktop ──
    await shot(t, 'd1_library');
    await t.enterText(find.byType(TextField).first, 'ivy');
    await shot(t, 'd2_search');
    await t.tap(find.byIcon(Icons.close_rounded).first);
    await settle(t);
    await go(t, 'Albums');
    await shot(t, 'd3_albums');
    await openNowPlaying(t);
    await shot(t, 'd4_now_playing');
    await t.sendKeyEvent(LogicalKeyboardKey.keyL);
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await shot(t, 'd5_lyrics');
    await t.sendKeyEvent(LogicalKeyboardKey.keyL);
    await settle(t);
    for (final id in ['seventies', 'cyber', 'terminal', 'pocket', 'paper', 'cassette']) {
      c.read(themeProvider.notifier).select(themeById(id));
      await shot(t, 'd6_now_$id');
    }
    c.read(themeProvider.notifier).select(themeById('lumora'));
    await back(t);
    await go(t, 'Settings');
    await shot(t, 'd7_settings');
    await t.drag(find.byType(ListView).first, const Offset(0, -500));
    await shot(t, 'd8_settings_motion');

    // ── phone ──
    await size(const Size(412, 892), 2);
    await go(t, 'Library');
    await go(t, 'Songs');
    await shot(t, 'p1_library');
    await openNowPlaying(t);
    await shot(t, 'p2_now_playing');
    await t.tap(find.byTooltip('Lyrics (L)'));
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await shot(t, 'p3_lyrics');
    c.read(themeProvider.notifier).select(themeById('seventies'));
    await shot(t, 'p4_lyrics_70s');
    c.read(themeProvider.notifier).select(themeById('lumora'));
    await back(t);
    await go(t, 'Settings');
    await shot(t, 'p5_settings');
    await go(t, 'Playlists');
    await shot(t, 'p6_playlists');

    await t.runAsync(() => c.read(playerProvider.notifier).player.stop());
    t.view.reset();
  });
}
