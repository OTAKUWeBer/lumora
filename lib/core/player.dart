import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:audio_service/audio_service.dart' as svc;
import 'package:audio_session/audio_session.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:smtc_windows/smtc_windows.dart';

import '../data/db.dart';
import '../data/providers.dart';
import 'volume.dart';

enum RepeatMode2 { off, all, one }

class NowState {
  const NowState({
    this.queue = const [],
    this.index = -1,
    this.playing = false,
    this.shuffle = false,
    this.repeat = RepeatMode2.off,
    this.duration = Duration.zero,
  });

  final List<Track> queue;
  final int index;
  final bool playing, shuffle;
  final RepeatMode2 repeat;
  final Duration duration;

  Track? get current => index >= 0 && index < queue.length ? queue[index] : null;

  NowState copyWith({List<Track>? queue, int? index, bool? playing, bool? shuffle, RepeatMode2? repeat, Duration? duration}) => NowState(
    queue: queue ?? this.queue,
    index: index ?? this.index,
    playing: playing ?? this.playing,
    shuffle: shuffle ?? this.shuffle,
    repeat: repeat ?? this.repeat,
    duration: duration ?? this.duration,
  );
}

final playerProvider = NotifierProvider<LumoraPlayer, NowState>(LumoraPlayer.new);

/// Position ticks separately so only the scrubber and lyrics rebuild 10x a second.
final positionProvider = StreamProvider<Duration>((ref) => ref.watch(playerProvider.notifier).player.stream.position);

/// Holds the libmpv player (gapless) and mirrors it to the OS media controls.
class LumoraPlayer extends Notifier<NowState> {
  late final Player player;
  final _subs = <StreamSubscription>[];
  SMTCWindows? _smtc;
  int? _countedId;

  /// Media uri → track, so the queue always mirrors libmpv's real playlist order
  /// (shuffle, add-next and moves all stay correct).
  final _byUri = <String, Track>{};

  /// libmpv hands paths back in its own spelling (`\\?\C:\…`, `//?/C:/…`, file:// uris).
  static String key(String uri) {
    var k = uri.replaceAll(r'\', '/');
    if (k.startsWith('file://')) k = Uri.decodeFull(k.substring(7));
    for (final pre in const ['//?/UNC/', '//?/', '//./']) {
      if (k.startsWith(pre)) {
        k = (pre == '//?/UNC/' ? '//' : '') + k.substring(pre.length);
        break;
      }
    }
    if (k.length > 2 && k[0] == '/' && k[2] == ':') k = k.substring(1); // /C:/x → C:/x
    return Platform.isWindows ? k.toLowerCase() : k;
  }

  /// Set from main() on Android and Linux.
  static svc.BaseAudioHandler? handler;

  /// True once the Windows media-control bridge loaded.
  static bool smtcReady = false;

  @override
  NowState build() {
    player = Player(configuration: const PlayerConfiguration(title: 'Lumora'));
    _configureMpv();
    Future.microtask(() => ref.read(volumeProvider.notifier).apply());
    _subs
      ..add(
        player.stream.playing.listen((p) {
          state = state.copyWith(playing: p);
          _syncOs();
          if (p) _takeFocus();
        }),
      )
      ..add(
        player.stream.playlist.listen((pl) {
          final q = [for (final m in pl.medias) ?_byUri[key(m.uri)]];
          final changedTrack = pl.index != state.index || q.length != state.queue.length;
          state = state.copyWith(queue: q.length == pl.medias.length ? q : state.queue, index: pl.index);
          if (changedTrack) _syncOs();
        }),
      )
      ..add(
        player.stream.duration.listen((d) {
          state = state.copyWith(duration: d);
          _syncOs();
          _fixStoredLength(d);
        }),
      )
      ..add(player.stream.completed.listen((_) => _syncOs()))
      ..add(player.stream.rate.listen((_) => _syncOs())) // speed shown to the lockscreen's progress bar
      ..add(player.stream.error.listen(_onError))
      ..add(player.stream.position.listen(_countPlay));
    _initSmtc();
    _initSession();
    ref.onDispose(() {
      for (final s in _subs) {
        s.cancel();
      }
      _smtc?.dispose();
      player.dispose();
    });
    return const NowState();
  }

  AudioSession? _session;
  bool _pausedByOther = false;

  /// Android: ask for the audio like any music app, so Spotify or YouTube pause when
  /// Lumora starts (instead of both playing at once), and Lumora pauses when they
  /// start, during calls, and when headphones are unplugged.
  Future<void> _initSession() async {
    if (!Platform.isAndroid) return;
    try {
      final s = await AudioSession.instance;
      await s.configure(const AudioSessionConfiguration.music());
      _session = s;
      _subs
        ..add(
          s.interruptionEventStream.listen((e) {
            if (e.type == AudioInterruptionType.duck) return; // Android lowers our volume by itself
            if (e.begin) {
              _pausedByOther = state.playing;
              if (state.playing) player.pause();
            } else {
              // A call or short sound ended: carry on. Another player taking over for
              // good (type unknown) never comes back here with a resume.
              if (_pausedByOther && e.type == AudioInterruptionType.pause) player.play();
              _pausedByOther = false;
            }
          }),
        )
        ..add(s.becomingNoisyEventStream.listen((_) => player.pause()));
      if (state.playing) _takeFocus();
    } catch (e) {
      debugPrint('audio session: $e');
    }
  }

  Future<void> _takeFocus() async {
    final s = _session;
    if (s == null) return;
    _pausedByOther = false;
    try {
      if (!await s.setActive(true)) await player.pause(); // a phone call holds the audio
    } catch (_) {}
  }

  /// Some files misreport their length in their headers. Once the decoder knows the
  /// real one, keep it, so lists and totals are right next time.
  void _fixStoredLength(Duration d) {
    final t = state.current;
    if (t == null || d <= Duration.zero || (d.inMilliseconds - t.durationMs).abs() < 1500) return;
    // Only when the decoder's file really is this track (events can race a skip).
    final pl = player.state.playlist;
    if (pl.index < 0 || pl.index >= pl.medias.length || key(pl.medias[pl.index].uri) != key(t.path)) return;
    final db = ref.read(dbProvider);
    (db.update(db.tracks)..where((x) => x.id.equals(t.id))).write(TracksCompanion(durationMs: Value(d.inMilliseconds))).ignore();
  }

  Future<void> _configureMpv() async {
    final p = player.platform;
    if (p is NativePlayer) {
      await p.setProperty('gapless-audio', 'yes');
      await p.setProperty('replaygain', 'album');
      await p.setProperty('vid', 'no'); // never decode embedded cover streams as video
      // A music player: never pick up song.lrc / cover.jpg / extra audio files as tracks.
      await p.setProperty('sub-auto', 'no');
      await p.setProperty('sid', 'no');
      await p.setProperty('audio-file-auto', 'no');
      await p.setProperty('cover-art-auto', 'no');
    }
  }

  // ── commands ─────────────────────────────────────────────
  Future<void> playQueue(List<Track> tracks, {int start = 0}) async {
    if (tracks.isEmpty) return;
    start = start.clamp(0, tracks.length - 1);
    final medias = [for (final t in tracks) Media(t.path)];
    _byUri
      ..clear()
      ..addAll({for (var i = 0; i < tracks.length; i++) key(medias[i].uri): tracks[i]});
    state = state.copyWith(queue: tracks, index: start);
    await player.open(Playlist(medias, index: start));
    if (state.shuffle) await player.setShuffle(true);
    _syncOs();
  }

  /// libmpv already moves past a song it can't open (deleted, moved, undecodable),
  /// and stops cleanly if nothing in the queue plays, so errors are only logged.
  /// (Verified by the integration test: [broken, good, other] lands on "good".)
  void _onError(String e) => debugPrint('playback: $e');

  Future<void> toggle() => player.playOrPause();
  Future<void> next() => player.next();
  Future<void> previous() async {
    if (player.state.position > const Duration(seconds: 3)) return player.seek(Duration.zero);
    return player.previous();
  }

  Future<void> seek(Duration d) async {
    await player.seek(d);
    _syncOs();
  }

  Future<void> jump(int i) => player.jump(i);

  Future<void> toggleShuffle() => setShuffle(!state.shuffle);

  Future<void> cycleRepeat() => setRepeat(RepeatMode2.values[(state.repeat.index + 1) % 3]);

  /// Also called from the notification, the lockscreen and Windows' media controls.
  Future<void> setShuffle(bool on) async {
    if (on == state.shuffle) return;
    await player.setShuffle(on);
    state = state.copyWith(shuffle: on);
    _syncOs();
  }

  Future<void> setRepeat(RepeatMode2 mode) async {
    await player.setPlaylistMode(switch (mode) {
      RepeatMode2.off => PlaylistMode.none,
      RepeatMode2.all => PlaylistMode.loop,
      RepeatMode2.one => PlaylistMode.single,
    });
    state = state.copyWith(repeat: mode);
    _syncOs();
  }

  /// Adds a song to the end of the queue.
  Future<void> append(Track t) async {
    if (state.current == null) return playQueue([t]);
    final m = Media(t.path);
    _byUri[key(m.uri)] = t;
    await player.add(m); // the playlist stream updates the queue
  }

  /// Opens the same queue again with the current song at a new address (an online stream
  /// whose old address stopped working) and carries on from where it was.
  Future<void> reopenCurrent(String newPath, {Duration at = Duration.zero}) async {
    final cur = state.current;
    if (cur == null) return;
    final index = state.index;
    final queue = [for (var i = 0; i < state.queue.length; i++) i == index ? cur.copyWith(path: newPath) : state.queue[i]];
    await playQueue(queue, start: index);
    if (at > const Duration(seconds: 3)) {
      try {
        await player.stream.duration.firstWhere((d) => d > Duration.zero).timeout(const Duration(seconds: 20));
        await player.seek(at);
      } catch (_) {}
    }
  }

  Future<void> addNext(Track t) async {
    if (state.current == null) return playQueue([t]);
    final m = Media(t.path);
    _byUri[key(m.uri)] = t;
    await player.add(m);
    final last = player.state.playlist.medias.length - 1;
    await player.move(last, state.index + 1); // the playlist stream updates the queue
  }

  // ── up next ───────────────────────────────────────────────
  /// Indices are positions in the queue (the playlist stream updates it after each change).
  Future<void> removeAt(int i) async {
    if (i == state.index || i < 0 || i >= state.queue.length) return;
    await player.remove(i);
  }

  /// Moves a song so it lands before the one now at [to] (ReorderableListView's indices).
  Future<void> moveTo(int from, int to) async {
    if (from == to || from == to - 1) return;
    await player.move(from, to);
  }

  /// Empties everything after the song that is playing.
  Future<void> clearUpNext() async {
    for (var i = state.queue.length - 1; i > state.index; i--) {
      await player.remove(i);
    }
  }

  /// Counts a play once 30 s (or half the song) has been heard.
  void _countPlay(Duration pos) {
    final t = state.current;
    if (t == null) return;
    // Repeat-one / replay from the start counts again.
    if (_countedId == t.id && pos < const Duration(seconds: 1)) _countedId = null;
    if (_countedId == t.id) return;
    final need = state.duration.inMilliseconds > 0
        ? Duration(milliseconds: (state.duration.inMilliseconds / 2).clamp(0, 30000).toInt())
        : const Duration(seconds: 30);
    if (pos >= need) {
      _countedId = t.id;
      ref.read(dbProvider).markPlayed(t.id);
    }
  }

  // ── OS media controls ────────────────────────────────────
  Future<void> _initSmtc() async {
    if (!Platform.isWindows || !smtcReady) return;
    _smtc = SMTCWindows(
      config: const SMTCConfig(
        playEnabled: true,
        pauseEnabled: true,
        nextEnabled: true,
        prevEnabled: true,
        stopEnabled: false,
        fastForwardEnabled: false,
        rewindEnabled: false,
      ),
    );
    // The shuffle and repeat buttons in Windows' media flyout.
    _subs
      ..add(_smtc!.shuffleChangeStream.listen(setShuffle))
      ..add(
        _smtc!.repeatModeChangeStream.listen(
          (m) => setRepeat(switch (m) {
            RepeatMode.track => RepeatMode2.one,
            RepeatMode.list => RepeatMode2.all,
            RepeatMode.none => RepeatMode2.off,
          }),
        ),
      );
    _subs.add(
      _smtc!.buttonPressStream.listen((b) {
        switch (b) {
          case PressedButton.play:
          case PressedButton.pause:
            toggle();
          case PressedButton.next:
            next();
          case PressedButton.previous:
            previous();
          default:
            break;
        }
      }),
    );
  }

  void _syncOs() {
    final t = state.current;
    if (t == null) return;
    final art = t.artPath != null ? Uri.file(t.artPath!).toString() : null;
    _smtc?.updateMetadata(MusicMetadata(title: t.title, artist: t.artist, album: t.album, albumArtist: t.albumArtist ?? t.artist, thumbnail: art));
    _smtc?.setPlaybackStatus(state.playing ? PlaybackStatus.playing : PlaybackStatus.paused);
    if (_smtc != null) {
      if (_smtc!.isShuffleEnabled != state.shuffle) _smtc!.setShuffleEnabled(state.shuffle);
      final m = switch (state.repeat) {
        RepeatMode2.off => RepeatMode.none,
        RepeatMode2.all => RepeatMode.list,
        RepeatMode2.one => RepeatMode.track,
      };
      if (_smtc!.repeatMode != m) _smtc!.setRepeatMode(m);
    }

    final h = handler;
    if (h != null) {
      h.mediaItem.add(
        svc.MediaItem(
          id: t.path,
          title: t.title,
          artist: t.artist,
          album: t.album,
          duration: state.duration > Duration.zero ? state.duration : Duration(milliseconds: t.durationMs),
          artUri: t.artPath != null ? Uri.file(t.artPath!) : null,
        ),
      );
      h.playbackState.add(
        h.playbackState.value.copyWith(
          playing: state.playing,
          processingState: svc.AudioProcessingState.ready,
          controls: [
            svc.MediaControl.custom(
              androidIcon: state.shuffle ? 'drawable/ic_np_shuffle' : 'drawable/ic_np_shuffle_off',
              label: state.shuffle ? 'Shuffle on' : 'Shuffle off',
              name: 'shuffle',
            ),
            svc.MediaControl.skipToPrevious,
            state.playing ? svc.MediaControl.pause : svc.MediaControl.play,
            svc.MediaControl.skipToNext,
            svc.MediaControl.custom(
              androidIcon: switch (state.repeat) {
                RepeatMode2.off => 'drawable/ic_np_repeat_off',
                RepeatMode2.all => 'drawable/ic_np_repeat',
                RepeatMode2.one => 'drawable/ic_np_repeat_one',
              },
              label: switch (state.repeat) {
                RepeatMode2.off => 'Repeat off',
                RepeatMode2.all => 'Repeat all',
                RepeatMode2.one => 'Repeat one',
              },
              name: 'repeat',
            ),
          ],
          systemActions: const {svc.MediaAction.seek, svc.MediaAction.setShuffleMode, svc.MediaAction.setRepeatMode},
          androidCompactActionIndices: const [1, 2, 3],
          shuffleMode: state.shuffle ? svc.AudioServiceShuffleMode.all : svc.AudioServiceShuffleMode.none,
          repeatMode: switch (state.repeat) {
            RepeatMode2.off => svc.AudioServiceRepeatMode.none,
            RepeatMode2.all => svc.AudioServiceRepeatMode.all,
            RepeatMode2.one => svc.AudioServiceRepeatMode.one,
          },
          updatePosition: player.state.position,
          speed: state.playing ? player.state.rate : 0.0,
        ),
      );
    }
  }
}

/// Android notification / lockscreen and Linux MPRIS bridge.
class LumoraAudioHandler extends svc.BaseAudioHandler with svc.SeekHandler {
  LumoraAudioHandler(this.container);
  final ProviderContainer container;
  LumoraPlayer get _p => container.read(playerProvider.notifier);

  @override
  Future<void> play() => _p.player.play();
  @override
  Future<void> pause() => _p.player.pause();
  @override
  Future<void> skipToNext() => _p.next();
  @override
  Future<void> skipToPrevious() => _p.previous();
  @override
  Future<void> seek(Duration position) => _p.seek(position);

  /// The shuffle and repeat buttons in the notification.
  @override
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name == 'shuffle') return _p.toggleShuffle();
    if (name == 'repeat') return _p.cycleRepeat();
  }

  /// Lockscreen, headphones, cars and Linux media controls.
  @override
  Future<void> setShuffleMode(svc.AudioServiceShuffleMode shuffleMode) => _p.setShuffle(shuffleMode != svc.AudioServiceShuffleMode.none);

  @override
  Future<void> setRepeatMode(svc.AudioServiceRepeatMode repeatMode) => _p.setRepeat(switch (repeatMode) {
    svc.AudioServiceRepeatMode.one => RepeatMode2.one,
    svc.AudioServiceRepeatMode.none => RepeatMode2.off,
    _ => RepeatMode2.all,
  });
  @override
  Future<void> stop() async {
    await _p.player.pause();
    playbackState.add(playbackState.value.copyWith(processingState: svc.AudioProcessingState.idle, playing: false));
    await super.stop();
  }
}
