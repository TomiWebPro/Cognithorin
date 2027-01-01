import 'package:flutter/foundation.dart';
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
  /// Every role carries the Material 3 size **and** the app's weight/tracking
  /// tokens. Sizes must be explicit here: a `TextStyle` with a null `fontSize`
  /// does *not* inherit a size from `ThemeData.textTheme` (ThemeData uses the
  /// supplied `TextTheme` verbatim), so it falls through to the 14px
  /// `DefaultTextStyle` fallback. With size-less roles every heading, body and
  /// label in the app collapsed to the same 14px — the hierarchy was lost.
  /// Explicit sizes keep the scale distinct, and still honour the OS text-size
  /// setting: `Text` applies `MediaQuery.textScalerOf` to the resolved size at
  /// layout time. Values are the Material 3 type scale; only the weight and
  /// tracking carry this app's personality (heavier titles, zero-tracking body).
  static const TextTheme textTheme = TextTheme(
    // Titles — the app's emphasized headings (w600, progressively tighter
    // tracking as they grow).
    titleLarge: TextStyle(
      fontSize: 22,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.3,
    ),
    titleMedium: TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
    ),
    titleSmall: TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.1,
    ),
    // Body — running text and helper/metadata copy (regular weight, no
    // tracking). bodySmall is the most-used role in the app (helper text,
    // error text, metric values, slider hints).
    bodyLarge: TextStyle(fontSize: 16, letterSpacing: 0),
    bodyMedium: TextStyle(fontSize: 14, letterSpacing: 0),
    bodySmall: TextStyle(fontSize: 12, letterSpacing: 0),
    // Labels — medium-emphasis control text (w500). These label buttons/chips/
    // statuses and were previously null, so shared widgets such as AppChip,
    // InlineActionButton and StatusIndicator fell back to an unstyled default.
    labelLarge: TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.1,
    ),
    labelMedium: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.3,
    ),
    labelSmall: TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.3,
    ),
  );

  /// [theme] with the platform's own font named in every style.
  ///
  /// [ThemeData] fills in the platform font for text that reads the ambient
  /// text theme, but not for styles copied into a component theme (a dialog's
  /// title, a tooltip). Naming it keeps both the same.
  static TextTheme onPlatform(TextTheme theme) {
    final system = Typography.material2021(
      platform: defaultTargetPlatform,
    ).black;
    TextStyle? name(TextStyle? style, TextStyle? font) => style?.copyWith(
      fontFamily: font?.fontFamily,
      fontFamilyFallback: font?.fontFamilyFallback,
    );
    return theme.copyWith(
      titleLarge: name(theme.titleLarge, system.titleLarge),
      titleMedium: name(theme.titleMedium, system.titleMedium),
      titleSmall: name(theme.titleSmall, system.titleSmall),
      bodyLarge: name(theme.bodyLarge, system.bodyLarge),
      bodyMedium: name(theme.bodyMedium, system.bodyMedium),
      bodySmall: name(theme.bodySmall, system.bodySmall),
      labelLarge: name(theme.labelLarge, system.labelLarge),
      labelMedium: name(theme.labelMedium, system.labelMedium),
      labelSmall: name(theme.labelSmall, system.labelSmall),
    );
  }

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
