import 'package:material_ui/material_ui.dart';
class GostTheme {
  static const Color background = Color(0xFF101319);
  static const Color surface = Color(0xFF191F28);
  static const Color accent = Color(0xFF7CDBB3);
  static const Color muted = Color(0xFF9AA6B5);
  static ThemeData get dark {
    final scheme = ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark, surface: surface);
    return ThemeData(
      useMaterial3: true, brightness: Brightness.dark, colorScheme: scheme,
      scaffoldBackgroundColor: background,
      appBarTheme: const AppBarTheme(backgroundColor: background, foregroundColor: Colors.white, centerTitle: false),
      cardTheme: const CardThemeData(color: surface, elevation: 0, shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(18)))),
      inputDecorationTheme: const InputDecorationTheme(
        filled: true, fillColor: surface, hintStyle: const TextStyle(color: muted),
        border: const OutlineInputBorder(borderRadius: const BorderRadius.all(Radius.circular(24)), borderSide: BorderSide.none),
      ),
    );
  }
}
