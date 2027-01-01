import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smtc_windows/smtc_windows.dart';

import 'app/shell.dart';
import 'app/startup.dart';
import 'core/device.dart';
import 'core/player.dart';
import 'core/pulse.dart';
import 'core/sound.dart';
import 'data/providers.dart';
import 'theme/theme_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // A bug in one corner (a weird file, a plugin hiccup) is logged, never a crash.
  FlutterError.onError = (d) {
    FlutterError.presentError(d);
  };
  PlatformDispatcher.instance.onError = (e, st) {
    debugPrint('Uncaught: $e');
    debugPrintStack(stackTrace: st);
    return true;
  };
  MediaKit.ensureInitialized();
  await Device.load();
  if (Platform.isWindows) {
    try {
      await SMTCWindows.initialize();
      LumoraPlayer.smtcReady = true;
    } catch (e) {
      debugPrint(
        'Windows media controls unavailable: $e',
      ); // never block startup on this
    }
  }

  final container = ProviderContainer(
    overrides: [
      prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
    ],
  );

  // Background playback + notification / lockscreen (Android) and MPRIS (Linux).
  if (Platform.isAndroid || Platform.isLinux) {
    try {
      LumoraPlayer.handler = await AudioService.init(
        builder: () => LumoraAudioHandler(container),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'app.lumora.playback',
          androidNotificationChannelName: 'Playback',
          androidNotificationChannelDescription:
              'Controls for the song that is playing',
          androidNotificationIcon: 'drawable/ic_stat_lumora',
          androidNotificationOngoing: true,
          androidStopForegroundOnPause: true,
        ),
      );
    } catch (e) {
      // No D-Bus session on Linux, etc.: the app still plays, just without OS controls.
      debugPrint('OS media controls unavailable: $e');
    }
  }

  runApp(
    UncontrolledProviderScope(container: container, child: const LumoraApp()),
  );
}

class LumoraApp extends ConsumerStatefulWidget {
  const LumoraApp({super.key});

  @override
  ConsumerState<LumoraApp> createState() => _LumoraAppState();
}

class _LumoraAppState extends ConsumerState<LumoraApp> {
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    ref.read(startupProvider);
    ref.read(soundProvider); // saved speed, equalizer and fades
    // Coming back to the app picks up songs downloaded in the meantime.
    _life = AppLifecycleListener(
      onResume: () {
        ref.invalidate(musicAccessProvider); // access may have been given (or taken) in Settings meanwhile
        ref.read(scanProvider.notifier).refreshIfStale();
      },
    );
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(themeProvider);
    return MaterialApp(
      title: 'Lumora',
      debugShowCheckedModeBanner: false,
      theme: t.toMaterial(),
      themeAnimationDuration: const Duration(milliseconds: 450),
      themeAnimationCurve: Curves.easeOutCubic,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(ref.watch(textScaleProvider)),
          disableAnimations:
              MediaQuery.of(context).disableAnimations ||
              !ref.watch(motionProvider),
        ),
        child: child!,
      ),
      home: const Shell(),
    );
  }
}
