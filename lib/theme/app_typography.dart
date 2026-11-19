import 'package:flutter/material.dart';

/// Shared typography tokens.
///
/// This is the app's single text-scale definition and is consumed by
/// [AppTheme] as `ThemeData.textTheme`. Replace ad-hoc
/// `TextStyle(fontSize: 11/12/13/14)` literals on screens with these named
/// `textTheme` roles so type honours the theme and the OS text-scaling
/// accessibility setting instead of being pinned to a hardcoded pixel size.
abstract final class AppTypography {
  /// The shared text theme used by both the light and dark themes.
  static const TextTheme textTheme = TextTheme(
    titleLarge: TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.3),
    titleMedium: TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.2),
    titleSmall: TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.1),
    bodyLarge: TextStyle(letterSpacing: 0),
    bodyMedium: TextStyle(letterSpacing: 0),
    labelSmall: TextStyle(fontWeight: FontWeight.w500, letterSpacing: 0.3),
  );
}
