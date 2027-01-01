import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'paths.dart';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../online/controller.dart' show analysisFor, onlineFor;
import '../theme/theme_controller.dart';
import 'energy.dart';
import 'player.dart';

/// Comfort switches (Settings → Motion).
final motionProvider = NotifierProvider<PrefBool, bool>(() => PrefBool('motion', true));
final reactiveProvider = NotifierProvider<PrefBool, bool>(() => PrefBool('music_reactive', true));
final spinProvider = NotifierProvider<PrefBool, bool>(() => PrefBool('spin_record', true));

/// The music, measured live: [level] is loudness 0..1, [beat] jumps to 1 on a beat and decays.
class PulseValue {
  const PulseValue(this.level, this.beat);
  final double level, beat;
  static const zero = PulseValue(0, 0);
}

/// Live loudness and beats of what is playing, read from the song's energy map
/// (see energy.dart) at the current playback position, so it is exact, not guessed.
///
/// A [ValueNotifier] rather than provider state, so 30 updates a second repaint
/// only the painters that listen, never whole widget trees.
final pulseProvider = Provider<ValueNotifier<PulseValue>>((ref) {
  final out = ValueNotifier(PulseValue.zero);
  final engine = _PulseEngine(ref, out);
  ref.onDispose(engine.dispose);
  return out;
});

class _PulseEngine {
  _PulseEngine(this.ref, this.out) {
    _timer = Timer.periodic(const Duration(milliseconds: 33), (_) => _tick());
  }

  final Ref ref;
  final ValueNotifier<PulseValue> out;
  late final Timer _timer;
  String? _path;
  Uint8List? _map;
  double _level = 0, _beat = 0;
  int _lastFrame = -1;
  Duration _pos = Duration.zero;
  DateTime _posAt = DateTime.now();

  bool _decoding = false;

  /// One decode at a time; skipping through ten songs only analyses the one you land on.
  /// Then the next song in the queue is analysed too, so its beats are ready when it starts.
  Future<void> _load(String path) async {
    _path = path;
    _map = null;
    if (_decoding) return; // picked up again when the current decode finishes
    _decoding = true;
    try {
      final dir = await dataPath('energy');
      String? doing;
      while (_path != null) {
        if (doing != _path) {
          doing = _path;
          final map = await _energyOf(doing!, dir, (opening) {
            if (_path == doing && _map == null) _map = opening;
          });
          if (_path == doing) _map = map;
          continue;
        }
        final next = _nextFile();
        if (next == null || !_ready.add(next)) break;
        if (_ready.length > 500) _ready.clear();
        await loadEnergy(next, dir); // kept on disk for when it plays
      }
    } catch (e) {
      debugPrint('energy: $e');
    } finally {
      _decoding = false;
    }
  }

  /// Songs already analysed ahead of time in this run.
  final _ready = <String>{};

  Future<Uint8List?> _energyOf(String path, String dir, void Function(Uint8List) onStart) {
    final song = onlineFor(path);
    if (song == null) return loadEnergy(path, dir, onStart: onStart);
    // Without an address (a song kept on disk) the map saved on its first play is still used.
    return loadEnergyOnline(analysisFor(path) ?? '', song.videoId, dir, onStart: onStart);
  }

  /// The next song in the queue, if it is a file.
  String? _nextFile() {
    final s = ref.read(playerProvider);
    final i = s.index + 1;
    if (i <= 0 || i >= s.queue.length) return null;
    final path = s.queue[i].path;
    return path.startsWith('http') ? null : path;
  }

  void _tick() {
    // Nothing to animate in the background, and nothing to do once settled while paused.
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed && life != AppLifecycleState.inactive) return;
    final now = ref.read(playerProvider);
    if (!now.playing && _level < .002 && _beat < .002) {
      if (out.value.level != 0 || out.value.beat != 0) out.value = PulseValue.zero;
      return;
    }
    final track = now.current;
    final enabled = ref.read(reactiveProvider) && ref.read(motionProvider);
    if (track != null && track.path != _path) {
      if (!track.path.startsWith('http') || enabled) {
        _load(track.path);
      } else {
        // An online song costs a small download to analyse: only when the theme uses its beats.
        _map = null;
      }
    }

    var target = 0.0;
    if (enabled && now.playing && track != null) {
      // media_kit reports position in steps; extrapolate between them for smooth motion.
      final p = ref.read(playerProvider.notifier).player.state.position;
      final t = DateTime.now();
      if (p != _pos) {
        _pos = p;
        _posAt = t;
      }
      // mpv can report a slightly negative position right at a track change.
      final ms = math.max(0, _pos.inMilliseconds + t.difference(_posAt).inMilliseconds.clamp(0, 400));
      final map = _map;
      if (map != null && ms ~/ energyFrameMs < map.length) {
        final f = ms ~/ energyFrameMs;
        target = (map[f] & 0x7f) / 127;
        // Fire for any beat passed since the last tick; skip if we jumped (seek).
        if (_lastFrame >= 0 && f > _lastFrame && f - _lastFrame < 10) {
          for (var i = _lastFrame + 1; i <= f; i++) {
            if (map[i] & 0x80 != 0) _beat = 1;
          }
        }
        _lastFrame = f;
      } else {
        // Still analysing, can't decode this format, or past the analysed part: a gentle sway.
        target = .35 + .1 * math.sin(ms / 900);
      }
    }
    _level += (target - _level) * (target > _level ? .6 : .18);
    _beat *= .84;
    if (!now.playing) _lastFrame = -1;
    out.value = PulseValue(_level, _beat);
  }

  void dispose() {
    _timer.cancel();
    out.dispose();
  }
}

/// A smooth 0..1 wobble for idle animation, so nothing looks frozen while paused.
double breathe(double t, [double speed = .5]) => .5 + .5 * math.sin(t * speed * 2 * math.pi);
