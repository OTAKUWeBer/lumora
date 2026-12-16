import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/theme_controller.dart';
import '../widgets/brand.dart';
import 'controller.dart';
import 'online_results.dart';

/// The Online section: its own search, separate from the library's.
/// Tap a result to play it by streaming; the download button keeps it.
class OnlineScreen extends ConsumerStatefulWidget {
  const OnlineScreen({super.key});

  @override
  ConsumerState<OnlineScreen> createState() => _OnlineScreenState();
}

class _OnlineScreenState extends ConsumerState<OnlineScreen> {
  late final _c = TextEditingController(text: ref.read(onlineProvider).query);

  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    // Songs to show before anything is typed (kept for a day).
    Future.microtask(() => ref.read(onlineProvider.notifier).loadPicks());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(themeProvider);
    final s = ref.watch(onlineProvider);
    final c = ref.read(onlineProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 16, 4),
          child: Row(
            children: [
              Flexible(
                flex: 3,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(t.heading('Online'), style: t.display(40)),
                ),
              ),
              if (!Platform.isAndroid) ...[
                const SizedBox(width: 14),
                Flexible(
                  child: Text('play or download', style: t.mono(13), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: TextField(
              controller: _c,
              autofocus: !Platform.isAndroid, // on a phone that would pop the keyboard over the page
              onChanged: (v) {
                setState(() {});
                // Search as you type, once typing pauses.
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 550), () => c.search(v));
              },
              onSubmitted: (v) {
                _debounce?.cancel();
                c.search(v);
              },
              style: TextStyle(color: t.text, fontSize: 15),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
                hintText: 'Song and artist, or a Spotify / YouTube link',
                prefixIcon: Padding(
                  padding: const EdgeInsets.all(12),
                  child: MaskIcon('nav_search', size: 20, color: t.textDim),
                ),
                suffixIcon: s.searching
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    : _c.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        icon: Icon(Icons.close_rounded, color: t.textDim, size: 20),
                        onPressed: () {
                          _debounce?.cancel();
                          _c.clear();
                          c.search('');
                          setState(() {});
                        },
                      ),
              ),
            ),
          ),
        ),
        Expanded(child: OnlineResults(query: _c.text)),
      ],
    );
  }
}
