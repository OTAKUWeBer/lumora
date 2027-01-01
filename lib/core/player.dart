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

/// Waiting for audio (an online song loading or its connection slowing down).
final bufferingProvider = StreamProvider<bool>((ref) => ref.watch(playerProvider.notifier).player.stream.buffering);

/// How far ahead of the start the song has been loaded, for the seek bar of an online song.
final bufferedProvider = StreamProvider<Duration>((ref) => ref.watch(playerProvider.notifier).player.stream.buffer);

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
          _osPause?.cancel();
          if (p) {
            _osPlaying = true;
          } else if (_osPlaying) {
            // Not asked for (a song running out, the queue ending, a sound taking over):
            // tell the OS only if it lasts, so a song change never looks like a pause.
            _osPause = Timer(const Duration(milliseconds: 1500), () {
              _osPlaying = player.state.playing;
              _syncOs();
            });
          }
          _lastMove = DateTime.now(); // the stall watch starts afresh
          if (p) {
            _release();
            _stopNetWait();
            _keepFocus();
          }
          _syncOs();
        }),
      )
      ..add(
        player.stream.playlist.listen((pl) {
          final before = state.current, beforeIndex = state.index, heard = _lastPos;
          final q = [for (final m in pl.medias) ?_byUri[key(m.uri)]];
          final changedTrack = pl.index != state.index || q.length != state.queue.length;
          state = state.copyWith(queue: q.length == pl.medias.length ? q : state.queue, index: pl.index);
          if (changedTrack) _syncOs();
          // The queue moved on by itself: the song ended, or its connection did.
          if (before != null && state.current?.path != before.path) {
            if (!_movedByHand) _checkEarlyEnd(before, beforeIndex, heard);
            _movedByHand = false;
          }
        }),
      )
      ..add(
        player.stream.duration.listen((d) {
          state = state.copyWith(duration: d);
          _syncOs();
          _fixStoredLength(d);
        }),
      )
      ..add(
        player.stream.completed.listen((done) {
          _syncOs();
          // The last song of the queue stopping early.
          final cur = state.current;
          if (done && cur != null) _checkEarlyEnd(cur, state.index, _lastPos);
        }),
      )
      ..add(player.stream.rate.listen((_) => _syncOs())) // speed shown to the lockscreen's progress bar
      ..add(player.stream.error.listen(_onError))
      ..add(player.stream.position.listen(_countPlay))
      ..add(player.stream.position.listen(_trackMove));
    _watchdog = Timer.periodic(const Duration(seconds: 1), (_) => _checkStall());
    _initSmtc();
    _initSession();
    ref.onDispose(() {
      _watchdog?.cancel();
      _holdTimer?.cancel();
      _callWatch?.cancel();
      _osPause?.cancel();
      _netProbe?.cancel();
      _netWaitEnd?.cancel();
      for (final s in _subs) {
        s.cancel();
      }
      _smtc?.dispose();
      player.dispose();
    });
    return const NowState();
  }

  /// What the lockscreen, the notification and Windows' media flyout are told. libmpv
  /// reports "not playing" for a moment as one song ends and the next begins; passed
  /// straight on, Android took the media service out of the foreground there and, with
  /// the app in the background, refused to put it back: the music played on unprotected
  /// until Android froze or throttled the app (stutter, then silence).
  bool _osPlaying = false;
  Timer? _osPause;

  AudioSession? _session;

  /// How many times earbuds were unplugged (or a speaker disconnected). A song that
  /// finishes loading afterwards opens paused rather than playing out loud.
  int get unplugs => _unplugs;
  int _unplugs = 0;

  /// A call, or another app's short sound, has the audio for now. Android says when it ends.
  bool _lostForNow = false;

  /// Paused (or started) during a call or a short sound, to play once it ends. Meanwhile
  /// the media service keeps its foreground spot: Android won't let an app in the
  /// background start it again, which left the music "playing" in silence.
  bool _heldForCall = false;
  Timer? _holdTimer;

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
        ..add(s.interruptionEventStream.listen(_onInterruption))
        ..add(
          s.becomingNoisyEventStream.listen((_) {
            _unplugs++;
            pause();
          }),
        );
      if (state.playing) _keepFocus();
    } catch (e) {
      debugPrint('audio session: $e');
    }
  }

  void _hold() {
    _heldForCall = true;
    _holdTimer?.cancel();
    _holdTimer = Timer(const Duration(minutes: 30), () {
      _heldForCall = false;
      _syncOs();
    });
    _syncOs();
  }

  void _release() {
    _heldForCall = false;
    _holdTimer?.cancel();
  }

  Future<void> _onInterruption(AudioInterruptionEvent e) async {
    if (e.type == AudioInterruptionType.duck) return; // Android lowers our volume by itself
    if (e.begin) {
      // A call or a short sound (type pause) gives the audio back when it ends.
      // Another player taking over for good (unknown) never does.
      _lostForNow = e.type == AudioInterruptionType.pause;
      if (_lostForNow && (state.playing || _heldForCall)) {
        _hold();
      } else {
        _release();
      }
      if (state.playing) await player.pause();
      _syncOs();
      return;
    }
    _lostForNow = false;
    if (!_heldForCall) return;
    if (e.type != AudioInterruptionType.pause) {
      _release();
      _syncOs();
      return;
    }
    // Let the phone switch the earbuds back from call mode before playing again.
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (!_heldForCall || _lostForNow) return; // paused by the user, or another call began
    _release();
    await play();
  }

  /// Asks Android for the audio before anything plays. During a call the answer is no:
  /// whatever was started then plays once the call ends, instead of into the call.
  Future<bool> _mayPlay() async {
    final s = _session;
    if (s == null) return true;
    try {
      if (_lostForNow) {
        if (await _inCall()) {
          _hold();
          return false;
        }
        // No call, and the short sound never said it ended: ask for the audio afresh
        // (the plugin would otherwise answer yes from memory).
        _lostForNow = false;
        await s.setActive(false);
      }
      if (await s.setActive(true)) return true;
      await s.setActive(false); // the plugin remembers a refusal as a yes otherwise
      // Refused because a call is on (and Lumora wasn't holding the audio, so Android
      // won't say when it ends): watch for the end of the call instead.
      if (await _inCall()) {
        _hold();
        _callWatch?.cancel();
        _callWatch = Timer.periodic(const Duration(seconds: 2), (t) async {
          if (!_heldForCall) return t.cancel();
          if (await _inCall()) return;
          t.cancel();
          _release();
          await play();
        });
      }
      return false;
    } catch (_) {
      return true; // can't tell: don't block playing
    }
  }

  Timer? _callWatch;

  /// Ringing, or in a phone or internet call.
  Future<bool> _inCall() async {
    final mode = await AndroidAudioManager().getMode();
    return const [AndroidAudioHardwareMode.ringtone, AndroidAudioHardwareMode.inCall, AndroidAudioHardwareMode.inCommunication].contains(mode);
  }

  /// Safety net for playing that started some other way: never play over a call.
  Future<void> _keepFocus() async {
    final s = _session;
    if (s == null || _lostForNow) return;
    try {
      if (!await s.setActive(true)) {
        await s.setActive(false);
        await player.pause();
      }
    } catch (_) {}
  }

  /// Android only: a fresh output before playing, skipping or opening songs. Nothing is
  /// heard at those moments anyway, and a dead output then never outlives a tap.
  Future<void> _freshOutput() async {
    if (Platform.isAndroid) await _reloadOutput();
  }

  /// Builds the sound output again: after a call or a route change the old one can be
  /// dead (the time runs but nothing is heard) or stuck (the time stands still).
  Future<void> _reloadOutput() async {
    final p = player.platform;
    if (p is! NativePlayer) return;
    try {
      await p.command(['ao-reload']);
    } catch (_) {}
  }

  // ── stall watch ──────────────────────────────────────────
  // Says "playing" but the time stands still: rebuild the output, then reopen the
  // song where it was, then move on, instead of needing an app restart.
  Timer? _watchdog;
  Duration _lastPos = Duration.zero;
  DateTime _lastMove = DateTime.now(), _lastTick = DateTime.now(), _lastRescue = DateTime(2000);
  int _rescues = 0;
  bool _rescuing = false;

  void _trackMove(Duration p) {
    if (p == _lastPos) return;
    final step = p - _lastPos;
    _lastPos = p;
    _lastMove = DateTime.now();
    // A song really playing moves on in small steps (a failed one can report a stale jump).
    if (p > const Duration(seconds: 1) && step > Duration.zero && step < const Duration(seconds: 2)) {
      _firstFailed = null;
      _netRetries = 0;
    }
  }

  void _checkStall() {
    final now = DateTime.now();
    final late = now.difference(_lastTick) > const Duration(seconds: 3); // the whole app was asleep
    _lastTick = now;
    if (late || _rescuing || _checkingIdle || !state.playing || state.current == null) {
      _lastMove = now;
      return;
    }
    final stuck = now.difference(_lastMove);
    if (stuck < const Duration(seconds: 3)) {
      if (_rescues > 0 && now.difference(_lastRescue) > const Duration(seconds: 20)) _rescues = 0; // healthy again
      return;
    }
    _onStuck(stuck);
  }

  Future<void> _onStuck(Duration stuck) async {
    final p = player.platform;
    if (p is! NativePlayer) return;
    _checkingIdle = true;
    try {
      // Nothing loaded at all: every song left failed to open (online, with no internet).
      if (await p.getProperty('idle-active') == 'yes') return await _park();
    } catch (_) {
      return;
    } finally {
      _checkingIdle = false;
    }
    final s = player.state;
    if (s.completed || s.duration <= Duration.zero) return; // between songs
    // An online song waiting for the network: its connection retries by itself for about
    // two minutes, and reopening it would only lose the place.
    if (s.buffering && (state.current?.path.startsWith('http') ?? false)) return;
    if (stuck >= (s.buffering ? const Duration(seconds: 8) : const Duration(seconds: 4))) await _rescue();
  }

  Future<void> _rescue() async {
    _rescuing = true;
    _rescues++;
    _lastRescue = DateTime.now();
    try {
      if (_rescues == 1) {
        await _reloadOutput();
      } else if (_rescues <= 3) {
        final cur = state.current;
        if (cur != null) await reopenCurrent(cur.path, at: _lastPos);
      } else {
        _rescues = 0;
        _byHand();
        await player.next(); // this song won't play here: move on
      }
    } catch (_) {
    } finally {
      _lastMove = DateTime.now();
      _rescuing = false;
    }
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
      // Online: pick a dropped connection back up instead of going silent.
      await p.setProperty('stream-lavf-o', 'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1');
      if (Platform.isAndroid) {
        // Android's AudioTrack output (OpenSL ES only as a fallback): OpenSL ES could
        // go dead after a call or a route change, playing on in silence.
        await p.setProperty('ao', 'audiotrack,opensles');
        // A deeper buffer rides out short CPU spikes without stutter.
        await p.setProperty('audio-buffer', '0.4');
      }
    }
  }

  // ── commands ─────────────────────────────────────────────
  /// How many queues have been started (a song tapped, Play all, …). Work that takes a
  /// while, like getting an online song ready, checks it was not replaced meanwhile:
  /// a song that finishes loading must not take over from one chosen after it.
  int get queueStarts => _queueStarts;
  int _queueStarts = 0;

  /// [reopen]: the same queue opened again (a renewed online address, a stuck song).
  /// It is already in shuffled order, and doesn't count as a new start.
  /// [autoplay] false opens it paused.
  Future<void> playQueue(List<Track> tracks, {int start = 0, bool reopen = false, bool autoplay = true}) async {
    if (tracks.isEmpty) return;
    if (!reopen) _queueStarts++;
    _byHand();
    final mine = _queueStarts;
    start = start.clamp(0, tracks.length - 1);
    final medias = [for (final t in tracks) Media(t.path)];
    _byUri
      ..clear()
      ..addAll({for (var i = 0; i < tracks.length; i++) key(medias[i].uri): tracks[i]});
    state = state.copyWith(queue: tracks, index: start);
    _unpark();
    // During a call the songs are lined up, and start once it ends.
    final go = autoplay && await _mayPlay();
    await _freshOutput();
    if (mine != _queueStarts) return; // another song was tapped meanwhile: the latest tap wins
    await player.open(Playlist(medias, index: start), play: go);
    if (state.shuffle && !reopen) await player.setShuffle(true);
    _syncOs();
  }

  /// libmpv already moves past a song it can't open (deleted, moved, undecodable).
  /// (Verified by the integration test: [broken, good, other] lands on "good".)
  void _onError(String e) {
    debugPrint('playback: $e');
    const tag = 'Failed to open ';
    final i = e.indexOf(tag);
    if (i < 0) return;
    var uri = e.substring(i + tag.length).trim();
    if (uri.endsWith('.')) uri = uri.substring(0, uri.length - 1); // libmpv ends the sentence
    _firstFailed ??= uri;
  }

  // ── songs that can't be opened (online, with no internet) ─────
  /// The first song that failed to open since one last played.
  String? _firstFailed;

  /// Where to carry on once the internet is back.
  int? _parkedAt;
  Timer? _netProbe;

  /// Waiting to carry on by itself once the internet is back. Like a call, this keeps
  /// the media service in the foreground, which Android won't restore from the background.
  bool _netWait = false;
  Timer? _netWaitEnd;
  int _netRetries = 0;
  bool _checkingIdle = false;

  /// Stops on the first song that failed, and plays it once the internet is back.
  Future<void> _park() async {
    final medias = player.state.playlist.medias;
    var at = player.state.playlist.index;
    final failed = _firstFailed;
    if (failed != null) {
      final f = key(failed);
      final i = medias.indexWhere((m) => key(m.uri) == f || key(m.uri).startsWith(f) || f.startsWith(key(m.uri)));
      if (i >= 0) at = i;
    }
    _firstFailed = null;
    final ok = at >= 0 && at < medias.length;
    final uri = ok ? medias[at].uri : '';
    // Wait for the internet only for an online song, and give up after two tries.
    final wait = uri.startsWith('http') && _netRetries < 2;
    // Set before pausing, so the OS never sees a pause in between (see [_osPlaying]).
    _release();
    _netWait = wait;
    _osPause?.cancel();
    _osPlaying = false;
    await player.pause();
    _parkedAt = ok ? at : null;
    _syncOs();
    if (!wait) return;
    _netWaitEnd?.cancel();
    _netWaitEnd = Timer(const Duration(minutes: 10), () {
      _netWait = false;
      _netProbe?.cancel();
      _syncOs();
    });
    final host = Uri.tryParse(uri)?.host ?? '';
    _netProbe?.cancel();
    _netProbe = Timer.periodic(const Duration(seconds: 4), (t) async {
      if (_parkedAt == null || !_netWait) return t.cancel();
      try {
        if ((await InternetAddress.lookup(host).timeout(const Duration(seconds: 3))).isEmpty) return;
      } catch (_) {
        return; // still offline
      }
      t.cancel();
      if (_parkedAt == null || !_netWait) return;
      _netRetries++;
      await play();
    });
  }

  /// Online: the next song can't be got ready without internet. Meanwhile the media
  /// service stays in the foreground, as Android won't let it back from the background.
  void waitForInternet(bool on) {
    if (on) {
      _netWait = true;
      _netWaitEnd?.cancel();
      _netWaitEnd = Timer(const Duration(minutes: 10), () {
        _netWait = false;
        _syncOs();
      });
    } else {
      _stopNetWait();
    }
    _syncOs();
  }

  /// Still waiting to carry on by itself (not paused by the user or an unplug meanwhile).
  bool get waitingForInternet => _netWait;

  void _unpark() {
    _parkedAt = null;
    _netProbe?.cancel();
    _stopNetWait();
  }

  void _stopNetWait() {
    _netWait = false;
    _netWaitEnd?.cancel();
  }

  /// Moves to song [i] without starting it (media_kit's own jump always plays).
  Future<void> _goTo(int i) async {
    final p = player.platform;
    if (p is NativePlayer) {
      await p.setProperty('playlist-pos', '$i');
    } else {
      await player.jump(i);
    }
  }

  Future<void> toggle() => player.state.playing ? pause() : play();

  /// Every "play" goes through here. On Android the sound output is rebuilt first
  /// (nothing is heard while paused, so it costs nothing): after a call, a message
  /// or earbuds switching, pause → play always brings the sound back.
  Future<void> play() async {
    final parked = _parkedAt;
    if (player.state.playing && parked == null) return;
    if (!await _mayPlay()) return;
    if (parked != null) {
      // Carry on with the song that could not be opened before. The service stays in the
      // foreground until it plays (or fails again).
      _parkedAt = null;
      _netProbe?.cancel();
      _byHand();
      await _freshOutput();
      await _goTo(parked);
      await player.play();
      return;
    }
    final at = player.state.position;
    await _freshOutput();
    // The rebuilt output drops what it had buffered: carry on from the exact same spot.
    if (Platform.isAndroid && (player.state.position - at).abs() > const Duration(milliseconds: 40)) await player.seek(at);
    await player.play();
  }

  /// A pause by the user also cancels carrying on after a call.
  Future<void> pause() async {
    _release();
    _stopNetWait();
    _osPause?.cancel();
    _osPlaying = false;
    await player.pause();
    _syncOs();
  }

  Future<void> next() async {
    _byHand();
    _unpark();
    await _freshOutput();
    await player.next();
  }

  Future<void> previous() async {
    _byHand();
    _unpark();
    await _freshOutput();
    if (player.state.position > const Duration(seconds: 3)) return player.seek(Duration.zero);
    return player.previous();
  }

  Future<void> seek(Duration d) async {
    _seeks++;
    await player.seek(d);
    _syncOs();
  }

  /// Jumps [by] forwards (or backwards), kept within the song.
  Future<void> seekBy(Duration by) {
    // Half a second short of the end, so a jump forward never skips the song by accident.
    final last = player.state.duration - const Duration(milliseconds: 500);
    var to = player.state.position + by;
    if (last > Duration.zero && to > last) to = last;
    if (to < Duration.zero) to = Duration.zero;
    return seek(to);
  }

  /// Plays song [i] of the queue.
  Future<void> jump(int i) async {
    _byHand();
    _unpark();
    final go = await _mayPlay();
    await _freshOutput();
    await _goTo(i);
    if (go) await player.play();
  }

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
  Future<void> reopenCurrent(String newPath, {Duration at = Duration.zero}) => _reopenAt(state.index, newPath, at);

  Future<void> _reopenAt(int index, String newPath, Duration at) async {
    if (index < 0 || index >= state.queue.length) return;
    final cur = state.queue[index];
    final queue = [for (var i = 0; i < state.queue.length; i++) i == index ? cur.copyWith(path: newPath) : state.queue[i]];
    _seeks++; // it no longer plays through from the start
    if (at > Duration.zero) {
      if (partWay.length > 200) partWay.clear();
      partWay.add(newPath);
    }
    await playQueue(queue, start: index, reopen: true);
    final starts = _queueStarts;
    if (at > const Duration(seconds: 3)) {
      try {
        await player.stream.duration.firstWhere((d) => d > Duration.zero).timeout(const Duration(seconds: 20));
        // Only if that song is still the one playing: another may have been chosen meanwhile.
        if (_queueStarts == starts && state.current?.path == newPath) await player.seek(at);
      } catch (_) {}
    }
  }

  // ── an online song whose connection ended early ─────────────
  /// Gets a new address for an online song, or null (set by the Online section).
  Future<String?> Function(Track t)? renew;

  /// How many times the time has been moved by hand (or a song reopened part way). An
  /// online song is kept on disk only when it loaded in one go from the start.
  int get seeks => _seeks;
  int _seeks = 0;

  /// Online addresses opened part way through a song (so the player never had its start).
  final partWay = <String>{};

  /// The last time the user (or the stall watch) moved to another song. A song change
  /// soon after is theirs, not a song ending.
  DateTime _handMove = DateTime(2000);
  int _handMoves = 0;
  bool get _movedByHand => DateTime.now().difference(_handMove) < const Duration(seconds: 3);
  set _movedByHand(bool on) => _handMove = on ? DateTime.now() : DateTime(2000);
  void _byHand() {
    _handMoves++;
    _movedByHand = true;
  }

  bool _reviving = false;

  /// An online song that stopped well before its end, with the queue moving on (or ending):
  /// its address died part way (a new network, or it ran out). Get a new one and carry on
  /// from the same spot, as long as nothing else was chosen meanwhile.
  void _checkEarlyEnd(Track t, int index, Duration heard) {
    final len = Duration(milliseconds: t.durationMs);
    if (renew == null || _reviving || !t.path.startsWith('http')) return;
    if (len < const Duration(seconds: 30) || heard < const Duration(seconds: 3) || heard > len - const Duration(seconds: 10)) return;
    unawaited(_revive(t, index, heard));
  }

  Future<void> _revive(Track t, int index, Duration at) async {
    _reviving = true;
    final starts = _queueStarts, moves = _handMoves;
    try {
      final fresh = await renew!(t);
      if (fresh == null || fresh == t.path || starts != _queueStarts || moves != _handMoves) return;
      final now = state.index;
      if ((now != index && now != index + 1) || index >= state.queue.length || state.queue[index].path != t.path) return;
      debugPrint('playback: ${t.title} stopped early at $at; carrying on with a new address');
      await _reopenAt(index, fresh, at);
    } catch (e) {
      debugPrint('playback: could not carry on: $e');
    } finally {
      _reviving = false;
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
    _smtc?.setPlaybackStatus(_osPlaying ? PlaybackStatus.playing : PlaybackStatus.paused);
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
          // Held through a call: the service keeps its foreground spot (the buttons
          // and the speed still show it paused), so the music can carry on afterwards.
          playing: _osPlaying || _heldForCall || _netWait,
          processingState: svc.AudioProcessingState.ready,
          controls: [
            svc.MediaControl.custom(
              androidIcon: state.shuffle ? 'drawable/ic_np_shuffle' : 'drawable/ic_np_shuffle_off',
              label: state.shuffle ? 'Shuffle on' : 'Shuffle off',
              name: 'shuffle',
            ),
            svc.MediaControl.skipToPrevious,
            _osPlaying ? svc.MediaControl.pause : svc.MediaControl.play,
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
          speed: _osPlaying ? player.state.rate : 0.0,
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
  Future<void> play() => _p.play();
  @override
  Future<void> pause() => _p.pause();
  @override
  Future<void> skipToNext() => _p.next();
  @override
  Future<void> skipToPrevious() => _p.previous();
  @override
  Future<void> seek(Duration position) => _p.seek(position);

  /// Earbuds and headset buttons. Android hands over their play and pause presses as a
  /// plain "click": follow what the player really does, not what the lockscreen shows.
  @override
  Future<void> click([svc.MediaButton button = svc.MediaButton.media]) => switch (button) {
    svc.MediaButton.next => _p.next(),
    svc.MediaButton.previous => _p.previous(),
    svc.MediaButton.media => _p.toggle(),
  };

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
    await _p.pause();
    playbackState.add(playbackState.value.copyWith(processingState: svc.AudioProcessingState.idle, playing: false));
    await super.stop();
  }
}
