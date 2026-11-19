import 'package:flutter/material.dart';

import 'app_spacing.dart';
import 'app_typography.dart';

export 'app_motion.dart';
export 'app_spacing.dart';
export 'app_typography.dart';

const Color _seedColor = Colors.deepPurple;

/// The app's design system, defined once and shared by both themes.
///
/// Previously the light and dark `ThemeData` were duplicated inline in
/// `main.dart`; any change had to be made twice and there were no tokens for
/// spacing or status colours. Build UI from these tokens instead of hardcoded
/// colours, font sizes and paddings so light/dark correctness and accessibility
/// (contrast, text scaling, tap targets) become properties of the theme rather
/// than of every individual screen.
abstract final class AppTheme {
  /// Light theme — the former inline light theme, now sourced from tokens.
  static ThemeData get light => _build(Brightness.light);

  /// Dark theme — the former inline dark theme, now sourced from tokens.
  static ThemeData get dark => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: _seedColor,
      brightness: brightness,
    );
    final isDark = brightness == Brightness.dark;

    return ThemeData(
      colorScheme: colorScheme,
      useMaterial3: true,
      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
          side: BorderSide(
            color: _seedColor.withValues(alpha: isDark ? 0.15 : 0.08),
          ),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      appBarTheme: const AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 1,
      ),
      textTheme: AppTypography.textTheme,
      // Progress indicators inherit themed colours instead of falling back to
      // the default accent, and get a visible track in both themes.
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
        linearTrackColor: colorScheme.surfaceContainerHighest,
        circularTrackColor: colorScheme.surfaceContainerHighest,
      ),
      // A sensible themed fallback for screens that do not set an explicit
      // SnackBar colour. Screens with bespoke feedback can still override it.
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colorScheme.inverseSurface,
        contentTextStyle: AppTypography.textTheme.bodyMedium?.copyWith(
          color: colorScheme.onInverseSurface,
        ),
        closeIconColor: colorScheme.onInverseSurface,
      ),
    );
  }
}

/// Semantic status colours derived from the ambient [ColorScheme].
///
/// The app repeatedly uses bare `Colors.green/red/orange/grey` for status,
/// which ignores dark mode and often fails contrast. These roles map each
/// meaning onto a matching Material 3 container/foreground pair so every state
/// adapts to the active theme and keeps guaranteed contrast. Import via
/// `package:cognithor_frontend/theme/app_theme.dart` and use as
/// `Theme.of(context).colorScheme.success` (etc.).
extension AppStatusColors on ColorScheme {
  /// Positive state: connected, saved, passkey loaded, test succeeded.
  Color get success => tertiary;
  Color get onSuccess => onTertiary;
  Color get successContainer => tertiaryContainer;
  Color get onSuccessContainer => onTertiaryContainer;

  /// Attention / warning state (replaces the legacy amber banners).
  Color get warning => primary;
  Color get onWarning => onPrimary;
  Color get warningContainer => primaryContainer;
  Color get onWarningContainer => onPrimaryContainer;

  /// Negative / destructive state: disconnected, save failed, delete.
  Color get danger => error;
  Color get onDanger => onError;
  Color get dangerContainer => errorContainer;
  Color get onDangerContainer => onErrorContainer;

  /// Neutral informational state (replaces legacy `Colors.grey` metadata).
  Color get info => secondary;
  Color get onInfo => onSecondary;
  Color get infoContainer => secondaryContainer;
  Color get onInfoContainer => onSecondaryContainer;

  /// Low-emphasis metadata text that must stay legible on any surface.
  Color get muted => onSurfaceVariant;
}
