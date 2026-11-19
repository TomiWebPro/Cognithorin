import 'package:flutter/material.dart';

/// Shared typography tokens.
///
/// This is the app's single text-scale definition and is consumed by
/// [AppTheme] as `ThemeData.textTheme`. Replace ad-hoc
/// `TextStyle(fontSize: 11/12/13/14)` literals on screens with these named
/// `textTheme` roles so type honours the theme and the OS text-scaling
/// accessibility setting instead of being pinned to a hardcoded pixel size.
///
/// Every role referenced anywhere in the app has a token here. A `TextTheme`
/// passes unspecified roles through as null, so an undefined role silently
/// loses its weight/tracking token (e.g. `textTheme.bodySmall?.copyWith(...)`
/// never applies the token at all). Keep this scale complete: when a screen
/// adopts a new role, add it here first.
abstract final class AppTypography {
  /// The shared text theme used by both the light and dark themes.
  ///
  /// As with the other roles, these carry only weight and tracking — no raw
  /// `fontSize` — so effective sizes inherit from the ambient theme and scale
  /// with the OS text-size setting. The values follow the Material 3 scale,
  /// with the app's slightly heavier titles (`w600`) and zero-tracking body
  /// style applied consistently across the neighbouring roles.
  static const TextTheme textTheme = TextTheme(
    // Titles — the app's emphasized headings (w600, progressively tighter
    // tracking as they grow).
    titleLarge: TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.3),
    titleMedium: TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.2),
    titleSmall: TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.1),
    // Body — running text and helper/metadata copy (regular weight, no
    // tracking). bodySmall is the most-used role in the app (helper text,
    // error text, metric values, slider hints); leaving it null meant every
    // `?.copyWith(...)` call silently dropped its token.
    bodyLarge: TextStyle(letterSpacing: 0),
    bodyMedium: TextStyle(letterSpacing: 0),
    bodySmall: TextStyle(letterSpacing: 0),
    // Labels — medium-emphasis, all-caps-adjacent control text (w500). These
    // label buttons/chips/statuses and were previously null, so shared widgets
    // such as AppChip, InlineActionButton and StatusIndicator fell back to an
    // unstyled default instead of the token.
    labelLarge: TextStyle(fontWeight: FontWeight.w500, letterSpacing: 0.1),
    labelMedium: TextStyle(fontWeight: FontWeight.w500, letterSpacing: 0.3),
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
