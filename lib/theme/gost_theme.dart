import 'package:flutter/material.dart';

class GostTheme {
  static const Color background = Color(0xFF090D12);
  static const Color surface = Color(0xFF111923);
  static const Color surfaceRaised = Color(0xFF17232D);
  static const Color accent = Color(0xFF8BE0BD);
  static const Color accentDeep = Color(0xFF285D4C);
  static const Color muted = Color(0xFF8998A6);
  static const Color line = Color(0xFF24313B);

  static ThemeData get dark {
    final scheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.dark,
      surface: surface,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      fontFamily: 'Roboto',
      appBarTheme: const AppBarTheme(
        backgroundColor: background,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        hintStyle: const TextStyle(color: muted),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
      ),
      dividerColor: line,
    );
  }
}
