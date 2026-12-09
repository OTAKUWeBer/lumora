import 'package:flutter/material.dart';

import 'scenes.dart';

export 'scenes.dart' show Scene;

/// Surface texture drawn over the whole app.
enum SurfaceTexture { none, grain, paper, scanlines, pixels, halftone, brushed, wood }

/// What sits behind the content.
enum Backdrop { solid, glow, sunsetStripes, grid, cassetteStripes, spotlight }

enum ThemeFamily { signature, retro, nostalgia, cyber, calm }

extension ThemeFamilyLabel on ThemeFamily {
  String get label => switch (this) {
    ThemeFamily.signature => 'Signature',
    ThemeFamily.retro => 'Retro',
    ThemeFamily.nostalgia => 'Nostalgia',
    ThemeFamily.cyber => 'Cyber',
    ThemeFamily.calm => 'Calm',
  };
}

/// A full Lumora look: colours, type, shape, texture and backdrop.
@immutable
class LumoraTheme {
  const LumoraTheme({
    required this.id,
    required this.name,
    required this.tagline,
    required this.family,
    required this.brightness,
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.text,
    required this.textDim,
    required this.accent,
    required this.accent2,
    required this.onAccent,
    this.displayFont = 'ArchivoWide',
    this.bodyFont = 'Plex',
    this.radius = 14,
    this.borderWidth = 0,
    this.texture = SurfaceTexture.grain,
    this.backdrop = Backdrop.solid,
    this.uppercaseHeadings = false,
    this.headingSpacing = 0,
    this.displayScale = 1,
    this.scene = Scene.dust,
  });

  final String id;
  final String name;
  final String tagline;
  final ThemeFamily family;
  final Brightness brightness;
  final Color bg, surface, surfaceAlt, text, textDim, accent, accent2, onAccent;
  final String displayFont, bodyFont;
  final double radius, borderWidth;
  final SurfaceTexture texture;
  final Backdrop backdrop;
  final bool uppercaseHeadings;
  final double headingSpacing;

  /// Pixel / ornate display faces render large; scale them down.
  final double displayScale;

  /// The animated background.
  final Scene scene;

  /// Whether this theme's background and glow move with the beat. Only themes whose
  /// look is about sound or nightlife (meters, equalizers, neon, terminals, disco, a
  /// flaring corona) do; calm and organic themes keep their own steady motion,
  /// because pulsing petals, dust or water looks wrong.
  bool get beatSync => const {
    Scene.vuBars, // Cassette: VU meters
    Scene.pixelBars, // Pocket: 8-bit equalizer
    Scene.grid, // Synthwave grid
    Scene.asciiRain, // Terminal, Amber CRT
    Scene.sunburst, // '70s disco
    Scene.bubbles, // Y2K pop
    Scene.corona, // Eclipse
  }.contains(scene);

  bool get isDark => brightness == Brightness.dark;
  BorderRadius get borderRadius => BorderRadius.circular(radius);
  BorderSide get border => borderWidth > 0 ? BorderSide(color: textDim.withValues(alpha: .5), width: borderWidth) : BorderSide.none;

  String heading(String s) => uppercaseHeadings ? s.toUpperCase() : s;

  /// Wide grotesques set big; tone them down so headings stay calm.
  double get _faceScale => switch (displayFont) {
    'ArchivoWide' => .74,
    'Atkinson' || 'Plex' => .82,
    _ => 1,
  };

  TextStyle display(double size, {Color? color}) => TextStyle(
    fontFamily: displayFont,
    fontSize: size * displayScale * _faceScale,
    fontWeight: displayFont == 'ArchivoWide'
        ? FontWeight.w800
        : (displayFont == 'Plex' || displayFont == 'Atkinson' ? FontWeight.w600 : FontWeight.w400),
    color: color ?? text,
    letterSpacing: displayFont == 'ArchivoWide' ? -.3 + headingSpacing : headingSpacing,
    height: 1.12,
  );

  /// Times and counters.
  TextStyle mono(double size, {Color? color}) => TextStyle(
    fontFamily: bodyFont == 'PressStart2P' || bodyFont == 'CourierPrime' ? bodyFont : 'PlexMono',
    fontSize: bodyFont == 'PressStart2P' ? size * .6 : size,
    color: color ?? textDim,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  /// Same look with other fonts (Settings → Font).
  LumoraTheme withFonts({String? display, String? body}) => LumoraTheme(
    id: id,
    name: name,
    tagline: tagline,
    family: family,
    brightness: brightness,
    bg: bg,
    surface: surface,
    surfaceAlt: surfaceAlt,
    text: text,
    textDim: textDim,
    accent: accent,
    accent2: accent2,
    onAccent: onAccent,
    displayFont: display ?? displayFont,
    bodyFont: body ?? bodyFont,
    radius: radius,
    borderWidth: borderWidth,
    texture: texture,
    backdrop: backdrop,
    uppercaseHeadings: uppercaseHeadings,
    headingSpacing: headingSpacing,
    displayScale: display != null ? 1 : displayScale,
  );

  ThemeData toMaterial() {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: accent,
      onPrimary: onAccent,
      secondary: accent2,
      onSecondary: onAccent,
      error: const Color(0xFFD9481F),
      onError: Colors.white,
      surface: surface,
      onSurface: text,
      surfaceContainerHighest: surfaceAlt,
      onSurfaceVariant: textDim,
      outline: textDim,
    );
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      fontFamily: bodyFont,
      splashFactory: InkSparkle.splashFactory,
    );
    final shape = RoundedRectangleBorder(borderRadius: borderRadius, side: border);
    return base.copyWith(
      textTheme: base.textTheme.apply(bodyColor: text, displayColor: text),
      iconTheme: IconThemeData(color: text),
      cardTheme: CardThemeData(color: surface, shape: shape, elevation: 0, margin: EdgeInsets.zero),
      listTileTheme: ListTileThemeData(
        iconColor: textDim,
        textColor: text,
        shape: RoundedRectangleBorder(borderRadius: borderRadius),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: accent,
        inactiveTrackColor: textDim.withValues(alpha: .25),
        thumbColor: accent,
        overlayColor: accent.withValues(alpha: .12),
        trackHeight: 3,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: onAccent,
          shape: shape,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        hintStyle: TextStyle(color: textDim),
        border: OutlineInputBorder(borderRadius: borderRadius, borderSide: border),
        enabledBorder: OutlineInputBorder(borderRadius: borderRadius, borderSide: border),
        focusedBorder: OutlineInputBorder(
          borderRadius: borderRadius,
          borderSide: BorderSide(color: accent, width: 1.5),
        ),
      ),
      dividerTheme: DividerThemeData(color: textDim.withValues(alpha: .15), thickness: 1),
      tabBarTheme: TabBarThemeData(
        labelColor: text,
        unselectedLabelColor: textDim,
        indicatorColor: accent,
        dividerColor: Colors.transparent,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surfaceAlt,
        contentTextStyle: TextStyle(color: text),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
        },
      ),
    );
  }
}
