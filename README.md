<div align="center">

<img src="docs/logo.png" width="112" alt="Lumora logo">

# Lumora

**A beautiful music player for Android phones and TVs, Windows and Linux.**
Play your own music, or find any song online. No ads, no accounts, no tracking.

[**Download**](../../releases/latest) · [Features](#features) · [Build it yourself](#build-it-yourself) · [Contributing](CONTRIBUTING.md)

![Lumora playing a song with synced lyrics](docs/images/lyrics.png)

</div>

## Features

- **Your music, any format.** MP3, FLAC, M4A, Opus, WAV and almost anything else, with gapless playback.
- **Lyrics that follow the song.** Synced lyrics light up word by word. Tap a line to jump to it.
- **Online when you want it.** Search for a song, tap to play it straight away, or download it to keep, with cover art and lyrics included.
- **18 themes.** From warm and minimal to retro cassette, synthwave and terminal green. Some move with the beat of the music.
- **A library that stays out of your way.** Fast search, albums, artists, favourites, your own playlists and cover art everywhere.
- **Play it your way.** Play next, an Up next list you can reorder, a sleep timer, playback speed, a 5-band equalizer with presets, and fades between songs.
- **Feels at home on every device.** Lock-screen and notification controls on Android (with shuffle and repeat), media keys and controls on Windows and Linux, and it keeps playing in the background. It pauses for calls and other apps.
- **Private by design.** Lumora only goes online when you use the Online section. There is nothing to sign in to.

## Screenshots

| Library | Now playing |
|---|---|
| ![Library](docs/images/library.png) | ![Now playing](docs/images/now-playing.png) |

**Online: search, play or download**

![Online search results](docs/images/online.png)

**Themes**

![Six of the themes](docs/images/themes.png)

**On a phone**

![Lumora on a phone](docs/images/phone.png)

## Download Lumora 2.2.0

| Device | File |
|---|---|
| Android phone or tablet (Android 7 or newer) | [Lumora-2.2.0-android-arm64.apk](../../releases/download/v2.2.0/Lumora-2.2.0-android-arm64.apk) |
| Android TV, Google TV, Fire TV | [Lumora-2.2.0-android-tv.apk](../../releases/download/v2.2.0/Lumora-2.2.0-android-tv.apk) |
| Older 32-bit Android phones | [Lumora-2.2.0-android-armv7.apk](../../releases/download/v2.2.0/Lumora-2.2.0-android-armv7.apk) |
| Chromebooks and Android emulators | [Lumora-2.2.0-android-x86_64.apk](../../releases/download/v2.2.0/Lumora-2.2.0-android-x86_64.apk) |
| Any Android device, if you are not sure | [Lumora-2.2.0-android-universal.apk](../../releases/download/v2.2.0/Lumora-2.2.0-android-universal.apk) |
| Windows 10 and 11 | [Lumora-2.2.0-windows-setup.exe](../../releases/download/v2.2.0/Lumora-2.2.0-windows-setup.exe) |
| Windows 10 and 11, no install | [Lumora-2.2.0-windows-portable.zip](../../releases/download/v2.2.0/Lumora-2.2.0-windows-portable.zip) |
| Ubuntu, Debian, Mint, Zorin | [Lumora-2.2.0-linux-amd64.deb](../../releases/download/v2.2.0/Lumora-2.2.0-linux-amd64.deb) |
| Any other Linux | [Lumora-2.2.0-linux-x64.tar.gz](../../releases/download/v2.2.0/Lumora-2.2.0-linux-x64.tar.gz) |

All releases: [Releases page](../../releases) · Checksums: `SHA256SUMS-2.2.0.txt` on the release.

- **Android:** open the file and allow the install when Android asks.
- **TV:** install the TV file with a sideloading app such as *Downloader* (on Fire TV, allow apps from unknown sources first). Lumora then shows on the TV's home screen, and the remote works throughout: arrows move, OK presses, and the play and skip keys work.
- **Windows:** the installer adds Lumora to the Start menu and needs no admin rights. For the portable zip, unzip anywhere and run `lumora.exe`.
- **Linux:** install the `.deb` with `sudo apt install ./Lumora-2.2.0-linux-amd64.deb`. For the `.tar.gz`, unpack it and run `lumora`; it needs `libmpv` (`sudo apt install libmpv2` or your system's equivalent).

## Using the Online section

Online is optional and off until you use it.

- **On a phone**, open the Online tab and tap **Turn on**.
- **On a computer**, the first time you play or download a song, Lumora fetches two free tools it needs (yt-dlp and ffmpeg, about 100 MB) and keeps them in its own folder.

Search for a song, or paste a Spotify or YouTube link. Tap a result to play it, press and hold (or right-click) it to play it next or add it to the queue without stopping the current song, or tap the download button to save it to your library. Downloads go to `Music/Lumora` unless you choose another folder in Settings.

In **Settings → Online** you can choose the sound quality (Best, Balanced or Data saver), and on a phone a separate one for mobile data. Songs you play through are kept on the device (up to 500 MB), so playing them again starts at once and works offline; turn this off or clear them there. Lumora keeps yt-dlp up to date by itself.

Results come from YouTube Music. Please only download music you have the right to.

## Privacy

- No ads, no analytics, no account.
- Your library, playlists and settings stay on your device.
- Lumora connects to the internet only for the Online section: searching, playing, downloading, and keeping its download tools up to date.
- Its suggestions come from YouTube Music's charts, or from songs you downloaded through Online. Nothing else in your library is sent anywhere.

## Build it yourself

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.38 or newer.

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs --force-jit
flutter run -d windows          # or: -d linux, or a connected Android phone
```

Release builds:

```bash
flutter build apk --release --split-per-abi
flutter build windows --release
flutter build linux --release   # needs libmpv-dev
```

More detail, including how the code is organised, is in [CONTRIBUTING.md](CONTRIBUTING.md).

## Built with

[Flutter](https://flutter.dev), [media_kit](https://github.com/media-kit/media-kit) (libmpv), [yt-dlp](https://github.com/yt-dlp/yt-dlp), [ffmpeg](https://ffmpeg.org) and [youtubedl-android](https://github.com/yausername/youtubedl-android).
