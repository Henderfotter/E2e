import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gost/theme/gost_theme.dart';

void main() {
  test('Gost uses the intended dark theme and emerald accent', () {
    final theme = GostTheme.dark;

    expect(theme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, GostTheme.background);
    expect(theme.colorScheme.brightness, Brightness.dark);
    expect(GostTheme.accent, const Color(0xFF8BE0BD));
  });
}
