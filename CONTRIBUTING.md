# Contributing to Lumora

Thanks for wanting to help. Bug reports, ideas and pull requests are all welcome.

## Reporting a problem

Open an issue and include:

- what you did, what you expected, and what happened instead
- your device and system (for example "Windows 11" or "Pixel 7, Android 15")
- the Lumora version (Settings → About)
- a screenshot if it is something you can see

## Getting the code running

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.38 or newer.

```bash
git clone https://github.com/OTAKUWeBer/lumora.git
cd lumora
flutter pub get
dart run build_runner build --delete-conflicting-outputs --force-jit
flutter run -d windows      # or -d linux, or a connected Android phone
```

Linux also needs `libmpv-dev`.

## Where things live

| Folder | What is in it |
|---|---|
| `lib/app` | The app shell: navigation, window, shortcuts |
| `lib/core` | Playback, volume, beat detection, shared helpers |
| `lib/data` | The library database and the folder scanner |
| `lib/features` | One folder per screen: library, now playing, lyrics, playlists, settings, themes |
| `lib/online` | The Online section: search, streaming, downloads, tool setup |
| `lib/theme` | The themes and their animated backgrounds |
| `lib/widgets` | Small widgets shared between screens |
| `android`, `windows`, `linux` | Platform projects and the small pieces of native code |
| `assets` | Fonts and icons that ship in the app; `assets/art` holds source artwork that does not |
| `tool` | Helper scripts (icon generation) |
| `installer` | The Windows installer script |
| `test`, `integration_test` | Unit tests, and tests that drive the real app |

## Before you open a pull request

```bash
flutter analyze     # must report no issues
flutter test        # unit tests
```

- Keep a pull request to one change, and say what it does and how you checked it.
- Match the style of the code around your change; `dart format --page-width 150` is what the project uses.
- Text shown to people should be plain and honest about what the app does, especially anything that uses the internet.
- New themes are welcome: add one in `lib/theme/lumora_theme.dart` and check it on a phone-sized window too.

## Releases

Maintainers build releases with:

```bash
flutter build apk --release --split-per-abi
flutter build apk --release
flutter build windows --release
```

Android release builds are signed with a key that is not in the repository (`android/key.properties`). Without it a build still works and is signed with the debug key.
