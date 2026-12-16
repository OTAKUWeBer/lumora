import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show InsertMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/paths.dart';
import '../core/player.dart';
import '../data/db.dart';
import '../data/providers.dart';
import '../theme/theme_controller.dart';
import 'models.dart';
import 'online.dart';
import 'tools.dart';

enum JobState { queued, working, done, failed }

class Job {
  const Job(this.state, {this.stage = '', this.error = '', this.path});
  final JobState state;
  final String stage, error;

  /// The saved file, once done.
  final String? path;
}

class OnlineState {
  const OnlineState({
    this.tools,
    this.installing = '',
    this.installError = '',
    this.query = '',
    this.searching = false,
    this.results = const [],
    this.error = '',
    this.jobs = const {},
    this.loading = '',
    this.playErrors = const {},
    this.picks = const [],
    this.picksTitle = '',
    this.loadingPicks = false,
  });

  /// A few songs shown before anything is typed, and what they are.
  final List<OnlineTrack> picks;
  final String picksTitle;
  final bool loadingPicks;

  /// Url of the song being prepared for playing, or ''.
  final String loading;

  /// Why a song could not be played, by track url.
  final Map<String, String> playErrors;

  /// Null until checked.
  final Tools? tools;

  /// Progress text while yt-dlp and ffmpeg are being installed.
  final String installing;
  final String installError;
  final String query;
  final bool searching;
  final List<OnlineTrack> results;
  final String error;

  /// Downloads by track url.
  final Map<String, Job> jobs;

  OnlineState copyWith({
    Tools? tools,
    String? installing,
    String? installError,
    String? query,
    bool? searching,
    List<OnlineTrack>? results,
    String? error,
    Map<String, Job>? jobs,
    String? loading,
    Map<String, String>? playErrors,
    List<OnlineTrack>? picks,
    String? picksTitle,
    bool? loadingPicks,
  }) => OnlineState(
    picks: picks ?? this.picks,
    picksTitle: picksTitle ?? this.picksTitle,
    loadingPicks: loadingPicks ?? this.loadingPicks,
    loading: loading ?? this.loading,
    playErrors: playErrors ?? this.playErrors,
    tools: tools ?? this.tools,
    installing: installing ?? this.installing,
    installError: installError ?? this.installError,
    query: query ?? this.query,
    searching: searching ?? this.searching,
    results: results ?? this.results,
    error: error ?? this.error,
    jobs: jobs ?? this.jobs,
  );
}

/// Online songs handed to the player, by the stream address it was given.
final _streaming = <String, OnlineTrack>{};

/// The online song behind a player track, or null for a file in the library.
OnlineTrack? onlineFor(String path) => _streaming[path];

/// The small copy of an online song used to find its beats, by its stream address.
final _analysis = <String, String>{};

/// Where to fetch the audio for beat sync of the online song playing from [path], if any.
String? analysisFor(String path) => _analysis[path];

/// Set to a query to open the Online section and search for it.
final openOnlineProvider = StateProvider<String?>((_) => null);

/// When a stream address stops working, read from its `expire` value (seconds since 1970).
DateTime? streamExpiry(String url) {
  final seconds = int.tryParse(Uri.tryParse(url)?.queryParameters['expire'] ?? '');
  return seconds == null ? null : DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
}

/// Whether a stream address still has at least two minutes left. One with no expiry counts as fresh.
bool streamIsFresh(String url, {DateTime? now}) {
  final until = streamExpiry(url);
  return until == null || until.isAfter((now ?? DateTime.now()).add(const Duration(minutes: 2)));
}

final onlineProvider = NotifierProvider<OnlineController, OnlineState>(OnlineController.new);

/// Where downloads are saved. Changeable in the Online screen.
String defaultDownloadDir() {
  if (Platform.isAndroid) return '/storage/emulated/0/Music/Lumora';
  final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '';
  return p.join(home, 'Music', 'Lumora');
}

class OnlineController extends Notifier<OnlineState> {
  final _queue = Queue<OnlineTrack>();
  bool _running = false;
  int _searchId = 0;

  @override
  OnlineState build() {
    Future.microtask(checkTools_);
    // Keep one online song queued after the one playing, and renew a stream address that ran out.
    ref.listen(playerProvider.select((s) => (s.current?.path, s.index, s.queue.length)), (_, _) {
      _refreshIfExpired();
      _queueNext(_playId);
    });
    ref.listen(playerProvider.select((s) => s.playing), (was, now) {
      if (now && was == false) {
        _refreshIfExpired();
        _queueNext(_playId); // in case it could not be done without internet
      }
    });
    return const OnlineState();
  }

  String get downloadDir => ref.read(prefsProvider).getString('download_dir') ?? defaultDownloadDir();
  bool get withLyrics => ref.read(prefsProvider).getBool('download_lyrics') ?? true;

  Future<void> setDownloadDir(String dir) async {
    await ref.read(prefsProvider).setString('download_dir', dir);
    state = state.copyWith();
  }

  Future<void> checkTools_() async {
    if (!onlineSupported) return;
    final tools = await checkTools(); // first, so a newer state is not overwritten
    state = state.copyWith(tools: tools);
  }

  Future<void>? _installing;

  /// Installs yt-dlp and ffmpeg into Lumora's own folder. Calls made while one install
  /// runs wait for that same install.
  Future<void> install({bool update = false}) => _installing ??= () async {
    state = state.copyWith(installing: 'Starting…', installError: '');
    try {
      await installTools((m) {
        if (m.isNotEmpty) state = state.copyWith(installing: m);
      }, update: update);
      final tools = await checkTools();
      state = state.copyWith(installing: '', tools: tools);
    } catch (e) {
      final tools = await checkTools();
      state = state.copyWith(installing: '', installError: errorText(e), tools: tools);
    } finally {
      _installing = null;
    }
  }();

  /// The first play or download sets the tools up by itself, then carries on.
  Future<void> _ensureTools() async {
    if (state.tools == null) await checkTools_();
    if (!(state.tools?.ready ?? false)) await install();
    if (!(state.tools?.ready ?? false)) {
      throw FriendlyError(state.installError.isNotEmpty ? state.installError : 'The download tools could not be set up.', code: 'MISSING');
    }
  }

  Future<void> search(String query) async {
    // On a phone, online mode is off until the user turns it on: nothing is sent before that.
    if (Platform.isAndroid && !(state.tools?.ready ?? false)) return;
    final q = query.trim();
    final id = ++_searchId;
    if (q.isEmpty) {
      state = state.copyWith(query: '', results: const [], error: '', searching: false);
      return;
    }
    state = state.copyWith(query: q, searching: true, error: '');
    try {
      final found = await searchOnline(q);
      if (id != _searchId) return; // a newer search replaced this one
      state = state.copyWith(searching: false, results: found, error: found.isEmpty ? 'Nothing found for “$q”.' : '');
      // Looking up a stream takes several seconds, most of all on a phone. Get the top
      // results ready now, side by side, so that tapping one of them starts at once.
      if (state.tools?.ytDlp ?? false) {
        for (final r in found.where((r) => r.videoId.isNotEmpty).take(3)) {
          unawaited(_stream(r.videoId).then((_) {}, onError: (_) {}));
        }
      }
    } catch (e) {
      if (id != _searchId) return;
      state = state.copyWith(searching: false, results: const [], error: errorText(e));
    }
  }

  bool _picking = false;

  /// Fills [OnlineState.picks]: songs like one the user plays a lot (a different one each
  /// day), or today's popular songs for an empty library. Kept for a day, so opening
  /// Online is instant and works with no internet.
  Future<void> loadPicks() async {
    if (state.tools == null) await checkTools_();
    if (Platform.isAndroid && !(state.tools?.ready ?? false)) return; // online mode is off
    if (_picking) return;
    _picking = true;
    try {
      final prefs = ref.read(prefsProvider);
      final now = DateTime.now();
      DateTime? savedAt;
      try {
        final saved = jsonDecode(prefs.getString('online_picks') ?? '{}');
        savedAt = DateTime.fromMillisecondsSinceEpoch((saved['at'] as num?)?.toInt() ?? 0);
        final tracks = _list(saved['tracks']).map(OnlineTrack.fromJson).whereType<OnlineTrack>().toList();
        if (tracks.isNotEmpty && state.picks.isEmpty) state = state.copyWith(picks: tracks, picksTitle: '${saved['title'] ?? ''}');
      } catch (_) {}
      if (state.picks.isNotEmpty && savedAt != null && now.difference(savedAt) < const Duration(days: 1)) return;

      state = state.copyWith(loadingPicks: true);
      String? seed;
      var title = 'Popular today';
      // Only songs downloaded from Online seed the picks: YouTube Music knows those already,
      // and nothing else about the library leaves the device.
      final dir = downloadDir;
      final top = (await ref.read(dbProvider).topTracks(200)).where((t) => p.isWithin(dir, t.path)).take(7);
      final known = top.where((t) => t.artist.trim().isNotEmpty && t.artist != 'Unknown artist').toList();
      if (known.isNotEmpty) {
        final t = known[now.difference(DateTime(2024)).inDays % known.length];
        seed = '${t.title} ${t.artist}';
        title = 'Because you like ${t.artist.split(RegExp(r',|&| feat\.| ft\.', caseSensitive: false)).first.trim()}';
      }
      final found = await suggestOnline(seed);
      if (found.tracks.isEmpty) return;
      if (found.name == 'popular') title = 'Popular today';
      state = state.copyWith(picks: found.tracks, picksTitle: title);
      await prefs.setString(
        'online_picks',
        jsonEncode({
          'at': now.millisecondsSinceEpoch,
          'title': title,
          'tracks': [for (final t in found.tracks) t.toJson()],
        }),
      );
    } catch (_) {
      // No internet: the saved songs stay, however old; with none, the search hint shows.
    } finally {
      _picking = false;
      if (state.loadingPicks) state = state.copyWith(loadingPicks: false);
    }
  }

  static List<dynamic> _list(dynamic v) => v is List ? v : const [];

  int _playId = 0;

  /// Stream addresses already looked up, by song id. Each is good for a few hours.
  final _urls = <String, Future<StreamUrls>>{};
  final _urlOf = <String, StreamUrls>{};

  Future<StreamUrls> _stream(String videoId) {
    final known = _urlOf[videoId];
    if (known != null && streamIsFresh(known.play)) return Future.value(known);
    return _urls[videoId] ??= streamUrl(videoId)
        .then((url) {
          _urlOf[videoId] = url;
          return url;
        })
        // A block body: `=> _urls.remove(...)` would hand back this very future, and
        // whenComplete would then wait for itself forever.
        .whenComplete(() {
          _urls.remove(videoId);
        });
  }

  /// A player track for an online song: stream address, cover, and the song's details.
  Future<Track> _playable(OnlineTrack wanted) async {
    final t = await resolveOnline(wanted);
    // Side by side, but awaited one by one: a failure then comes through as itself
    // (a record's `.wait` would wrap it). The cover never fails, it is just left out.
    final cover = cacheCover(t, await dataPath('online_art'));
    final urls = await _stream(t.videoId);
    // A known address needs no internet to look up, but does to play: without internet,
    // say so instead of stopping what plays for a song that can't load.
    if (!await _reachable(urls.play)) {
      throw const FriendlyError('Could not reach the service. Check the connection.', code: 'OFFLINE');
    }
    final art = await cover;
    _streaming[urls.play] = t;
    _analysis[urls.play] = urls.analyse;
    return Track(
      id: -(t.videoId.hashCode.abs() + 1), // never a library row
      path: urls.play,
      title: t.title,
      artist: t.artist.isEmpty ? 'Unknown artist' : t.artist,
      album: t.album.isEmpty ? 'Online' : t.album,
      durationMs: (t.duration * 1000).round(),
      artPath: art == null || art.isEmpty ? null : art,
      fileModified: 0,
      favorite: false,
      playCount: 0,
      addedAt: DateTime.now(),
    );
  }

  static Future<bool> _reachable(String url) async {
    try {
      return (await InternetAddress.lookup(Uri.parse(url).host).timeout(const Duration(seconds: 4))).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Plays an online song straight away, without saving it. The songs after it in [from]
  /// (the search results by default) follow on.
  Future<void> play(OnlineTrack wanted, {List<OnlineTrack>? from}) async {
    final id = ++_playId;
    final player = ref.read(playerProvider.notifier);
    final starts = player.queueStarts, unplugs = player.unplugs;
    // Something else was chosen while this one got ready (a slow connection can take a
    // minute): that one keeps playing.
    bool replaced() => id != _playId || player.queueStarts != starts;
    state = state.copyWith(loading: wanted.url, playErrors: {...state.playErrors}..remove(wanted.url));
    try {
      await _ensureTools();
      if (replaced()) return _doneLoading(id);
      final track = await _playable(wanted);
      if (replaced()) return _doneLoading(id);
      final list = from ?? state.results;
      final at = list.indexWhere((r) => r.url == wanted.url);
      _upNext
        ..clear()
        ..addAll(at < 0 ? const [] : list.skip(at + 1));
      // Earbuds pulled out while it got ready: open it paused, not out loud.
      await player.playQueue([track], autoplay: player.unplugs == unplugs);
      _doneLoading(id);
    } catch (e) {
      if (replaced()) return _doneLoading(id);
      state = state.copyWith(loading: '', playErrors: {...state.playErrors, wanted.url: errorText(e)});
    }
  }

  /// Clears the "getting ready" mark, unless a newer online song has it now.
  void _doneLoading(int id) {
    if (id == _playId) state = state.copyWith(loading: '');
  }

  final _upNext = Queue<OnlineTrack>();
  bool _queueing = false;

  /// When the song playing is online and the last in the queue, gets the next result ready behind it.
  Future<void> _queueNext(int id) async {
    if (_queueing || _upNext.isEmpty) return;
    final ps = ref.read(playerProvider);
    final cur = ps.current;
    if (cur == null || onlineFor(cur.path) == null || ps.index != ps.queue.length - 1) return;
    final player = ref.read(playerProvider.notifier);
    final starts = player.queueStarts;
    _queueing = true;
    try {
      for (var tries = 0; tries < 3 && _upNext.isNotEmpty && id == _playId; tries++) {
        final next = _upNext.removeFirst();
        try {
          final track = await _playable(next);
          // Only behind the same online queue, never into one chosen meanwhile.
          if (id != _playId || player.queueStarts != starts) return;
          await player.append(track);
          return;
        } on FriendlyError catch (e) {
          // No internet: keep it for later. Anything else: try the one after it.
          if (e.code == 'OFFLINE' || e.code == 'TIMEOUT') {
            _upNext.addFirst(next);
            _retryWhenOnline(id);
            return;
          }
        } catch (_) {}
      }
    } finally {
      _queueing = false;
    }
  }

  Timer? _netRetry;

  /// Gets the next song ready once the internet is back (for up to ten minutes), and
  /// starts it if the queue ran out meanwhile.
  void _retryWhenOnline(int id) {
    final player = ref.read(playerProvider.notifier)..waitForInternet(true);
    final starts = player.queueStarts;
    final until = DateTime.now().add(const Duration(minutes: 10));
    _netRetry?.cancel();
    _netRetry = Timer.periodic(const Duration(seconds: 4), (t) async {
      // Stop waiting once something else was chosen (that also ends the player's wait).
      if (id != _playId || player.queueStarts != starts || DateTime.now().isAfter(until)) return t.cancel();
      try {
        if ((await InternetAddress.lookup('music.youtube.com').timeout(const Duration(seconds: 3))).isEmpty) return;
      } catch (_) {
        return; // still offline
      }
      t.cancel();
      final ended = player.player.state.completed;
      final before = ref.read(playerProvider).queue.length;
      await _queueNext(id);
      if (id != _playId || player.queueStarts != starts || _netRetry?.isActive == true) return; // moved on, or a new wait started
      // Starts it only if still waiting for it: not after a pause or an unplug meanwhile.
      if (ended && player.waitingForInternet && ref.read(playerProvider).queue.length > before) {
        await player.jump(before);
      } else {
        player.waitForInternet(false);
      }
    });
  }

  bool _refreshing = false;

  /// A stream address stops working after a few hours. If the current song's has run out
  /// (paused overnight, or queued long ago), get a new one and carry on from the same place.
  Future<void> _refreshIfExpired() async {
    if (_refreshing) return;
    final player = ref.read(playerProvider.notifier);
    final cur = ref.read(playerProvider).current;
    if (cur == null) return;
    final t = onlineFor(cur.path);
    if (t == null || streamIsFresh(cur.path)) return;
    _refreshing = true;
    try {
      _urlOf.remove(t.videoId);
      final urls = await _stream(t.videoId);
      _streaming[urls.play] = t;
      _analysis[urls.play] = urls.analyse;
      // Only for the song it was asked for: another song may be playing by now.
      if (ref.read(playerProvider).current?.path != cur.path) return;
      await player.reopenCurrent(urls.play, at: player.player.state.position);
    } catch (_) {
      // Left as it is: tapping the song again in Online starts it afresh.
    } finally {
      _refreshing = false;
    }
  }

  void _set(String url, Job job) => state = state.copyWith(jobs: {...state.jobs, url: job});

  /// The download running now, and how to stop it.
  OnlineTrack? _downloading;
  Cancel? _stopDownload;

  /// Stops a download: takes it out of the queue, or ends it while it runs. A song only
  /// moves into the library once it is complete, so a stopped one leaves nothing behind.
  void cancel(OnlineTrack t) {
    _queue.removeWhere((q) => q.url == t.url);
    if (_downloading?.url == t.url) _stopDownload?.stop();
    _forget(t.url);
  }

  /// Stops every download, queued or running.
  void cancelAll() {
    final urls = [for (final q in _queue) q.url, ?_downloading?.url];
    _queue.clear();
    _stopDownload?.stop();
    for (final url in urls) {
      _forget(url);
    }
  }

  void _forget(String url) {
    if (!state.jobs.containsKey(url)) return;
    state = state.copyWith(jobs: {...state.jobs}..remove(url));
  }

  /// Queues a download. One runs at a time, so the service is not hammered.
  void download(OnlineTrack t) {
    final job = state.jobs[t.url];
    if (job != null && job.state != JobState.failed) return;
    _set(t.url, const Job(JobState.queued));
    _queue.add(t);
    _pump();
  }

  void downloadAll() {
    for (final t in state.results) {
      download(t);
    }
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (_queue.isNotEmpty) {
        final t = _queue.removeFirst();
        final stop = _stopDownload = Cancel();
        _downloading = t;
        _set(t.url, const Job(JobState.working, stage: 'Starting'));
        try {
          await _ensureTools();
          stop.check();
          final dir = downloadDir;
          void stage(String s) {
            if (!stop.stopped) _set(t.url, Job(JobState.working, stage: s));
          }

          final path = Platform.isAndroid
              ? await downloadOnPhone(t, [dir, p.join(await dataDir(), 'Downloads')], withLyrics: withLyrics, stage: stage, cancel: stop)
              : await downloadOnline(t, dir, withLyrics: withLyrics, stage: stage, cancel: stop);
          await _addToLibrary(p.dirname(path));
          // Also when a cancel came too late to stop it: it is in the library, so say so.
          _set(t.url, Job(JobState.done, path: path));
        } catch (e) {
          if (stop.stopped) continue; // cancelled: the row is back to its download button
          final missing = e is FriendlyError && e.code == 'MISSING';
          _set(t.url, Job(JobState.failed, error: errorText(e)));
          if (missing) {
            // No point trying the rest without the tools.
            for (final rest in _queue) {
              _set(rest.url, const Job(JobState.failed, error: 'yt-dlp or ffmpeg is missing.'));
            }
            _queue.clear();
            await checkTools_();
          }
        } finally {
          _downloading = null;
          _stopDownload = null;
        }
      }
    } finally {
      _running = false;
    }
  }

  /// Makes sure the download folder is one of the library's folders, then starts a rescan,
  /// so the new song (with its cover and lyrics) shows up like any other. The next download
  /// doesn't wait for it: rescans asked for meanwhile run as one.
  Future<void> _addToLibrary(String dir) async {
    final db = ref.read(dbProvider);
    final folders = (await db.select(db.folders).get()).map((f) => f.path);
    if (!folders.any((f) => p.equals(f, dir) || p.isWithin(f, dir))) {
      await db.into(db.folders).insert(FoldersCompanion.insert(path: dir), mode: InsertMode.insertOrIgnore);
    }
    unawaited(ref.read(scanProvider.notifier).rescan());
  }

  /// The library row for a finished download, once the library has picked it up.
  Future<Track?> trackFor(String path) async {
    final row = await _row(path);
    if (row != null) return row;
    await ref.read(scanProvider.notifier).rescan();
    return _row(path);
  }

  Future<Track?> _row(String path) async {
    final db = ref.read(dbProvider);
    final rows = await (db.select(db.tracks)..where((t) => t.path.equals(path))).get();
    if (rows.isNotEmpty) return rows.first;
    final all = await db.select(db.tracks).get();
    for (final t in all) {
      if (p.equals(t.path, path)) return t;
    }
    return null;
  }
}
