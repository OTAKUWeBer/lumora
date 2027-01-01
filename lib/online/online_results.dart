import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/player.dart';
import '../theme/lumora_theme.dart';
import '../theme/theme_controller.dart';
import '../widgets/art.dart';
import '../widgets/live_bars.dart';
import 'controller.dart';
import 'models.dart';

bool looksLikeLink(String text) => text.trim().startsWith('https://');

/// The results list of the Online section: songs from YouTube Music. Tap a song to play it by
/// streaming; the download button saves it into the library. Nothing here runs until
/// the user asks for it.
class OnlineResults extends ConsumerWidget {
  const OnlineResults({super.key, required this.query});

  /// What is typed in the search box right now.
  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(themeProvider);
    final s = ref.watch(onlineProvider);
    final c = ref.read(onlineProvider.notifier);
    final ready = s.tools?.ready ?? false;
    final current = s.query.toLowerCase() == query.trim().toLowerCase();
    final link = looksLikeLink(query);
    final pending = s.results.where((r) => s.jobs[r.url] == null || s.jobs[r.url]!.state == JobState.failed).length;
    final active = s.jobs.values.where((j) => j.state == JobState.queued || j.state == JobState.working).length;
    final cancelAll = active > 1
        ? TextButton.icon(onPressed: c.cancelAll, icon: const Icon(Icons.close_rounded, size: 18), label: const Text('Cancel all'))
        : null;

    // The line above the list. Always the same height, so a button showing up in it
    // (Cancel all) never moves the rows under a finger about to tap one.
    Widget header(String label, {Widget? trailing}) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 16, 0),
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: t.textDim, fontSize: 12.5),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );

    Widget message(String text, {Widget? action}) => Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: t.textDim, fontSize: 15, height: 1.5),
            ),
            if (action != null) ...[const SizedBox(height: 16), action],
          ],
        ),
      ),
    );

    final picking = query.trim().isEmpty && s.picks.isNotEmpty;
    final Widget body;
    if (Platform.isAndroid && !ready) {
      body = const SizedBox.shrink();
    } else if (picking) {
      body = ListView.builder(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
        itemExtent: 68,
        itemCount: s.picks.length,
        itemBuilder: (_, i) => _Row(theme: t, track: s.picks[i], state: s, ready: ready, from: s.picks),
      );
    } else if (query.trim().isEmpty) {
      body = s.loadingPicks
          ? message('Finding some songs for you…')
          : message('Type a song and artist, or paste a Spotify or YouTube link, then press Enter.');
    } else if (s.searching) {
      body = message('Searching online…');
    } else if (!current) {
      // Typing: the search starts by itself a moment after the last key.
      body = message('Searching online…');
    } else if (s.error.isNotEmpty) {
      body = message(
        s.error,
        action: OutlinedButton(onPressed: () => c.search(query), child: const Text('Try again')),
      );
    } else {
      body = ListView.builder(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
        itemExtent: 68,
        itemCount: s.results.length,
        itemBuilder: (_, i) => _Row(theme: t, track: s.results[i], state: s, ready: ready, from: s.results),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (s.tools != null && !ready)
          _ToolsCard(
            theme: t,
            state: s,
            onInstall: ({bool update = false}) async {
              await c.install(update: update);
              // Carry on with what was typed while it was off.
              if (query.trim().isNotEmpty) c.search(query);
              c.loadPicks();
            },
          ),
        if (picking && (ready || !Platform.isAndroid)) header(s.picksTitle.isEmpty ? 'Some songs to start with' : s.picksTitle, trailing: cancelAll),
        if (current && s.results.isNotEmpty && !s.searching && (ready || !Platform.isAndroid))
          header(
            Platform.isAndroid ? 'From YouTube Music · tap to play' : 'From YouTube Music · tap to play by streaming · download to keep',
            trailing:
                cancelAll ??
                // Only for a pasted album or playlist: a normal search returns versions
                // of the same song, which nobody wants all of.
                (link && s.results.length > 1 && pending > 0
                    ? TextButton.icon(
                        onPressed: c.downloadAll,
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: Text('Download these $pending'),
                      )
                    : null),
          ),
        Expanded(child: body),
      ],
    );
  }
}

class _ToolsCard extends StatelessWidget {
  const _ToolsCard({required this.theme, required this.state, required this.onInstall});
  final LumoraTheme theme;
  final OnlineState state;
  final Future<void> Function({bool update}) onInstall;

  @override
  Widget build(BuildContext context) {
    final t = theme;
    final busy = state.installing.isNotEmpty;
    final missing = [if (!(state.tools?.ytDlp ?? false)) 'yt-dlp', if (!(state.tools?.ffmpeg ?? false)) 'ffmpeg'].join(' and ');
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 6, 20, 6),
      padding: const EdgeInsets.all(16),
      constraints: const BoxConstraints(maxWidth: 640),
      decoration: BoxDecoration(
        color: t.surfaceAlt,
        borderRadius: t.borderRadius,
        border: Border.all(color: t.accent.withValues(alpha: .35)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  Platform.isAndroid ? 'Turn on online mode' : 'One-time setup',
                  style: TextStyle(color: t.text, fontWeight: FontWeight.w600, fontSize: 15),
                ),
                const SizedBox(height: 4),
                Text(
                  busy
                      ? state.installing
                      : state.installError.isNotEmpty
                      ? state.installError
                      : Platform.isAndroid
                      ? 'Search, play and download songs through YouTube Music. Nothing goes online until you turn this on. Setup takes a few seconds.'
                      : 'Playing and downloading online songs needs $missing. Lumora can fetch the official builds (about 100 MB), check them against their published checksums, and keep them in its own folder.',
                  style: TextStyle(color: state.installError.isNotEmpty && !busy ? t.accent : t.textDim, fontSize: 13, height: 1.4),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          busy
              ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
              : FilledButton(
                  onPressed: () => onInstall(),
                  child: Text(
                    state.installError.isNotEmpty
                        ? 'Try again'
                        : Platform.isAndroid
                        ? 'Turn on'
                        : 'Install',
                  ),
                ),
        ],
      ),
    );
  }
}

class _Row extends ConsumerWidget {
  const _Row({required this.theme, required this.track, required this.state, required this.ready, required this.from});
  final LumoraTheme theme;
  final OnlineTrack track;
  final OnlineState state;
  final bool ready;

  /// The list this row is in: the songs after it play next.
  final List<OnlineTrack> from;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = theme;
    final c = ref.read(onlineProvider.notifier);
    final j = state.jobs[track.url];
    final loading = state.loading == track.url;
    final playError = state.playErrors[track.url];
    final now = ref.watch(playerProvider.select((s) => (s.current?.path, s.playing)));
    final isCurrent = now.$1 != null && onlineFor(now.$1!)?.url == track.url;
    final problem = j?.state == JobState.failed ? j!.error : playError;
    final sub = [track.artist, if (track.album.isNotEmpty) track.album].where((x) => x.isNotEmpty).join(' · ');

    Future<void> play() async {
      // A finished download plays from the library; anything else streams.
      if (j?.state == JobState.done && j!.path != null) {
        final row = await c.trackFor(j.path!);
        if (row != null) {
          return ref.read(playerProvider.notifier).playQueue([row]);
        }
      }
      if (isCurrent) return ref.read(playerProvider.notifier).toggle();
      await c.play(track, from: from);
    }

    final Widget action = switch (j?.state) {
      null || JobState.failed => IconButton(
        tooltip: !ready
            ? 'Finish the one-time setup first'
            : j == null
            ? 'Download to your library'
            : 'Try the download again',
        icon: Icon(j == null ? Icons.download_rounded : Icons.refresh_rounded, color: t.textDim),
        onPressed: () => c.download(track),
      ),
      JobState.queued => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Queued', style: TextStyle(color: t.textDim, fontSize: 12.5)),
          IconButton(
            tooltip: 'Take it out of the queue',
            icon: Icon(Icons.close_rounded, color: t.textDim, size: 20),
            onPressed: () => c.cancel(track),
          ),
        ],
      ),
      JobState.working => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(j!.stage, style: TextStyle(color: t.textDim, fontSize: 12.5)),
          IconButton(
            tooltip: 'Cancel the download',
            onPressed: () => c.cancel(track),
            icon: SizedBox.square(
              dimension: 26,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  const SizedBox.expand(child: CircularProgressIndicator(strokeWidth: 2)),
                  Icon(Icons.close_rounded, color: t.textDim, size: 15),
                ],
              ),
            ),
          ),
        ],
      ),
      JobState.done => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Tooltip(
          message: 'In your library',
          child: Icon(Icons.check_circle_rounded, color: t.accent, size: 20),
        ),
      ),
    };

    // Press and hold (or right-click): add it without stopping the song that plays.
    Future<void> menu() async {
      final choice = await showModalBottomSheet<String>(
        context: context,
        backgroundColor: t.surface,
        builder: (sheet) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
                subtitle: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              ListTile(leading: const Icon(Icons.play_arrow_rounded), title: const Text('Play now'), onTap: () => Navigator.pop(sheet, 'play')),
              ListTile(leading: const Icon(Icons.playlist_play_rounded), title: const Text('Play next'), onTap: () => Navigator.pop(sheet, 'next')),
              ListTile(leading: const Icon(Icons.queue_music_rounded), title: const Text('Add to queue'), onTap: () => Navigator.pop(sheet, 'queue')),
              if (j == null && ready)
                ListTile(leading: const Icon(Icons.download_rounded), title: const Text('Download to your library'), onTap: () => Navigator.pop(sheet, 'download')),
            ],
          ),
        ),
      );
      if (choice == null || !context.mounted) return;
      final say = ScaffoldMessenger.maybeOf(context);
      void tell(String text) => say
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
      switch (choice) {
        case 'play':
          await play();
        case 'download':
          c.download(track);
        case 'next' || 'queue':
          final playing = ref.read(playerProvider).current != null;
          if (playing) tell(choice == 'next' ? 'Getting it ready to play next' : 'Adding it to the queue');
          try {
            await c.enqueue(track, next: choice == 'next');
            if (playing) tell(choice == 'next' ? 'Plays next' : 'Added to the queue');
          } catch (_) {
            tell('Could not add it. See the message under the song.');
          }
      }
    }

    return InkWell(
      borderRadius: BorderRadius.circular(t.radius * .7),
      onTap: play,
      onLongPress: menu,
      onSecondaryTap: menu,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(t.radius * .6),
              child: SizedBox.square(
                dimension: 48,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    track.cover.isEmpty
                        ? const Artwork(path: null, size: 48, radius: 0)
                        : Image.network(
                            track.cover,
                            fit: BoxFit.cover,
                            cacheWidth: 144,
                            errorBuilder: (_, _, _) => const Artwork(path: null, size: 48, radius: 0),
                          ),
                    if (loading || isCurrent)
                      ColoredBox(
                        color: Colors.black.withValues(alpha: .55),
                        child: Center(
                          child: loading
                              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                              : LiveBars(color: t.accent, playing: now.$2, size: 16),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: isCurrent ? t.accent : t.text, fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    problem ?? (loading ? (state.installing.isNotEmpty ? 'First-time setup: ${state.installing}' : 'Getting ready to play…') : sub),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: problem != null ? t.accent : t.textDim, fontSize: 12.5),
                  ),
                ],
              ),
            ),
            if (track.duration > 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(fmt(Duration(seconds: track.duration.round())), style: t.mono(12)),
              ),
            action,
          ],
        ),
      ),
    );
  }
}

/// Settings → Online: where downloads go, and the tools that do the work.
class OnlineSettings extends ConsumerWidget {
  const OnlineSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(onlineProvider);
    final c = ref.read(onlineProvider.notifier);
    final tools = s.tools;
    final busy = s.installing.isNotEmpty;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.folder_outlined),
          title: const Text('Download folder'),
          subtitle: Text(c.downloadDir),
          trailing: TextButton(
            onPressed: () async {
              // ignore: deprecated_member_use
              final dir = await FilePicker.getDirectoryPath(dialogTitle: 'Where to save downloads');
              if (dir != null) await c.setDownloadDir(dir);
            },
            child: const Text('Change'),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.build_outlined),
          title: Text(Platform.isAndroid ? 'Online engine (yt-dlp)' : 'yt-dlp and ffmpeg'),
          subtitle: Text(
            busy
                ? s.installing
                : s.installError.isNotEmpty
                ? s.installError
                : tools == null
                ? 'Checking…'
                : tools.ready
                ? 'Installed. These play and download online songs. If online songs stop working, update yt-dlp.'
                : Platform.isAndroid
                ? 'Off. Turn it on to search, play and download songs online.'
                : 'Not installed. Needed to play and download online songs.',
          ),
          trailing: busy
              ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
              : TextButton(
                  onPressed: () => c.install(update: tools?.ready ?? false),
                  child: Text(
                    tools?.ready ?? false
                        ? 'Update'
                        : Platform.isAndroid
                        ? 'Turn on'
                        : 'Install',
                  ),
                ),
        ),
        _QualityTile(
          icon: Icons.graphic_eq_rounded,
          title: Platform.isAndroid ? 'Sound quality on Wi-Fi' : 'Sound quality',
          value: c.quality,
          onChanged: (q) => c.setQuality(q),
        ),
        if (Platform.isAndroid)
          _QualityTile(
            icon: Icons.signal_cellular_alt_rounded,
            title: 'Sound quality on mobile data',
            value: c.mobileQuality,
            onChanged: (q) => c.setQuality(q, mobile: true),
          ),
        // Rebuilt with the state, so the size is fresh after a song is kept or cleared.
        FutureBuilder<int>(
          future: c.keptSize(),
          builder: (context, size) {
            final mb = ((size.data ?? 0) / (1024 * 1024)).round();
            return SwitchListTile(
              secondary: const Icon(Icons.offline_pin_outlined),
              title: const Text('Keep songs you play'),
              subtitle: Text(
                'Songs that played through stay on this device (up to 500 MB, oldest go first), '
                'so playing them again starts at once and works with no internet.'
                '${size.hasData ? (mb > 0 ? ' $mb MB used.' : ' Nothing kept yet.') : ''}',
              ),
              value: c.keepSongs,
              onChanged: c.setKeepSongs,
            );
          },
        ),
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton(onPressed: c.clearKept, child: const Text('Clear kept songs')),
          ),
        ),
      ],
    );
  }
}

class _QualityTile extends StatelessWidget {
  const _QualityTile({required this.icon, required this.title, required this.value, required this.onChanged});
  final IconData icon;
  final String title;
  final StreamQuality value;
  final ValueChanged<StreamQuality> onChanged;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(value.about),
    trailing: DropdownButton<StreamQuality>(
      value: value,
      underline: const SizedBox.shrink(),
      onChanged: (q) {
        if (q != null) onChanged(q);
      },
      items: [for (final q in StreamQuality.values) DropdownMenuItem(value: q, child: Text(q.label))],
    ),
  );
}
