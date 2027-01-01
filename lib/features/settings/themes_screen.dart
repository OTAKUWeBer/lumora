import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/backdrop.dart';
import '../../theme/lumora_theme.dart';
import '../../theme/theme_controller.dart';
import '../../theme/themes.dart';
import '../../widgets/brand.dart';
import '../../widgets/focus_tap.dart';

/// Every theme as a live miniature of the player, grouped by mood.
class ThemesScreen extends ConsumerWidget {
  const ThemesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(themeProvider);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: current.text,
        title: Text(current.heading('Themes'), style: current.display(24)),
      ),
      body: CustomScrollView(
        slivers: [
          for (final fam in ThemeFamily.values) ...[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 10),
              sliver: SliverToBoxAdapter(
                child: Text(
                  fam.label.toUpperCase(),
                  style: TextStyle(color: current.textDim, letterSpacing: 2.5, fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 260,
                  mainAxisSpacing: 16,
                  crossAxisSpacing: 16,
                  childAspectRatio: .78,
                ),
                delegate: SliverChildListDelegate([
                  for (final (i, th) in lumoraThemes.where((x) => x.family == fam).indexed)
                    _ThemeCard(
                      theme: th,
                      selected: th.id == current.id,
                      onTap: () => ref.read(themeProvider.notifier).select(th),
                    ).animate().fadeIn(delay: (40 * i).ms, duration: 300.ms).slideY(begin: .1, curve: Curves.easeOutCubic),
                ]),
              ),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 40)),
        ],
      ),
    );
  }
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({required this.theme, required this.selected, required this.onTap});
  final LumoraTheme theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = theme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: FocusTap(
        onTap: onTap,
        radius: t.radius + 4,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(t.radius + 4),
            border: Border.all(color: selected ? t.accent : Colors.transparent, width: 2.5),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(t.radius),
            child: ThemedBackdrop(
              theme: t,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        LumoraMark(size: 18, color: t.text, dot: t.accent),
                        const Spacer(),
                        if (selected) Icon(Icons.check_circle, color: t.accent, size: 18),
                      ],
                    ),
                    // miniature record: takes whatever room the text leaves, so a large
                    // text size never overflows the card
                    Expanded(
                      child: LayoutBuilder(
                        builder: (_, c) {
                          final d = (c.maxHeight - 8).clamp(0.0, 64.0);
                          return Center(
                            child: Container(
                              width: d,
                              height: d,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFF0B0A09),
                                border: Border.all(color: t.textDim.withValues(alpha: .3)),
                              ),
                              child: Center(
                                child: Container(
                                  width: d * .375,
                                  height: d * .375,
                                  decoration: BoxDecoration(shape: BoxShape.circle, color: t.accent2),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    Text(t.heading(t.name), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.display(20)),
                    const SizedBox(height: 4),
                    Text(
                      t.tagline,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: t.bodyFont,
                        color: t.textDim,
                        fontSize: t.bodyFont == 'PressStart2P' ? 7 : 11.5,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              value: .4,
                              minHeight: 3,
                              color: t.accent,
                              backgroundColor: t.textDim.withValues(alpha: .2),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(color: t.accent, borderRadius: BorderRadius.circular(t.radius == 0 ? 0 : 13)),
                          child: Icon(Icons.play_arrow_rounded, size: 18, color: t.onAccent),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
