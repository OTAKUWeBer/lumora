# Lumora — development plan

> *Music you can see.* A completely offline music player for Windows, Linux and Android. No ads, no accounts, no subscriptions, no network permission.

## Concept
**Lumora** (*lumen* + *aura*) treats every song as light. The whole app glows with the colours of what's playing: an aurora that drifts, breathes and pulses with the actual audio.

Signature features:
1. **Pulse Engine**. While your library is scanned, each track is decoded once and an *energy map* is stored (loudness, bass, mids and highs every 50 ms, plus beat onsets). The aurora background, glow pulses and the waveform scrubber follow the music exactly, on every platform, with no microphone or audio-capture permission.
2. **Living artwork**. The palette is pulled from the album art and drives the whole theme: a mesh-gradient aurora behind everything. On track change the old colours dissolve into the new ones with a shader transition.
3. **Glow**. Tracks you love and play often glow brighter in the library (a play-heat score), so the favourites in your collection become visible at a glance.
4. **Spin-to-scrub**. On Now Playing the record spins. Drag it like a turntable to scrub (haptics on Android); pinch to open the lyrics.
5. **Karaoke lyrics**. LRC and enhanced word-level LRC from embedded tags or `.lrc` sidecar files. The active line glows, words fill in as they're sung, and a per-track offset nudge is saved.
6. **Smart playlists**: "Forgotten favourites" (loved but unplayed for 90+ days), "Glowing now" (top heat this week), "Same era", "Similar energy" (from the energy maps, offline).
7. **Offline moods**: tempo and energy sort tracks into Calm, Drive, Fire and Night.

## Tech stack
| Layer | Choice |
|---|---|
| UI | Flutter 3.38 (Impeller), one codebase for Windows, Linux and Android |
| Playback | media_kit (libmpv): gapless, every format, ReplayGain |
| OS media integration | audio_service (Android notification and lockscreen), SMTC (Windows), MPRIS (Linux) |
| Tags, art, analysis | Rust via flutter_rust_bridge: `lofty`, `symphonia`, `rayon` |
| Database | drift (SQLite + FTS5) |
| State | Riverpod |
| Motion | flutter_animate, spring physics, GLSL fragment shaders, shared-element routes |
| Fonts | bundled (no network fetch) |

The Android release manifest has **no INTERNET permission**.

## Architecture
```
lib/
  app/        router, theme engine, platform shells (desktop sidebar / mobile bottom bar)
  core/       player service, queue, settings, palette extraction
  data/       drift DB, repositories, scanner, file watcher
  features/   library, now_playing, lyrics, search, playlists, settings
shaders/      aurora.frag, dissolve.frag
rust/         tags, energy analysis, parallel scan
assets/art/   Codex-generated icon and illustrations
```
Scanner → drift → Riverpod → UI. The player's position stream drives the lyrics sync, the Pulse Engine and the scrubber.

## UI / UX
- **Desktop**: collapsible glass sidebar, main pane, mini Now Playing dock. **Android**: bottom navigation; the mini player expands into Now Playing with a shared-element flight of the art. Swipe down to close, and swipe the art to skip.
- **Motion**: springs everywhere, a play/pause morph, staggered list entry, and a *Reduce motion* setting that turns these into crossfades.
- **Themes**: *Aurora* (default), *Eclipse* (true-black AMOLED), *Dawn* (light), *Album* (follows the art). Accent colour, blur and particle density are adjustable.
- **Controls**: desktop shortcuts (Space, arrows, Ctrl+F, L), media keys, sleep timer, drag-to-reorder queue.
- **Accessibility**: semantic labels, palette text colour clamped to WCAG AA, scalable text.

## Milestones
1. Scaffold: project, theme engine, shells, drift schema, Codex art
2. Playback core: media_kit, queue, gapless, OS media controls, Android background play
3. Library: folder picker, Rust scan, watcher, browse views, FTS search, favourites
4. Now Playing and motion: spinning record, spin-to-scrub, palette, aurora and dissolve shaders
5. Pulse Engine: energy maps, beat-reactive aurora, waveform scrubber, moods
6. Lyrics: LRC and enhanced-LRC parser, karaoke rendering, offset editor
7. Playlists and smart playlists: M3U import and export, rule editor, glow score
8. Polish: themes, EQ, crossfade, ReplayGain, accessibility, performance (50k tracks), onboarding
9. Release: APK/AAB, MSIX and portable zip, AppImage and Flatpak, CI for all 3

## Verification
`flutter analyze`, `flutter test`, `cargo test`; manual runs on Windows and Android with a mixed-format test folder that includes `.lrc` files; MPRIS via `playerctl` on Linux; DevTools frame timing; manifest check for INTERNET.
