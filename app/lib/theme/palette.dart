import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../widgets/window_drag_area.dart';

/// Colors and typography for one visual theme.
class Palette {
  const Palette({
    required this.dark,
    required this.fontFamily,
    required this.bg,
    required this.surface,
    required this.card,
    required this.border,
    required this.accent,
    required this.accentSoft,
    required this.text,
    required this.textMuted,
    required this.bubbleMine,
    required this.bubbleOther,
    required this.danger,
    required this.onAccent,
    required this.glow,
    required this.scrim,
    required this.onScrim,
    this.backgroundGradient,
    this.blur = 0.0,
  });

  /// Neon terminal look: black/green, monospace font, glow and scan lines.
  static const hacker = Palette(
    dark: true,
    fontFamily: 'JetBrainsMono',
    bg: Color(0xFF050A06),
    surface: Color(0xFF0A130B),
    card: Color(0xFF0E1C10),
    border: Color(0xFF1F5A2A),
    accent: Color(0xFF00FF41),
    accentSoft: Color(0xFF39FF14),
    text: Color(0xFFB9FFC6),
    textMuted: Color(0xFF5FAF6B),
    bubbleMine: Color(0xFF0F3D18),
    bubbleOther: Color(0xFF0C1A0E),
    danger: Color(0xFFFF4D4D),
    onAccent: Color(0xFF002A0C),
    glow: Color(0x6600FF41),
    scrim: Color(0xCC000000),
    onScrim: Color(0xFFFFFFFF),
  );

  /// Light, professional look with blue accents.
  static const clean = Palette(
    dark: false,
    fontFamily: null,
    bg: Color(0xFFF3F5F9),
    surface: Color(0xFFFFFFFF),
    card: Color(0xFFFFFFFF),
    border: Color(0xFFE2E8F0),
    accent: Color(0xFF2563EB),
    accentSoft: Color(0xFF60A5FA),
    text: Color(0xFF0F172A),
    textMuted: Color(0xFF64748B),
    bubbleMine: Color(0xFFDBEAFE),
    bubbleOther: Color(0xFFFFFFFF),
    danger: Color(0xFFDC2626),
    onAccent: Color(0xFFFFFFFF),
    glow: Color(0x332563EB),
    scrim: Color(0x8A0F172A),
    onScrim: Color(0xFFFFFFFF),
  );

  final bool dark;
  final String? fontFamily;
  final Color bg;
  final Color surface;
  final Color card;
  final Color border;
  final Color accent;
  final Color accentSoft;
  final Color text;
  final Color textMuted;
  final Color bubbleMine;
  final Color bubbleOther;
  final Color danger;
  final Color onAccent;
  final Color glow;

  /// Dark overlay behind full-screen images, and the icon colour on it.
  final Color scrim;
  final Color onScrim;

  /// Screen background gradient (glass). Null means a plain [bg] colour.
  final List<Color>? backgroundGradient;

  /// Blur radius for frosted panels. 0 means no blur (solid panels).
  final double blur;

  /// Frosted glass: a soft gradient behind everything and blurred, translucent
  /// panels (real BackdropFilter). Text stays dark for contrast on the light glass.
  static const glass = Palette(
    dark: false,
    fontFamily: null,
    bg: Color(0xFFE6ECFB),
    surface: Color(0xD9FFFFFF),
    card: Color(0xB8FFFFFF),
    border: Color(0x99FFFFFF),
    accent: Color(0xFF4F46E5),
    accentSoft: Color(0xFF0EA5E9),
    text: Color(0xFF111827),
    textMuted: Color(0xFF4B5563),
    bubbleMine: Color(0xCCDDE4FF),
    bubbleOther: Color(0xB8FFFFFF),
    danger: Color(0xFFDC2626),
    onAccent: Color(0xFFFFFFFF),
    glow: Color(0x334F46E5),
    scrim: Color(0x8A111827),
    onScrim: Color(0xFFFFFFFF),
    backgroundGradient: [Color(0xFFB8C6FF), Color(0xFFE9D5FF), Color(0xFFBAE6FD), Color(0xFFFBCFE8)],
    blur: 16.0,
  );

  /// Soft and feminine: blush-pink accents with sky-blue companions on a
  /// powder background. Rounded, gentle shadows.
  static const bluePink = Palette(
    dark: false,
    fontFamily: null,
    bg: Color(0xFFFFF4F9),
    surface: Color(0xFFFFFFFF),
    card: Color(0xFFFFFBFD),
    border: Color(0xFFF8D3E6),
    accent: Color(0xFFDB5C9B),
    accentSoft: Color(0xFF7DD3FC),
    text: Color(0xFF4A1D3F),
    textMuted: Color(0xFF9A6B88),
    bubbleMine: Color(0xFFFDE2EF),
    bubbleOther: Color(0xFFFFFFFF),
    danger: Color(0xFFE11D48),
    onAccent: Color(0xFFFFFFFF),
    glow: Color(0x55DB5C9B),
    scrim: Color(0x8A4A1D3F),
    onScrim: Color(0xFFFFFFFF),
  );

  /// Ordinary dark theme: slate greys with a calm sky-blue accent.
  static const normalDark = Palette(
    dark: true,
    fontFamily: null,
    bg: Color(0xFF0F1115),
    surface: Color(0xFF171A21),
    card: Color(0xFF1E222B),
    border: Color(0xFF2E3440),
    accent: Color(0xFF60A5FA),
    accentSoft: Color(0xFF93C5FD),
    text: Color(0xFFE5E7EB),
    textMuted: Color(0xFF9CA3AF),
    bubbleMine: Color(0xFF1E3A5F),
    bubbleOther: Color(0xFF1E222B),
    danger: Color(0xFFF87171),
    onAccent: Color(0xFF0B1220),
    glow: Color(0x4460A5FA),
    scrim: Color(0xCC000000),
    onScrim: Color(0xFFFFFFFF),
  );

  /// Plain dark theme in black and white: no colour, high contrast.
  static const mono = Palette(
    dark: true,
    fontFamily: null,
    bg: Color(0xFF000000),
    surface: Color(0xFF121212),
    card: Color(0xFF1A1A1A),
    border: Color(0xFF3A3A3A),
    accent: Color(0xFFFFFFFF),
    accentSoft: Color(0xFFBDBDBD),
    text: Color(0xFFF5F5F5),
    textMuted: Color(0xFF9E9E9E),
    bubbleMine: Color(0xFF2C2C2C),
    bubbleOther: Color(0xFF161616),
    danger: Color(0xFFFF5252),
    onAccent: Color(0xFF000000),
    glow: Color(0x33FFFFFF),
    scrim: Color(0xD9000000),
    onScrim: Color(0xFFFFFFFF),
  );

  /// Light neon: cream paper with thin cyan and violet neon lines and a soft glow.
  /// Text is deep indigo for contrast; the neon colours are used for accents and glow only.
  static const neonLight = Palette(
    dark: false,
    fontFamily: null,
    bg: Color(0xFFFBF8F1),
    surface: Color(0xFFFFFDF8),
    card: Color(0xFFFFFFFF),
    border: Color(0xFFB9C4E6),
    accent: Color(0xFF0891B2),
    accentSoft: Color(0xFF7C3AED),
    text: Color(0xFF1A1033),
    textMuted: Color(0xFF5B5675),
    bubbleMine: Color(0xFFE3F6FB),
    bubbleOther: Color(0xFFF4EEFF),
    danger: Color(0xFFDC2626),
    onAccent: Color(0xFFFFFFFF),
    glow: Color(0x5522D3EE),
    scrim: Color(0x8A1A1033),
    onScrim: Color(0xFFFFFFFF),
  );

  static Palette of(String theme) {
    switch (theme) {
      case 'hacker':
        return hacker;
      case 'bluepink':
        return bluePink;
      case 'mono':
        return mono;
      case 'normaldark':
        return normalDark;
      case 'neonlight':
        return neonLight;
      case 'glass':
        return glass;
      default:
        return clean;
    }
  }

  /// Accent-to-sky gradient used for header lines and highlights.
  LinearGradient get gradient => LinearGradient(colors: [accent, accentSoft]);

  ThemeData toThemeData([String? fontOverride]) {
    final family = fontOverride ?? fontFamily;
    final scheme = ColorScheme(
      brightness: dark ? Brightness.dark : Brightness.light,
      primary: accent,
      onPrimary: onAccent,
      secondary: accentSoft,
      onSecondary: onAccent,
      error: danger,
      onError: Colors.white,
      surface: surface,
      onSurface: text,
    );
    final typography = Typography.material2021();
    final base = dark ? typography.white : typography.black;
    final textTheme = base.apply(
      fontFamily: family,
      // Persian glyphs are missing from most Latin fonts; Vazirmatn covers them.
      fontFamilyFallback: const ['Vazirmatn', 'Tahoma', 'Segoe UI', 'Arial'],
      bodyColor: text,
      displayColor: text,
    );
    final border12 = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      fontFamily: family,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: text,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(color: text, fontSize: 17, fontWeight: FontWeight.w600),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: card,
        labelStyle: TextStyle(color: textMuted),
        hintStyle: TextStyle(color: textMuted),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: accent, width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: onAccent,
          minimumSize: const Size(0, 48),
          shape: border12,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: accent,
          side: BorderSide(color: accent),
          minimumSize: const Size(0, 48),
          shape: border12,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surface,
        contentTextStyle: TextStyle(color: text),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

/// Translucent, blurred app bar background with a thin accent line.
/// Hacker: neon green edge with a soft glow. Clean: soft blue edge and shadow.
class GlassBar extends StatelessWidget {
  const GlassBar({super.key, required this.palette});

  final Palette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    // On Windows the header is the title bar: dragging it moves the window.
    return WindowDragArea(
      child: ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      // Tinted with the theme accent at the top, fading into the surface.
                      Color.alphaBlend(
                        p.accent.withValues(alpha: p.dark ? 0.16 : 0.12),
                        p.surface.withValues(alpha: p.dark ? 0.92 : 0.90),
                      ),
                      p.surface.withValues(alpha: p.dark ? 0.78 : 0.70),
                    ],
                  ),
                  boxShadow: p.dark
                      ? [BoxShadow(color: p.glow, blurRadius: 14)]
                      : [BoxShadow(color: p.glow.withValues(alpha: 0.12), blurRadius: 14, offset: const Offset(0, 4))],
                ),
              ),
            ),
            // Gradient edge: neon green on hacker, accent to sky blue on the others.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 2,
              child: DecoratedBox(decoration: BoxDecoration(gradient: p.gradient)),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

