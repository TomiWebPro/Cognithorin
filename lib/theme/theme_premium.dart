import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_look.dart';
import 'app_theme.dart';
import 'look_tag.dart';

/// The "Default Premium" look: the app's own purple, made of
/// better material.
///
/// Layout and brand hue stay those of the default look. What changes is the
/// light: every surface is lit from the top left, so cards have a bright upper
/// edge ([LitEdgeBorder]) and a soft shadow, and main buttons read as enamel.
abstract final class ThemePremium {
  static const Color enamelTop = Color(0xFF6344D0);
  static const Color enamelBottom = Color(0xFF472AA6);

  static const ColorScheme _light = ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF4F2FB8),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFEAE4FB),
    onPrimaryContainer: Color(0xFF34197F),
    secondary: Color(0xFF655678),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFECE7F3),
    onSecondaryContainer: Color(0xFF2F2440),
    tertiary: Color(0xFF1C6B59),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFD9F0E8),
    onTertiaryContainer: Color(0xFF0D4639),
    error: Color(0xFFAE2440),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFBE3E7),
    onErrorContainer: Color(0xFF7C1229),
    surface: Color(0xFFF4F2F8),
    onSurface: Color(0xFF18141F),
    onSurfaceVariant: Color(0xFF5C5668),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFFEFDFF),
    surfaceContainer: Color(0xFFFAF8FD),
    surfaceContainerHigh: Color(0xFFFEFDFF),
    surfaceContainerHighest: Color(0xFFE8E4EF),
    outline: Color(0xFF847E91),
    outlineVariant: Color(0xFFDED9E8),
    inverseSurface: Color(0xFF241E30),
    onInverseSurface: Color(0xFFF2EFF8),
    inversePrimary: Color(0xFFBBA6FF),
    shadow: Color(0xFF2A1B5C),
    scrim: Color(0xFF0D0A14),
    surfaceTint: Colors.transparent,
  );

  static const ColorScheme _dark = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFBBA6FF),
    onPrimary: Color(0xFF1F0F52),
    primaryContainer: Color(0xFF2F2456),
    onPrimaryContainer: Color(0xFFDDD1FF),
    secondary: Color(0xFFC6B8DB),
    onSecondary: Color(0xFF241A33),
    secondaryContainer: Color(0xFF2E2740),
    onSecondaryContainer: Color(0xFFE8E0F4),
    tertiary: Color(0xFF7FD6BC),
    onTertiary: Color(0xFF00382B),
    tertiaryContainer: Color(0xFF14382F),
    onTertiaryContainer: Color(0xFFB4EFDD),
    error: Color(0xFFFF93A0),
    onError: Color(0xFF4A0614),
    errorContainer: Color(0xFF4A1A26),
    onErrorContainer: Color(0xFFFFD5DA),
    surface: Color(0xFF0E0C14),
    onSurface: Color(0xFFEFECF6),
    onSurfaceVariant: Color(0xFFB1ABC0),
    surfaceContainerLowest: Color(0xFF0A0810),
    surfaceContainerLow: Color(0xFF181421),
    surfaceContainer: Color(0xFF1B1726),
    surfaceContainerHigh: Color(0xFF211C2E),
    surfaceContainerHighest: Color(0xFF2C263B),
    outline: Color(0xFF7D778D),
    outlineVariant: Color(0xFF322C41),
    inverseSurface: Color(0xFFEDE9F5),
    onInverseSurface: Color(0xFF211B2D),
    inversePrimary: Color(0xFF4F2FB8),
    shadow: Color(0xFF000000),
    scrim: Color(0xFF050409),
    surfaceTint: Colors.transparent,
  );

  /// The default type with more weight at the top and tighter large sizes.
  static final TextTheme _text = AppTypography.onPlatform(
    AppTypography.textTheme.copyWith(
      titleLarge: AppTypography.textTheme.titleLarge!.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
      ),
      titleMedium: AppTypography.textTheme.titleMedium!.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
      labelLarge: AppTypography.textTheme.labelLarge!.copyWith(
        fontWeight: FontWeight.w600,
      ),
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
    LitEdgeBorder lit(double radius) => LitEdgeBorder(
      radius: radius,
      top: isDark ? const Color(0xFF5A5172) : const Color(0xFFFFFFFF),
      bottom: isDark ? const Color(0xFF282235) : const Color(0xFFD3CCE2),
    );
    final control = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
    );
    ButtonStyle shaped(ButtonStyle? style) =>
        style!.copyWith(shape: WidgetStatePropertyAll(control));
    OutlineInputBorder field(Color color, {double width = 1}) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          borderSide: BorderSide(color: color, width: width),
        );

    return base.copyWith(
      extensions: const <ThemeExtension<dynamic>>[
        LookTag(AppLook.defaultPremium),
      ],
      splashFactory: InkSparkle.splashFactory,
      cardTheme: base.cardTheme.copyWith(
        elevation: isDark ? 6 : 3,
        shadowColor: scheme.shadow.withValues(alpha: isDark ? 0.6 : 0.35),
        shape: lit(18),
      ),
      dialogTheme: base.dialogTheme.copyWith(
        elevation: 24,
        shadowColor: scheme.shadow.withValues(alpha: 0.5),
        shape: lit(24),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerHigh,
        shadowColor: scheme.shadow.withValues(alpha: 0.5),
        elevation: 10,
        shape: lit(14),
      ),
      appBarTheme: base.appBarTheme.copyWith(
        shadowColor: scheme.shadow.withValues(alpha: 0.4),
        titleTextStyle: _text.titleLarge!.copyWith(color: scheme.onSurface),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: shaped(base.filledButtonTheme.style).copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? disabledFill
                : enamelBottom,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? disabledText
                : Colors.white,
          ),
          backgroundBuilder: (context, states, child) => CustomPaint(
            painter: states.contains(WidgetState.disabled)
                ? null
                : const _EnamelPainter(),
            child: child,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: shaped(base.outlinedButtonTheme.style).copyWith(
          backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerLow),
          side: WidgetStateProperty.resolveWith(
            (states) => BorderSide(
              color: states.contains(WidgetState.disabled)
                  ? disabledFill
                  : scheme.outline,
            ),
          ),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: shaped(base.elevatedButtonTheme.style),
      ),
      textButtonTheme: TextButtonThemeData(
        style: shaped(base.textButtonTheme.style),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        ),
        side: BorderSide(color: scheme.outlineVariant),
        backgroundColor: scheme.surfaceContainer,
      ),
      tooltipTheme: base.tooltipTheme.copyWith(
        decoration: ShapeDecoration(
          color: scheme.inverseSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          ),
          shadows: [
            BoxShadow(
              color: scheme.shadow.withValues(alpha: 0.3),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
      ),
      snackBarTheme: base.snackBarTheme.copyWith(
        shape: control,
        actionTextColor: scheme.inversePrimary,
      ),
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        filled: true,
        fillColor: scheme.surfaceContainerLowest,
        enabledBorder: field(scheme.outline),
        focusedBorder: field(scheme.primary, width: 2),
        errorBorder: field(scheme.error),
        focusedErrorBorder: field(scheme.error, width: 2),
        disabledBorder: field(disabledFill),
      ),
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          for (final platform in TargetPlatform.values)
            platform: const FadeForwardsPageTransitionsBuilder(),
        },
      ),
    );
  }
}

/// A rounded edge that catches the light: [top] at the upper left, fading to
/// [bottom] at the lower right.
class LitEdgeBorder extends ShapeBorder {
  const LitEdgeBorder({
    required this.radius,
    required this.top,
    required this.bottom,
  });

  final double radius;
  final Color top;
  final Color bottom;

  RRect _outline(Rect rect) =>
      RRect.fromRectAndRadius(rect, Radius.circular(radius));

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_outline(rect));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    canvas.drawRRect(
      _outline(rect).deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, bottom],
        ).createShader(rect),
    );
  }

  @override
  ShapeBorder scale(double t) =>
      LitEdgeBorder(radius: radius * t, top: top, bottom: bottom);

  @override
  bool operator ==(Object other) =>
      other is LitEdgeBorder &&
      other.radius == radius &&
      other.top == top &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(radius, top, bottom);
}

/// The coat on a main button: lighter above, with one bright line under the
/// upper edge.
class _EnamelPainter extends CustomPainter {
  const _EnamelPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(AppSpacing.radiusMd)),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [ThemePremium.enamelTop, ThemePremium.enamelBottom],
        ).createShader(rect),
    );
    final inset = math.min(AppSpacing.radiusMd, size.width / 4);
    final line = Rect.fromLTRB(inset, 1, size.width - inset, 2);
    canvas.drawRect(
      line,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0x00FFFFFF), Color(0x73FFFFFF), Color(0x00FFFFFF)],
        ).createShader(line),
    );
  }

  @override
  bool shouldRepaint(_EnamelPainter oldDelegate) => false;
}
