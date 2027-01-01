import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/player.dart';
import '../core/volume.dart';
import '../features/library/library_screen.dart';
import '../features/now_playing/mini_player.dart';
import '../features/now_playing/now_playing.dart';
import '../features/playlists/playlists_screen.dart';
import '../features/settings/settings_screen.dart';
import '../online/controller.dart';
import '../online/models.dart' show onlineSupported;
import '../online/online_screen.dart';
import '../theme/backdrop.dart';
import '../theme/lumora_theme.dart';
import '../theme/theme_controller.dart';
import '../widgets/brand.dart';
import '../core/device.dart';
import '../widgets/focus_tap.dart';

/// Online needs desktop-only tools, so phones don't get the section.
final _tabs = [
  ('Library', 'nav_library'),
  ('Playlists', 'nav_playlists'),
  if (onlineSupported) ('Online', 'nav_search'),
  ('Settings', 'nav_settings'),
];

/// Desktop: sidebar + content + docked player. Phone: content + docked player + bottom bar.
class Shell extends ConsumerStatefulWidget {
  const Shell({super.key});

  @override
  ConsumerState<Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<Shell> {
  int _index = 0;

  Widget _page(int i) => switch (_tabs[i].$1) {
    'Library' => const LibraryScreen(),
    'Playlists' => const PlaylistsScreen(),
    'Online' => const OnlineScreen(),
    _ => const SettingsScreen(),
  };

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(themeProvider);
    // "Search online instead" from the library: open Online and run the search.
    ref.listen(openOnlineProvider, (_, q) {
      if (q == null) return;
      ref.read(openOnlineProvider.notifier).state = null;
      final i = _tabs.indexWhere((x) => x.$1 == 'Online');
      if (i < 0) return;
      ref.read(onlineProvider.notifier).search(q);
      setState(() => _index = i);
    });
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final p = ref.read(playerProvider.notifier);

    final content = AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (c, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, .015), end: Offset.zero).animate(a),
          child: c,
        ),
      ),
      child: KeyedSubtree(key: ValueKey(_index), child: _page(_index)),
    );

    final body = wide
        ? Row(
            children: [
              _Sidebar(theme: t, index: _index, onSelect: (i) => setState(() => _index = i)),
              Expanded(
                child: Column(
                  children: [
                    Expanded(child: content),
                    const MiniPlayer(),
                  ],
                ),
              ),
            ],
          )
        : Column(
            children: [
              Expanded(child: SafeArea(bottom: false, child: content)),
              const MiniPlayer(),
            ],
          );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space, control: true): p.toggle,
        // The play, pause and skip keys on a TV remote or keyboard.
        const SingleActivator(LogicalKeyboardKey.mediaPlayPause): p.toggle,
        const SingleActivator(LogicalKeyboardKey.mediaPlay): () {
          if (!ref.read(playerProvider).playing) p.toggle();
        },
        const SingleActivator(LogicalKeyboardKey.mediaPause): () {
          if (ref.read(playerProvider).playing) p.toggle();
        },
        const SingleActivator(LogicalKeyboardKey.mediaTrackNext): p.next,
        const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious): p.previous,
        const SingleActivator(LogicalKeyboardKey.mediaFastForward): () => p.seekBy(const Duration(seconds: 10)),
        const SingleActivator(LogicalKeyboardKey.mediaRewind): () => p.seekBy(const Duration(seconds: -10)),
        const SingleActivator(LogicalKeyboardKey.arrowRight, control: true): p.next,
        const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true): p.previous,
        const SingleActivator(LogicalKeyboardKey.arrowUp, control: true): () => ref.read(volumeProvider.notifier).nudge(.05),
        const SingleActivator(LogicalKeyboardKey.arrowDown, control: true): () => ref.read(volumeProvider.notifier).nudge(-.05),
        const SingleActivator(LogicalKeyboardKey.keyM, control: true): () => ref.read(volumeProvider.notifier).toggleMute(),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
          setState(() => _index = 0);
          WidgetsBinding.instance.addPostFrameCallback((_) => librarySearchFocus.requestFocus());
        },
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () {
          if (ref.read(playerProvider).current != null) Navigator.of(context).push(NowPlayingScreen.route());
        },
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: ThemedBackdrop(theme: t, child: body),
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                backgroundColor: t.surface,
                indicatorColor: t.accent.withValues(alpha: .18),
                height: 66,
                labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
                selectedIndex: _index,
                onDestinationSelected: (i) => setState(() => _index = i),
                destinations: [
                  for (final (label, icon) in _tabs)
                    NavigationDestination(
                      icon: MaskIcon(icon, color: t.textDim),
                      selectedIcon: MaskIcon(icon, color: t.accent),
                      label: t.heading(label),
                    ),
                ],
              ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.theme, required this.index, required this.onSelect});
  final LumoraTheme theme;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = theme;
    return Container(
      width: 232,
      decoration: BoxDecoration(
        color: t.surface.withValues(alpha: .85),
        border: Border(right: BorderSide(color: t.textDim.withValues(alpha: .12))),
      ),
      padding: const EdgeInsets.fromLTRB(14, 26, 14, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 10, bottom: 30),
            child: Wordmark(color: t.text, dot: t.accent, style: t.display(30)),
          ),
          for (final (i, (label, icon)) in _tabs.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: _NavItem(theme: t, label: label, icon: icon, selected: i == index, onTap: () => onSelect(i)),
            ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.only(left: 10),
            child: Text('Your music · no ads · no account', style: TextStyle(color: t.textDim.withValues(alpha: .7), fontSize: 11.5)),
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatefulWidget {
  const _NavItem({required this.theme, required this.label, required this.icon, required this.selected, required this.onTap});
  final LumoraTheme theme;
  final String label, icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.theme;
    final on = widget.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: FocusTap(
        onTap: widget.onTap,
        // On a TV the remote starts on the open section.
        autofocus: Device.tv && widget.selected,
        radius: t.radius * .7,
        color: t.accent,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: on ? t.accent.withValues(alpha: .14) : (_hover ? t.text.withValues(alpha: .05) : Colors.transparent),
            borderRadius: BorderRadius.circular(t.radius * .7),
          ),
          child: Row(
            children: [
              MaskIcon(widget.icon, size: 21, color: on ? t.accent : t.textDim),
              const SizedBox(width: 14),
              Text(
                t.heading(widget.label),
                style: TextStyle(
                  color: on ? t.text : t.textDim,
                  fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                  fontSize: t.bodyFont == 'PressStart2P' ? 10 : 15,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
