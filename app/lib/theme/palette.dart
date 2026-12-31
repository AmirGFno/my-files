import 'package:flutter/material.dart';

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

  static Palette of(String theme) => theme == 'hacker' ? hacker : clean;

  ThemeData toThemeData() {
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
      fontFamily: fontFamily,
      // Persian glyphs are missing from JetBrains Mono; fall back to system fonts.
      fontFamilyFallback: const ['Tahoma', 'Segoe UI', 'Arial'],
      bodyColor: text,
      displayColor: text,
    );
    final border12 = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      fontFamily: fontFamily,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: surface,
        foregroundColor: text,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        surfaceTintColor: Colors.transparent,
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
