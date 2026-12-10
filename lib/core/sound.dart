import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart' hide Track;

import '../theme/theme_controller.dart';
import 'player.dart';
import 'volume.dart';

/// Equalizer bands, in Hz.
const eqBands = [60, 230, 910, 3600, 14000];

/// Ready-made equalizer settings, gains in dB per band.
const eqPresets = <String, List<double>>{
  'Flat': [0, 0, 0, 0, 0],
  'Bass boost': [6, 4, 0, 0, 0],
  'Treble boost': [0, 0, 0, 3, 6],
  'Vocal': [-2, -1, 3, 4, 1],
  'Rock': [4, 2, -2, 2, 4],
  'Pop': [-1, 2, 4, 2, -1],
  'Classical': [4, 2, 0, 2, 3],
};

class SoundState {
  const SoundState({this.speed = 1, this.preset = 'Flat', this.gains = const [0, 0, 0, 0, 0], this.fade = 0});

  /// Playback speed; the pitch stays the same.
  final double speed;

  /// A name from [eqPresets], or 'Custom'.
  final String preset;
  final List<double> gains;

  /// Seconds to fade out at a song's end and in at the next one's start. 0 is off.
  final int fade;

  bool get eqOn => gains.any((g) => g != 0);

  SoundState copyWith({double? speed, String? preset, List<double>? gains, int? fade}) =>
      SoundState(speed: speed ?? this.speed, preset: preset ?? this.preset, gains: gains ?? this.gains, fade: fade ?? this.fade);
}

final soundProvider = NotifierProvider<SoundController, SoundState>(SoundController.new);

/// Speed, equalizer and fades, remembered between launches.
class SoundController extends Notifier<SoundState> {
  StreamSubscription<Duration>? _pos;

  /// 0..1, multiplied into the volume while fading.
  double fadeFactor = 1;

  /// A little less level while the equalizer boosts, so loud songs don't clip.
  double get _preamp {
    final boost = state.gains.fold<double>(0, math.max);
    return math.pow(10, -boost * .6 / 20).toDouble();
  }

  /// What the volume is multiplied by.
  double get level => fadeFactor * (stateOrNull == null ? 1 : _preamp);

  Player get _player => ref.read(playerProvider.notifier).player;

  @override
  SoundState build() {
    final prefs = ref.read(prefsProvider);
    final gains = prefs.getStringList('eq_gains')?.map(double.tryParse).whereType<double>().toList();
    final s = SoundState(
      speed: (prefs.getDouble('speed') ?? 1).clamp(.5, 2).toDouble(),
      preset: prefs.getString('eq_preset') ?? 'Flat',
      gains: gains != null && gains.length == eqBands.length ? [for (final g in gains) g.clamp(-12, 12).toDouble()] : const [0, 0, 0, 0, 0],
      fade: (prefs.getInt('fade_seconds') ?? 0).clamp(0, 12),
    );
    _pos = _player.stream.position.listen(_onPosition);
    ref.onDispose(() => _pos?.cancel());
    Future.microtask(() => _apply(s));
    return s;
  }

  Future<void> _apply(SoundState s) async {
    try {
      await _player.setRate(s.speed);
    } catch (_) {}
    await _applyEq(s.gains);
  }

  /// mpv's audio filters: one peaking filter per band.
  Future<void> _applyEq(List<double> gains) async {
    final p = _player.platform;
    if (p is! NativePlayer) return;
    final filters = <String>[
      for (var i = 0; i < eqBands.length; i++)
        if (gains[i] != 0) 'lavfi-equalizer=f=${eqBands[i]}:t=o:w=1.5:g=${gains[i].toStringAsFixed(1)}',
    ];
    try {
      await p.setProperty('af', filters.join(','));
    } catch (_) {}
    ref.read(volumeProvider.notifier).apply(); // the level drop for boosts
  }

  void setSpeed(double v) {
    final speed = (v * 20).round() / 20; // steps of 0.05
    state = state.copyWith(speed: speed.clamp(.5, 2).toDouble());
    _player.setRate(state.speed);
    ref.read(prefsProvider).setDouble('speed', state.speed);
  }

  void setPreset(String name) {
    final g = eqPresets[name];
    if (g == null) return;
    _setEq(name, [...g]);
  }

  void setBand(int i, double db) {
    final g = [...state.gains]..[i] = (db * 2).round() / 2;
    final match = eqPresets.entries.where((e) => _same(e.value, g)).firstOrNull?.key;
    _setEq(match ?? 'Custom', g);
  }

  static bool _same(List<double> a, List<double> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _setEq(String preset, List<double> gains) {
    state = state.copyWith(preset: preset, gains: gains);
    _applyEq(gains);
    ref.read(prefsProvider)
      ..setString('eq_preset', preset)
      ..setStringList('eq_gains', [for (final g in gains) '$g']);
  }

  void setFade(int seconds) {
    state = state.copyWith(fade: seconds);
    ref.read(prefsProvider).setInt('fade_seconds', seconds);
    if (seconds == 0) _setFactor(1);
  }

  /// Turns the volume down over the last seconds of a song and up over the first.
  void _onPosition(Duration pos) {
    final f = state.fade;
    if (f == 0) return;
    final total = _player.state.duration;
    if (total <= Duration.zero) return;
    final fadeMs = math.min(f * 1000, total.inMilliseconds ~/ 4).toDouble();
    if (fadeMs < 200) return _setFactor(1); // too short to fade
    final left = (total - pos).inMilliseconds.toDouble();
    final into = pos.inMilliseconds.toDouble();
    final factor = math.min(into / fadeMs, left / fadeMs).clamp(0.0, 1.0).toDouble();
    _setFactor(factor);
  }

  void _setFactor(double f) {
    if ((f - fadeFactor).abs() < .02 && f != 1 && f != 0) return;
    if (f == fadeFactor) return;
    fadeFactor = f;
    ref.read(volumeProvider.notifier).apply();
  }
}
