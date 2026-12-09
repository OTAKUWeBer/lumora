import 'dart:io';
// Frame-time benchmark: every theme's animated scene, with music playing, real frames.
//
//   flutter test integration_test/perf_test.dart -d windows --profile \
//     --dart-define=LUMORA_TEST_MUSIC=<folder>
import 'dart:ui';

import 'package:drift/drift.dart' show InsertMode;
import 'package:flutter/material.dart';
import 'package:lumora/core/paths.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lumora/core/player.dart';
import 'package:lumora/data/db.dart';
import 'package:lumora/data/providers.dart';
import 'package:lumora/main.dart';
import 'package:lumora/theme/scenes.dart';
import 'package:lumora/theme/theme_controller.dart';
import 'package:lumora/theme/themes.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:shared_preferences/shared_preferences.dart';

const musicDir = String.fromEnvironment('LUMORA_TEST_MUSIC');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Never touch the real library, settings or caches of the Lumora on this machine.
  dataDirOverride = '${Directory.systemTemp.path}${Platform.pathSeparator}lumora_it';
  SharedPreferences.setPrefix('lumora_it.');

  testWidgets('frame times', (t) async {
    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
    MediaKit.ensureInitialized();
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear(); // every run starts from default settings (test keys only)
    await prefs.setBool('seeded_folders', true);
    final c = ProviderContainer(overrides: [prefsProvider.overrideWithValue(prefs)]);
    final db = c.read(dbProvider);
    await db.into(db.folders).insert(FoldersCompanion.insert(path: musicDir), mode: InsertMode.insertOrIgnore);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1440, 900);

    await t.pumpWidget(UncontrolledProviderScope(container: c, child: const LumoraApp()));
    await t.runAsync(() => c.read(scanProvider.notifier).rescan());
    await t.pump();
    final tracks = c.read(tracksProvider).value!;
    await t.runAsync(() => c.read(playerProvider.notifier).playQueue(tracks));

    final timings = <FrameTiming>[];
    SchedulerBinding.instance.addTimingsCallback(timings.addAll);
    Future<String> measure() async {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600))); // settle
      timings.clear();
      final start = DateTime.now().millisecondsSinceEpoch;
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2500)));
      if (timings.isEmpty) return 'no frames';
      double ms(Duration d) => d.inMicroseconds / 1000;
      final build = timings.map((f) => ms(f.buildDuration)).toList()..sort();
      final raster = timings.map((f) => ms(f.rasterDuration)).toList()..sort();
      final slow = timings.where((f) => ms(f.buildDuration) > 16 || ms(f.rasterDuration) > 16).length;
      String p(List<double> l, double q) => l[((l.length - 1) * q).round()].toStringAsFixed(1);
      return 'at=$start fps=${(timings.length / 2.5).toStringAsFixed(0).padLeft(3)}  build p50 ${p(build, .5).padLeft(5)} p95 ${p(build, .95).padLeft(5)}  raster p50 ${p(raster, .5).padLeft(5)} p95 ${p(raster, .95).padLeft(5)}  janky=$slow/${timings.length}';
    }

    final rows = <String>[];
    for (final th in lumoraThemes) {
      c.read(themeProvider.notifier).select(th);
      rows.add('library  ${th.id.padRight(13)} ${await measure()}');
    }
    await t.tap(find.byKey(const ValueKey('mini-player')));
    for (final th in lumoraThemes) {
      c.read(themeProvider.notifier).select(th);
      rows.add('playing  ${th.id.padRight(13)} ${await measure()}');
    }
    // Phone-sized: 412×892 logical at 2.75× density (≈1133×2453 pixels).
    t.view.devicePixelRatio = 2.75;
    t.view.physicalSize = const Size(412 * 2.75, 892 * 2.75);
    for (final th in lumoraThemes) {
      c.read(themeProvider.notifier).select(th);
      rows.add('phone    ${th.id.padRight(13)} ${await measure()}');
    }
    rows.add('quality ${SceneQuality.value.value}');
    for (final r in rows) {
      debugPrint('PERF $r');
    }
    await t.runAsync(() => c.read(playerProvider.notifier).player.stop());
    t.view.reset();
  });
}
