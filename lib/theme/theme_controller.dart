import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'lumora_theme.dart';
import 'themes.dart';

final prefsProvider = Provider<SharedPreferences>((_) => throw UnimplementedError('override in main'));

/// Font pairings the user can force over any theme.
class FontChoice {
  const FontChoice(this.id, this.name, this.note, {this.display, this.body});
  final String id, name, note;
  final String? display, body;
}

const fontChoices = <FontChoice>[
  FontChoice('theme', 'Theme default', 'Each theme picks its own type'),
  FontChoice('hifi', 'Hi-Fi', 'Archivo Wide + IBM Plex Sans', display: 'ArchivoWide', body: 'Plex'),
  FontChoice('editorial', 'Editorial', 'Young Serif + IBM Plex Sans', display: 'YoungSerif', body: 'Plex'),
  FontChoice('classic', 'Classic', 'Gloock + IBM Plex Sans', display: 'Gloock', body: 'Plex'),
  FontChoice('readable', 'Easy reading', 'Atkinson Hyperlegible, made for low vision', display: 'Atkinson', body: 'Atkinson'),
  FontChoice('mono', 'Monospace', 'IBM Plex Mono everywhere', display: 'PlexMono', body: 'PlexMono'),
  FontChoice('tech', 'Technical', 'Chakra Petch + IBM Plex Sans', display: 'ChakraPetch', body: 'Plex'),
];

final fontChoiceProvider = NotifierProvider<_PrefChoice, String>(() => _PrefChoice('font', 'theme'));
final textScaleProvider = NotifierProvider<_PrefDouble, double>(() => _PrefDouble('text_scale', 1));
final _baseThemeProvider = NotifierProvider<ThemeController, LumoraTheme>(ThemeController.new);

/// The theme in use: the chosen theme with the chosen font override applied.
final themeProvider = NotifierProvider<ThemeView, LumoraTheme>(ThemeView.new);

class ThemeView extends Notifier<LumoraTheme> {
  @override
  LumoraTheme build() {
    final base = ref.watch(_baseThemeProvider);
    final f = fontChoices.firstWhere((c) => c.id == ref.watch(fontChoiceProvider), orElse: () => fontChoices.first);
    return f.id == 'theme' ? base : base.withFonts(display: f.display, body: f.body);
  }

  void select(LumoraTheme t) => ref.read(_baseThemeProvider.notifier).select(t);
  String get baseId => ref.read(_baseThemeProvider).id;
}

class ThemeController extends Notifier<LumoraTheme> {
  static const _key = 'theme';

  @override
  LumoraTheme build() => themeById(ref.read(prefsProvider).getString(_key) ?? 'lumora');

  void select(LumoraTheme t) {
    state = t;
    ref.read(prefsProvider).setString(_key, t.id);
  }
}

class _PrefChoice extends Notifier<String> {
  _PrefChoice(this.key, this.fallback);
  final String key, fallback;

  @override
  String build() => ref.read(prefsProvider).getString(key) ?? fallback;

  void set(String v) {
    state = v;
    ref.read(prefsProvider).setString(key, v);
  }
}

class _PrefDouble extends Notifier<double> {
  _PrefDouble(this.key, this.fallback);
  final String key;
  final double fallback;

  @override
  double build() => ref.read(prefsProvider).getDouble(key) ?? fallback;

  void set(double v) {
    state = v;
    ref.read(prefsProvider).setDouble(key, v);
  }
}

class PrefBool extends Notifier<bool> {
  PrefBool(this.key, this.fallback);
  final String key;
  final bool fallback;

  @override
  bool build() => ref.read(prefsProvider).getBool(key) ?? fallback;

  void set(bool v) {
    state = v;
    ref.read(prefsProvider).setBool(key, v);
  }
}
