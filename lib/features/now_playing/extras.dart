import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/player.dart';
import '../../core/sleep.dart';
import '../../core/sound.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/art.dart';

/// The songs after the one playing: drag to reorder, swipe or ✕ to remove, tap to jump.
Future<void> showUpNext(BuildContext context) =>
    showModalBottomSheet(context: context, showDragHandle: true, isScrollControlled: true, builder: (_) => const _UpNext());

class _UpNext extends ConsumerWidget {
  const _UpNext();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final s = ref.watch(playerProvider);
    final p = ref.read(playerProvider.notifier);
    final base = s.index + 1;
    final next = base <= 0 || base >= s.queue.length ? const [] : s.queue.sublist(base);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .7,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 8, 6),
            child: Row(
              children: [
                Text(
                  'Up next',
                  style: TextStyle(color: t.text, fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 10),
                Text(next.length == 1 ? '1 song' : '${next.length} songs', style: TextStyle(color: t.textDim)),
                const Spacer(),
                if (next.isNotEmpty) TextButton(onPressed: p.clearUpNext, child: const Text('Clear')),
              ],
            ),
          ),
          Expanded(
            child: next.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Text(
                        'Nothing after this song. Press and hold a song in your library and choose Play next or Add to queue.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: t.textDim),
                      ),
                    ),
                  )
                : ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: next.length,
                    onReorder: (from, to) => p.moveTo(base + from, base + to),
                    itemBuilder: (_, i) {
                      final tr = next[i];
                      return Dismissible(
                        key: ValueKey('${base + i}|${tr.path}'),
                        direction: DismissDirection.endToStart,
                        onDismissed: (_) => p.removeAt(base + i),
                        background: Container(
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 24),
                          color: Colors.red.withValues(alpha: .25),
                          child: const Icon(Icons.delete_outline_rounded),
                        ),
                        child: ListTile(
                          contentPadding: const EdgeInsets.only(left: 4, right: 12),
                          leading: ReorderableDragStartListener(
                            index: i,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.drag_indicator_rounded, color: t.textDim),
                                  const SizedBox(width: 8),
                                  Artwork(path: tr.artPath, size: 40),
                                ],
                              ),
                            ),
                          ),
                          title: Text(tr.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            tr.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: t.textDim),
                          ),
                          trailing: IconButton(
                            tooltip: 'Remove from queue',
                            icon: Icon(Icons.close_rounded, color: t.textDim),
                            onPressed: () => p.removeAt(base + i),
                          ),
                          onTap: () => p.jump(base + i),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Stop the music after a while, or when this song ends.
Future<void> showSleepTimer(BuildContext context) =>
    showModalBottomSheet(context: context, showDragHandle: true, builder: (_) => const _SleepSheet());

class _SleepSheet extends ConsumerStatefulWidget {
  const _SleepSheet();

  @override
  ConsumerState<_SleepSheet> createState() => _SleepSheetState();
}

class _SleepSheetState extends ConsumerState<_SleepSheet> {
  late final Timer _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(themeProvider);
    final s = ref.watch(sleepProvider);
    final timer = ref.read(sleepProvider.notifier);
    String? status;
    if (s.endOfSong) status = 'Stops when this song ends';
    if (s.endsAt != null) {
      final left = s.endsAt!.difference(DateTime.now());
      final m = left.inMinutes, sec = left.inSeconds % 60;
      status = 'Stops in $m:${sec.toString().padLeft(2, '0')}';
    }
    void pick(VoidCallback f) {
      f();
      Navigator.pop(context);
    }

    Widget option(String label, VoidCallback f) => ListTile(title: Text(label), onTap: () => pick(f));
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(
              'Sleep timer',
              style: TextStyle(color: t.text, fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          if (status != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(status, style: TextStyle(color: t.accent)),
            ),
          for (final m in const [15, 30, 45, 60]) option('$m minutes', () => timer.after(Duration(minutes: m))),
          option('End of this song', timer.atEndOfSong),
          if (s.on)
            ListTile(
              leading: Icon(Icons.timer_off_outlined, color: t.textDim),
              title: const Text('Turn off'),
              onTap: () => pick(timer.off),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// Speed, equalizer and fades between songs.
Future<void> showSound(BuildContext context) =>
    showModalBottomSheet(context: context, showDragHandle: true, isScrollControlled: true, builder: (_) => const _SoundSheet());

class _SoundSheet extends ConsumerWidget {
  const _SoundSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final s = ref.watch(soundProvider);
    final c = ref.read(soundProvider.notifier);
    TextStyle head() => TextStyle(color: t.textDim, letterSpacing: 2, fontSize: 11.5, fontWeight: FontWeight.w600);
    String hz(int f) => f >= 1000 ? '${(f / 1000).toStringAsFixed(f % 1000 == 0 ? 0 : 1)}k' : '$f';
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85, maxWidth: 640),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text(
              'Sound',
              style: TextStyle(color: t.text, fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 18),
            // ── speed
            Row(
              children: [
                Text('SPEED', style: head()),
                const Spacer(),
                Text('${s.speed.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}×', style: t.mono(13, color: t.accent)),
              ],
            ),
            Slider(value: s.speed, min: .5, max: 2, divisions: 30, onChanged: c.setSpeed),
            Wrap(
              spacing: 8,
              children: [
                for (final v in const [.75, 1.0, 1.25, 1.5, 2.0])
                  ChoiceChip(label: Text('$v×'.replaceFirst('.0×', '×')), selected: s.speed == v, onSelected: (_) => c.setSpeed(v)),
              ],
            ),
            const SizedBox(height: 22),
            // ── equalizer
            Text('EQUALIZER', style: head()),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final name in eqPresets.keys) ChoiceChip(label: Text(name), selected: s.preset == name, onSelected: (_) => c.setPreset(name)),
                if (s.preset == 'Custom') const ChoiceChip(label: Text('Custom'), selected: true),
              ],
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < eqBands.length; i++)
              Row(
                children: [
                  SizedBox(
                    width: 48,
                    child: Text('${hz(eqBands[i])} Hz', style: t.mono(11, color: t.textDim)),
                  ),
                  Expanded(
                    child: Slider(value: s.gains[i], min: -12, max: 12, divisions: 48, onChanged: (v) => c.setBand(i, v)),
                  ),
                  SizedBox(
                    width: 52,
                    child: Text(
                      '${s.gains[i] > 0 ? '+' : ''}${s.gains[i].toStringAsFixed(s.gains[i] % 1 == 0 ? 0 : 1)} dB',
                      textAlign: TextAlign.end,
                      style: t.mono(11, color: t.textDim),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 22),
            // ── fades
            Row(
              children: [
                Text('FADE BETWEEN SONGS', style: head()),
                const Spacer(),
                Text(s.fade == 0 ? 'Off' : '${s.fade} s', style: t.mono(13, color: t.accent)),
              ],
            ),
            Slider(value: s.fade.toDouble(), min: 0, max: 12, divisions: 12, onChanged: (v) => c.setFade(v.round())),
            Text(
              'Songs fade out at the end and the next one fades in. Leave it off for albums that flow straight into the next track.',
              style: TextStyle(color: t.textDim, fontSize: 12.5),
            ),
          ],
        ),
      ),
    );
  }
}
