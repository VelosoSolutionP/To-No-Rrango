import 'package:material_ui/material_ui.dart';

const brandColor = Color(0xFF361240);
const accentColor = Color(0xFF8B5CF6);

/// Store colors come as "#RRGGBB"; anything else falls back to ours.
Color colorFrom(String? hex, [Color fallback = brandColor]) {
  final value = hex == null || hex.length != 7 ? null : int.tryParse(hex.substring(1), radix: 16);
  return value == null ? fallback : Color(0xFF000000 | value);
}

/// Light, large buttons and short texts: made to be understood at a glance.
ThemeData appTheme([Color seed = brandColor]) {
  final scheme = ColorScheme.fromSeed(seedColor: seed);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: shape),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: shape),
    ),
    inputDecorationTheme: InputDecorationTheme(border: OutlineInputBorder(borderRadius: BorderRadius.circular(14))),
    cardTheme: CardThemeData(margin: const EdgeInsets.symmetric(vertical: 6), shape: shape, clipBehavior: Clip.antiAlias),
  );
}
