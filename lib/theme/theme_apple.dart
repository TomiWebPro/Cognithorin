import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import 'app_look.dart';
import 'app_theme.dart';
import 'look_tag.dart';

/// The "Apple Default" look: how the app would sit on a phone
/// that ships with it.
///
/// Grey page, white groups with no outline, one blue for everything you can
/// press and green only for "on". It names no font on purpose: the platform's
/// own one is used, which is San Francisco on Apple devices.
///
/// The blues, greens and reds are the system's increased-contrast variants;
/// the standard ones miss 4.5:1 for small text.
abstract final class ThemeApple {
  static const Color buttonBlue = Color(0xFF0071E3);
  static const Color switchOn = Color(0xFF34C759);

  static const ColorScheme _light = ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF0066CC),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFE1EEFC),
    onPrimaryContainer: Color(0xFF004A94),
    secondary: Color(0xFF55555A),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFE9E9EE),
    onSecondaryContainer: Color(0xFF1D1D1F),
    tertiary: Color(0xFF1B7533),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFDFF4E4),
    onTertiaryContainer: Color(0xFF0F5223),
    error: Color(0xFFC90014),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFFE5E3),
    onErrorContainer: Color(0xFF9B0010),
    surface: Color(0xFFF2F2F7),
    onSurface: Color(0xFF1D1D1F),
    onSurfaceVariant: Color(0xFF636368),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFFFFFFF),
    surfaceContainer: Color(0xFFFFFFFF),
    surfaceContainerHigh: Color(0xFFFFFFFF),
    surfaceContainerHighest: Color(0xFFE9E9EE),
    outline: Color(0xFF8A8A90),
    outlineVariant: Color(0xFFD9D9DE),
    inverseSurface: Color(0xFF2C2C2E),
    onInverseSurface: Color(0xFFF5F5F7),
    inversePrimary: Color(0xFF6CB4FF),
    shadow: Color(0xFF000000),
    scrim: Color(0xFF000000),
    surfaceTint: Colors.transparent,
  );

  static const ColorScheme _dark = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFF4DA3FF),
    onPrimary: Color(0xFF001A33),
    primaryContainer: Color(0xFF0B2F52),
    onPrimaryContainer: Color(0xFFB8DAFF),
    secondary: Color(0xFFC7C7CC),
    onSecondary: Color(0xFF1C1C1E),
    secondaryContainer: Color(0xFF333336),
    onSecondaryContainer: Color(0xFFF5F5F7),
    tertiary: Color(0xFF30D158),
    onTertiary: Color(0xFF00210B),
    tertiaryContainer: Color(0xFF12381D),
    onTertiaryContainer: Color(0xFFA6F0B8),
    error: Color(0xFFFF7B72),
    onError: Color(0xFF3A0004),
    errorContainer: Color(0xFF4D1613),
    onErrorContainer: Color(0xFFFFC9C5),
    surface: Color(0xFF000000),
    onSurface: Color(0xFFF5F5F7),
    onSurfaceVariant: Color(0xFFAEAEB2),
    surfaceContainerLowest: Color(0xFF000000),
    surfaceContainerLow: Color(0xFF1C1C1E),
    surfaceContainer: Color(0xFF1C1C1E),
    surfaceContainerHigh: Color(0xFF2C2C2E),
    surfaceContainerHighest: Color(0xFF363638),
    outline: Color(0xFF7C7C82),
    outlineVariant: Color(0xFF38383A),
    inverseSurface: Color(0xFFE9E9EE),
    onInverseSurface: Color(0xFF1D1D1F),
    inversePrimary: Color(0xFF0060C0),
    shadow: Color(0xFF000000),
    scrim: Color(0xFF000000),
    surfaceTint: Colors.transparent,
  );

  static final TextTheme _text = AppTypography.onPlatform(_sizes);

  /// The system's text sizes (body 17, footnote 13, caption 12).
  static const TextTheme _sizes = TextTheme(
    titleLarge: TextStyle(
      fontSize: 22,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.4,
    ),
    titleMedium: TextStyle(
      fontSize: 17,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.3,
    ),
    titleSmall: TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
    ),
    bodyLarge: TextStyle(fontSize: 17, letterSpacing: -0.3),
    bodyMedium: TextStyle(fontSize: 15, letterSpacing: -0.15),
    bodySmall: TextStyle(fontSize: 13, letterSpacing: -0.05),
    labelLarge: TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.15,
    ),
    labelMedium: TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w500,
      letterSpacing: -0.05,
    ),
    labelSmall: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      letterSpacing: 0,
    ),
  );

  static final ThemeData light = _build(_light);
  static final ThemeData dark = _build(_dark);

  static ThemeData _build(ColorScheme scheme) {
    final base = AppTheme.fromScheme(scheme, textTheme: _text);
    final isDark = scheme.brightness == Brightness.dark;
    final disabledFill = scheme.onSurface.withValues(alpha: 0.12);
    final disabledText = scheme.onSurface.withValues(
      alpha: AppTheme.disabledContentAlpha,
    );
    const pill = WidgetStatePropertyAll<OutlinedBorder>(StadiumBorder());
    OutlinedBorder group(double radius) =>
        RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(radius));
    OutlineInputBorder field(Color color, {double width = 1}) =>
        OutlineInputBorder(
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: color, width: width),
        );
    // The system's "gray" button: a tint instead of an outline.
    ButtonStyle tinted(ButtonStyle? style) => style!.copyWith(
      shape: pill,
      elevation: const WidgetStatePropertyAll(0),
      side: const WidgetStatePropertyAll(BorderSide.none),
      backgroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? disabledFill
            : scheme.secondaryContainer,
      ),
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? disabledText
            : scheme.primary,
      ),
    );

    return base.copyWith(
      extensions: const <ThemeExtension<dynamic>>[
        LookTag(AppLook.appleDefault),
      ],
      // A press dims the control; nothing ripples.
      splashFactory: NoSplash.splashFactory,
      highlightColor: scheme.onSurface.withValues(alpha: 0.08),
      cardTheme: base.cardTheme.copyWith(shape: group(20)),
      dialogTheme: base.dialogTheme.copyWith(shape: group(28)),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        shape: const RoundedSuperellipseBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerHigh,
        shape: group(16),
      ),
      appBarTheme: base.appBarTheme.copyWith(
        scrolledUnderElevation: 0,
        backgroundColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.scrolledUnder)
              ? scheme.surfaceContainer
              : scheme.surface,
        ),
        iconTheme: IconThemeData(color: scheme.primary),
        actionsIconTheme: IconThemeData(color: scheme.primary),
        titleTextStyle: _text.titleLarge!.copyWith(color: scheme.onSurface),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: base.filledButtonTheme.style!.copyWith(
          shape: pill,
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? disabledFill
                : buttonBlue,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? disabledText
                : Colors.white,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: tinted(base.outlinedButtonTheme.style),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: tinted(base.elevatedButtonTheme.style),
      ),
      textButtonTheme: TextButtonThemeData(
        style: base.textButtonTheme.style!.copyWith(shape: pill),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: const StadiumBorder(),
        side: BorderSide.none,
        backgroundColor: scheme.surfaceContainerHighest,
      ),
      // Green means "on", with a white knob of one size in both positions.
      switchTheme: SwitchThemeData(
        thumbIcon: const WidgetStatePropertyAll(
          Icon(Icons.circle, color: Colors.transparent),
        ),
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? Colors.white.withValues(alpha: isDark ? 0.5 : 0.9)
              : Colors.white,
        ),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return disabledFill;
          if (states.contains(WidgetState.selected)) return switchOn;
          return isDark ? const Color(0xFF5A5A5E) : const Color(0xFFC4C4CA);
        }),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        overlayColor: base.switchTheme.overlayColor,
      ),
      checkboxTheme: base.checkboxTheme.copyWith(shape: group(6)),
      tabBarTheme: base.tabBarTheme.copyWith(
        labelColor: scheme.onSurface,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(
          color: scheme.secondaryContainer,
          borderRadius: const BorderRadius.all(Radius.circular(10)),
        ),
        dividerColor: Colors.transparent,
      ),
      tooltipTheme: base.tooltipTheme.copyWith(
        decoration: ShapeDecoration(
          color: scheme.inverseSurface,
          shape: group(10),
        ),
      ),
      snackBarTheme: base.snackBarTheme.copyWith(
        shape: group(16),
        actionTextColor: scheme.inversePrimary,
      ),
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        filled: true,
        fillColor: scheme.surfaceContainerHighest,
        enabledBorder: field(scheme.outlineVariant),
        focusedBorder: field(scheme.primary, width: 2),
        errorBorder: field(scheme.error),
        focusedErrorBorder: field(scheme.error, width: 2),
        disabledBorder: field(Colors.transparent),
      ),
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          for (final platform in TargetPlatform.values)
            platform: const CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}
