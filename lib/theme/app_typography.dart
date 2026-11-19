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

  /// Ordered monospace families for keys, passkeys, tokens and other values
  /// whose characters must be easy to tell apart (`O` vs `0`, `l` vs `1`, …).
  ///
  /// `fontFamily: 'monospace'` is only a recognised generic family on Android
  /// and the web. On iOS/macOS and Windows it is not a registered family name,
  /// so a `SelectableText` styled that way silently falls back to the default
  /// sans-serif — defeating the whole point of monospace for a secret. Pass
  /// this list as `TextStyle.fontFamilyFallback` and leave `fontFamily` null:
  /// Flutter then tries each family in order and uses the first one installed
  /// on the current platform, with no `dart:io` platform detection and no
  /// bundled font asset.
  static const List<String> monospaceFamilies = <String>[
    'monospace', // Android + web generic family.
    'Menlo', // iOS / macOS.
    'Consolas', // Windows.
    'Courier New', // Broad desktop/last-resort fixed-width family.
    'Courier',
  ];
}
