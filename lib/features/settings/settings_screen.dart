import 'dart:io';

import 'package:flutter/material.dart';

import '../../online/models.dart' show onlineSupported;
import '../../online/online_results.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import '../../core/pulse.dart';
import '../../data/providers.dart';
import '../../core/sound.dart';
import '../now_playing/extras.dart';
import '../../theme/lumora_theme.dart';
import '../../theme/theme_controller.dart';
import '../../theme/themes.dart';
import '../../widgets/brand.dart';
import '../library/library_screen.dart';
import 'themes_screen.dart';
import '../../widgets/focus_tap.dart';

/// Folders a phone starts with; it finds songs everywhere anyway, so they aren't listed.
const _phoneDefaults = {'/storage/emulated/0/Music', '/storage/emulated/0/Download', '/storage/emulated/0/Audio'};

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final folders = ref.watch(foldersProvider).value ?? const [];
    final hidden = ref.watch(hiddenFoldersProvider);
    final rules = ref.watch(libraryRulesProvider);
    final scan = ref.watch(scanProvider);
    final scanning = scan != null && !scan.finished;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 40),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(t.heading('Settings'), style: t.display(40)),
        ),

        _Section(
          theme: t,
          title: 'Theme',
          trailing: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ThemesScreen())),
            child: Text('All ${lumoraThemes.length} themes'),
          ),
        ),
        const _ThemeStrip(),

        _Section(theme: t, title: 'Font'),
        const Card(child: _FontPicker()),

        _Section(theme: t, title: 'Text size'),
        const Card(child: _TextSize()),

        _Section(theme: t, title: 'Motion'),
        const Card(child: _MotionTiles()),
        _Section(theme: t, title: 'Sound'),
        Card(
          child: ListTile(
            leading: Icon(Icons.tune_rounded, color: t.accent),
            title: const Text('Speed, equalizer and fades'),
            subtitle: Text(
              (() {
                final s = ref.watch(soundProvider);
                return [if (s.speed != 1) '${s.speed}× speed', s.eqOn ? s.preset : 'Equalizer off', if (s.fade > 0) '${s.fade} s fades'].join(' · ');
              })(),
              style: TextStyle(color: t.textDim),
            ),
            trailing: Icon(Icons.chevron_right_rounded, color: t.textDim),
            onTap: () => showSound(context),
          ),
        ),
        _Section(theme: t, title: Platform.isAndroid ? 'Library' : 'Music folders'),
        Card(
          child: Column(
            children: [
              if (Platform.isAndroid)
                ListTile(
                  leading: Icon(Icons.smartphone_rounded, color: t.accent),
                  title: const Text('Songs anywhere on this phone'),
                  subtitle: Text('Found by themselves, SD card included. Ringtones and alarms are never added.', style: TextStyle(color: t.textDim)),
                ),
              for (final f in folders.where((f) => !(Platform.isAndroid && _phoneDefaults.contains(f.path))))
                ListTile(
                  leading: Icon(Icons.folder_outlined, color: t.textDim),
                  title: Text(f.path, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(
                    tooltip: 'Remove folder',
                    icon: const Icon(Icons.close),
                    onPressed: () => ref.read(scanProvider.notifier).removeFolder(f.path),
                  ),
                ),
              ListTile(
                leading: Icon(Icons.create_new_folder_outlined, color: t.accent),
                title: Text(Platform.isAndroid ? 'Add a folder Android missed' : 'Add folder'),
                onTap: () => pickFolder(ref),
              ),
              SwitchListTile(
                secondary: Icon(Icons.chat_bubble_outline_rounded, color: t.textDim),
                title: const Text('Leave out WhatsApp audio'),
                subtitle: Text('Voice notes and audio sent in chats', style: TextStyle(color: t.textDim)),
                value: rules.chatAudio,
                onChanged: (v) => ref.read(scanProvider.notifier).setRule('skip_chat_audio', v),
              ),
              SwitchListTile(
                secondary: Icon(Icons.mic_none_rounded, color: t.textDim),
                title: const Text('Leave out recordings'),
                subtitle: Text('Call recordings and voice recorder files', style: TextStyle(color: t.textDim)),
                value: rules.recordings,
                onChanged: (v) => ref.read(scanProvider.notifier).setRule('skip_recordings', v),
              ),
              if (Platform.isAndroid)
                SwitchListTile(
                  secondary: Icon(Icons.timer_outlined, color: t.textDim),
                  title: const Text('Leave out short clips'),
                  subtitle: Text('Anything under 30 seconds', style: TextStyle(color: t.textDim)),
                  value: rules.shortClips,
                  onChanged: (v) => ref.read(scanProvider.notifier).setRule('skip_short', v),
                ),
              for (final h in hidden)
                ListTile(
                  leading: Icon(Icons.visibility_off_outlined, color: t.textDim),
                  title: Text(p.basename(h), maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    'Hidden · ${h.replaceFirst(RegExp(r'^/storage/emulated/0/'), '')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: t.textDim),
                  ),
                  trailing: TextButton(onPressed: () => ref.read(scanProvider.notifier).setHidden(h, false), child: const Text('Show again')),
                ),
              ListTile(
                leading: Icon(Icons.visibility_off_outlined, color: t.textDim),
                title: const Text('Hide a folder'),
                subtitle: Text(
                  'Press and hold one of its songs in the library${Platform.isAndroid ? '' : ' (or right-click it)'}, like a WhatsApp voice note',
                  style: TextStyle(color: t.textDim),
                ),
              ),
              ListTile(
                leading: scanning
                    ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: t.accent))
                    : Icon(Icons.refresh_rounded, color: t.accent),
                title: Text(scanning ? 'Refreshing… ${scan.done}/${scan.total}' : 'Refresh library'),
                subtitle: Text('Picks up new downloads, removes deleted songs', style: TextStyle(color: t.textDim)),
                onTap: scanning ? null : () => ref.read(scanProvider.notifier).rescan(),
              ),
            ],
          ),
        ),

        if (Platform.isAndroid) ...[_Section(theme: t, title: 'Permissions'), const Card(child: _PermissionTiles())],

        if (onlineSupported) ...[_Section(theme: t, title: 'Online'), const Card(child: OnlineSettings())],
        _Section(theme: t, title: 'About'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wordmark(color: t.text, dot: t.accent, style: t.display(26), markSize: 22),
                const SizedBox(height: 10),
                Text(
                  'A player for your own music. No ads, no accounts, no tracking. It uses the internet only when you search, play or download a song online, which goes through YouTube Music.',
                  style: TextStyle(color: t.textDim, height: 1.45),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.theme, required this.title, this.trailing});
  final LumoraTheme theme;
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 26, 0, 8),
    child: Row(
      children: [
        Text(
          title.toUpperCase(),
          style: TextStyle(color: theme.textDim, letterSpacing: 2.2, fontSize: 11.5, fontWeight: FontWeight.w600),
        ),
        const Spacer(),
        ?trailing,
      ],
    ),
  );
}

/// Every theme as a small live swatch you can tap.
class _ThemeStrip extends ConsumerWidget {
  const _ThemeStrip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cur = ref.watch(themeProvider);
    final ctl = ref.read(themeProvider.notifier);
    return SizedBox(
      height: 116,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        itemCount: lumoraThemes.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (_, i) {
          final th = lumoraThemes[i];
          final on = th.id == ctl.baseId;
          return Tooltip(
            message: th.tagline,
            child: FocusTap(
              onTap: () => ctl.select(th),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: 104,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: th.bg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: on ? cur.accent : th.textDim.withValues(alpha: .25), width: on ? 2.5 : 1),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          for (final c in [th.accent, th.accent2, th.surfaceAlt])
                            Container(
                              margin: const EdgeInsets.only(right: 4),
                              width: 14,
                              height: 14,
                              decoration: BoxDecoration(
                                color: c,
                                shape: BoxShape.circle,
                                border: Border.all(color: th.text.withValues(alpha: .15)),
                              ),
                            ),
                        ],
                      ),
                      const Spacer(),
                      Text('Aa', style: th.display(22)),
                      const SizedBox(height: 2),
                      Text(
                        th.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: th.text, fontSize: 11.5, fontFamily: 'Plex', fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _FontPicker extends ConsumerWidget {
  const _FontPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final sel = ref.watch(fontChoiceProvider);
    return Column(
      children: [
        for (final f in fontChoices)
          ListTile(
            onTap: () => ref.read(fontChoiceProvider.notifier).set(f.id),
            leading: Icon(sel == f.id ? Icons.radio_button_checked : Icons.radio_button_unchecked, color: sel == f.id ? t.accent : t.textDim),
            title: Text(
              f.name,
              style: f.display == null ? null : t.withFonts(display: f.display, body: f.body).display(22),
            ),
            subtitle: Text(
              f.note,
              style: TextStyle(color: t.textDim, fontFamily: f.body),
            ),
          ),
      ],
    );
  }
}

class _TextSize extends ConsumerWidget {
  const _TextSize();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final v = ref.watch(textScaleProvider);
    const steps = [(0.9, 'Small'), (1.0, 'Default'), (1.12, 'Large'), (1.25, 'Huge')];
    return Padding(
      padding: const EdgeInsets.all(14),
      child: SegmentedButton<double>(
        showSelectedIcon: false,
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: t.accent,
          selectedForegroundColor: t.onAccent,
          foregroundColor: t.text,
          side: BorderSide(color: t.textDim.withValues(alpha: .35)),
          shape: RoundedRectangleBorder(borderRadius: t.borderRadius),
        ),
        segments: [for (final (s, l) in steps) ButtonSegment(value: s, label: Text(l))],
        selected: {steps.map((e) => e.$1).reduce((a, b) => (a - v).abs() < (b - v).abs() ? a : b)},
        onSelectionChanged: (s) => ref.read(textScaleProvider.notifier).set(s.first),
      ),
    );
  }
}

class _PermissionTiles extends StatefulWidget {
  const _PermissionTiles();

  @override
  State<_PermissionTiles> createState() => _PermissionTilesState();
}

class _PermissionTilesState extends State<_PermissionTiles> {
  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final (p, name, why) in [
        (Permission.audio, 'Music access', 'Needed to find songs on this device'),
        (Permission.notification, 'Notifications', 'Playback controls in the notification shade and lockscreen'),
      ])
        FutureBuilder(
          future: p.status,
          builder: (_, s) {
            final ok = s.data?.isGranted ?? false;
            return ListTile(
              title: Text(name),
              subtitle: Text(why),
              trailing: ok
                  ? const Icon(Icons.check_circle, color: Colors.green)
                  : TextButton(
                      onPressed: () async {
                        final r = await p.request();
                        if (r.isPermanentlyDenied) await openAppSettings();
                        setState(() {});
                      },
                      child: const Text('Allow'),
                    ),
            );
          },
        ),
    ],
  );
}

class _MotionTiles extends ConsumerWidget {
  const _MotionTiles();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final motion = ref.watch(motionProvider);
    return Column(
      children: [
        SwitchListTile(
          key: const ValueKey('motion-switch'),
          value: motion,
          onChanged: ref.read(motionProvider.notifier).set,
          title: const Text('Animations'),
          subtitle: const Text('Moving backgrounds, spinning record, transitions'),
        ),
        SwitchListTile(
          value: ref.watch(reactiveProvider),
          onChanged: motion ? ref.read(reactiveProvider.notifier).set : null,
          title: const Text('Move with the music'),
          subtitle: const Text("On themes made for it: Cassette '84, Pocket, Cyber, Terminal, Amber CRT, Retro '70s, Y2K Chrome, Eclipse"),
        ),
        SwitchListTile(
          value: ref.watch(spinProvider),
          onChanged: motion ? ref.read(spinProvider.notifier).set : null,
          title: const Text('Spinning record'),
          subtitle: const Text('The record turns while a song plays'),
        ),
      ],
    );
  }
}
