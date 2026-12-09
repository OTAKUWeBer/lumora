# Lumora

**An offline music player for Android, Windows and Linux.** No ads, no accounts, no tracking, no internet permission. Your music never leaves your device.

![Now Playing](docs/screenshots/now-playing.png)

## Features

- **Plays nearly everything**: MP3, FLAC, ALAC, M4A/AAC, Opus, Ogg, WAV, AIFF, WMA, APE, WavPack, DSD and more (libmpv), gapless, with ReplayGain.
- **Visuals that follow the music.** Every theme has its own animated scene, and they react to the song's loudness and beats. Each song is decoded once with the system's own decoder into a small beat map, so the motion is in sync with no microphone or recording permission.
- **18 themes in 5 families**: Signature, Retro ('70s, Vinyl Lounge, Jazz), Nostalgia (Cassette, Pocket 8-bit, Typewriter, Polaroid, Y2K), Cyber (Synthwave grid, Terminal ASCII rain, Amber CRT) and Calm (Forest, Sakura, Tide).
- **Synced lyrics**: `.lrc` files (including enhanced word-by-word timing), plain `.txt`, or lyrics embedded in tags. Tap a line to jump to it, and nudge the timing per song.
- **Library**: search at the top of the library, albums, favourites, most played, per-song cover art, pull to refresh. New downloads are picked up automatically.
- **Spinning record**: drag the record to scrub through the song.
- **System controls**: Android notification and lock screen, Windows media keys (SMTC), Linux MPRIS. Plays in the background.
- **Comfort settings**: font pairings (including Atkinson Hyperlegible), text size, and switches for animations, beat sync and the spinning record.
- **Built for phones**: particles render as batched GPU sprites, scene detail drops automatically on slower devices, and visuals slow down while paused to save battery.

| Library | Lyrics |
|---|---|
| ![Library](docs/screenshots/library.png) | ![Lyrics](docs/screenshots/lyrics.png) |

![Themes](docs/screenshots/themes.png)
![Phone](docs/screenshots/phone.png)

## Download

Get the latest build from [Releases](../../releases):

- **Android**: `Lumora-<version>-android.apk`. Allow installs from unknown sources, then open the file.
- **Windows**: `Lumora-<version>-windows-x64-setup.exe` (installer, no admin needed), or the portable `Lumora-<version>-windows-x64.zip` (unzip and run `lumora.exe`).
- **Linux**: build from source (below).

## Build from source

Requires Flutter 3.38 or newer.

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs --force-jit   # drift database code
flutter run -d windows        # or: -d linux, or an Android device
flutter build apk --release
flutter build windows --release
"C:\Program Files (x86)\Inno Setup 6\ISCC.exe" installer\lumora.iss   # Windows installer -> dist\
flutter build linux --release  # needs libmpv-dev
```

## Tests

```bash
flutter test                                             # unit + edge cases
flutter test integration_test/app_test.dart -d windows \
  --dart-define=LUMORA_TEST_MUSIC=<folder with music>    # real playback scenarios
```

`integration_test/` also has a screenshot pass (`screens_test.dart`), a frame-time benchmark (`perf_test.dart`, run it with `flutter drive --profile`) and a layout sweep that checks every theme at every screen size (`layout_test.dart`).

## Privacy

Lumora has no network code and no `INTERNET` permission on Android. Android cloud backup is turned off. Your library, favourites and settings are stored only in the app's own data folder.
