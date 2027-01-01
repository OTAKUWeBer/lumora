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

## Checks and releases

Every push and pull request is checked automatically (`flutter analyze` and `flutter test`); see the **Check** workflow under Actions.

Releases are built by GitHub, not on anyone's computer. A maintainer pushes a version tag:

```bash
git tag v2.2.0
git push origin v2.2.0
```

Before tagging, update the version in the README's download table (the heading and every link) and in `installer/lumora.iss`. The **Release** workflow then builds Android, Windows and Linux, and publishes them with checksums. The Android signing key is stored as an encrypted repository secret and is never part of the code. To try the build without publishing, run the Release workflow by hand from the Actions tab.
