import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/theme_controller.dart';
import '../theme/lumora_theme.dart';
import 'player.dart';
import 'sound.dart';

class VolumeState {
  const VolumeState(this.level, this.muted);

  /// 0..1. mpv already maps its volume to a loudness curve, so linear here feels right.
  final double level;
  final bool muted;

  double get effective => muted ? 0 : level;
}

/// App volume, on top of the system volume. Remembered between launches.
final volumeProvider = NotifierProvider<VolumeController, VolumeState>(VolumeController.new);

class VolumeController extends Notifier<VolumeState> {
  @override
  VolumeState build() {
    final prefs = ref.read(prefsProvider);
    return VolumeState((prefs.getDouble('volume') ?? 1).clamp(0, 1).toDouble(), prefs.getBool('muted') ?? false);
  }

  void set(double v) {
    state = VolumeState(v.clamp(0, 1).toDouble(), false);
    apply();
    ref.read(prefsProvider)
      ..setDouble('volume', state.level)
      ..setBool('muted', false);
  }

  void nudge(double by) => set((state.muted ? 0 : state.level) + by);

  void toggleMute() {
    // Unmuting at zero would be silent: come back at a sensible level instead.
    state = state.muted || state.level == 0 ? VolumeState(state.level == 0 ? .5 : state.level, false) : VolumeState(state.level, true);
    apply();
    ref.read(prefsProvider)
      ..setDouble('volume', state.level)
      ..setBool('muted', state.muted);
  }

  /// Pushes the current level to the player. Also called once when the player starts.
  Future<void> apply() async {
    try {
      // Fades between songs and equalizer boosts (Settings → Sound) scale the level down.
      final sound = ref.exists(soundProvider) ? ref.read(soundProvider.notifier).level : 1.0;
      await ref.read(playerProvider.notifier).player.setVolume(state.effective * sound * 100);
    } catch (_) {}
  }
}

/// Mute button plus slider. The mouse wheel over it nudges the volume.
class VolumeControl extends ConsumerWidget {
  const VolumeControl({super.key, required this.theme, this.width = 150});
  final LumoraTheme theme;
  final double width;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(volumeProvider);
    final c = ref.read(volumeProvider.notifier);
    final icon = v.effective == 0
        ? Icons.volume_off_rounded
        : v.effective < .45
        ? Icons.volume_down_rounded
        : Icons.volume_up_rounded;
    return Listener(
      onPointerSignal: (e) {
        if (e is PointerScrollEvent) c.nudge(e.scrollDelta.dy < 0 ? .05 : -.05);
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: v.muted ? 'Unmute' : 'Mute',
            icon: Icon(icon, color: v.muted ? theme.textDim : theme.text),
            onPressed: c.toggleMute,
          ),
          SizedBox(
            width: width,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                activeTrackColor: theme.accent,
                inactiveTrackColor: theme.textDim.withValues(alpha: .25),
                thumbColor: theme.accent,
              ),
              child: Slider(
                value: v.effective,
                onChanged: c.set,
                semanticFormatterCallback: (x) => 'Volume ${(x * 100).round()}%',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
