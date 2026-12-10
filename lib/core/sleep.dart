import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'player.dart';

/// What the sleep timer is waiting for: a time, or the end of the song that is playing.
class SleepState {
  const SleepState({this.endsAt, this.endOfSong = false});
  final DateTime? endsAt;
  final bool endOfSong;
  bool get on => endsAt != null || endOfSong;
}

final sleepProvider = NotifierProvider<SleepTimer, SleepState>(SleepTimer.new);

/// Pauses the music after a set time, or when the current song ends.
class SleepTimer extends Notifier<SleepState> {
  Timer? _timer;
  ProviderSubscription<int>? _watch;
  StreamSubscription<Duration>? _pos;

  @override
  SleepState build() {
    ref.onDispose(_stop);
    return const SleepState();
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _watch?.close();
    _watch = null;
    _pos?.cancel();
    _pos = null;
  }

  void off() {
    _stop();
    state = const SleepState();
  }

  void after(Duration d) {
    _stop();
    _timer = Timer(d, () {
      ref.read(playerProvider.notifier).player.pause();
      state = const SleepState();
    });
    state = SleepState(endsAt: DateTime.now().add(d));
  }

  /// Pauses as soon as the next song begins, so the current one plays to its end.
  void atEndOfSong() {
    _stop();
    final start = ref.read(playerProvider).index;
    final p = ref.read(playerProvider.notifier).player;
    void stopNow() {
      p.pause();
      p.seek(Duration.zero);
      off();
    }

    _watch = ref.listen<int>(playerProvider.select((s) => s.index), (_, i) {
      if (i != start) stopNow();
    });
    // With Repeat one the song starts over instead of moving on: catch the jump back to the start.
    var last = p.state.position;
    _pos = p.stream.position.listen((pos) {
      final d = p.state.duration;
      if (d > const Duration(seconds: 5) && last > d - const Duration(seconds: 3) && pos < const Duration(seconds: 2)) stopNow();
      last = pos;
    });
    // The last song in the queue ends without moving on: stop watching then too.
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!ref.read(playerProvider).playing && ref.read(playerProvider.notifier).player.state.completed) off();
    });
    state = const SleepState(endOfSong: true);
  }
}
