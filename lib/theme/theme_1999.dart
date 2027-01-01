import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_theme.dart';

/// The experimental 1999 look: a dim room, warm paper and one rust accent.
///
/// It is a skin over the shared component themes in [AppTheme.fromScheme].
/// Screens that add something of their own (the dashboard poster) ask
/// [isActive]; nothing here is reachable while experimental mode is off.
abstract final class Theme1999 {
  // Tinted darks and warm paper only: no pure black, no cold white.
  static const Color night = Color(0xFF141514);
  static const Color char = Color(0xFF242423);
  static const Color charRaised = Color(0xFF2E2C29);
  static const Color umber = Color(0xFF1A130E);
  static const Color hairline = Color(0xFF4B4741);
  static const Color paper = Color(0xFFE8E2D8);
  static const Color paperAged = Color(0xFFD7CDB9);
  static const Color kraft = Color(0xFFBFA27A);
  static const Color ink = Color(0xFF2B2723);
  static const Color ivory = Color(0xFFE9DCCD);
  static const Color sand = Color(0xFFBBA893);
  static const Color rust = Color(0xFFAE5228);
  static const Color rustText = Color(0xFFE4804E);

  static const String displayFamily = 'CognithorDisplay';
  static const String textFamily = 'CognithorText';
  static const String labelFamily = 'CognithorLabel';

  /// Agent names and notes can be Chinese; those glyphs come from the system.
  static const List<String> _serifFallback = <String>[
    'Source Han Serif SC',
    'Source Han Serif CN',
    'Noto Serif SC',
    'Noto Serif CJK SC',
    'Songti SC',
    'SimSun',
    'serif',
  ];

  static const BorderRadius _corner = BorderRadius.all(Radius.circular(2));

  static bool isActive(BuildContext context) =>
      Theme.of(context).extension<_Marker1999>() != null;

  static const ColorScheme _scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: rustText,
    onPrimary: umber,
    primaryContainer: Color(0xFF41301F),
    onPrimaryContainer: Color(0xFFF0C9AE),
    secondary: Color(0xFFC9A07B),
    onSecondary: umber,
    secondaryContainer: Color(0xFF3F362D),
    onSecondaryContainer: ivory,
    tertiary: Color(0xFFA9BC8E),
    onTertiary: Color(0xFF1A2012),
    tertiaryContainer: Color(0xFF333D28),
    onTertiaryContainer: Color(0xFFD3E0C0),
    error: Color(0xFFE88876),
    onError: umber,
    errorContainer: Color(0xFF55261E),
    onErrorContainer: Color(0xFFF6CFC5),
    surface: char,
    onSurface: Color(0xFFE6E2DD),
    onSurfaceVariant: Color(0xFFBDB3AA),
    surfaceContainerLowest: night,
    surfaceContainerLow: Color(0xFF2A2826),
    surfaceContainer: charRaised,
    surfaceContainerHigh: Color(0xFF34312D),
    surfaceContainerHighest: Color(0xFF3D3934),
    outline: Color(0xFF8C8A84),
    outlineVariant: hairline,
    inverseSurface: paper,
    onInverseSurface: ink,
    inversePrimary: Color(0xFF94431F),
    shadow: night,
    scrim: night,
    surfaceTint: Colors.transparent,
  );

  static final TextTheme _text = _buildText();

  static TextTheme _buildText() {
    TextStyle display(TextStyle? base, double tracking) => base!.copyWith(
      fontFamily: displayFamily,
      fontFamilyFallback: _serifFallback,
      fontWeight: FontWeight.w400,
      letterSpacing: tracking,
      height: 1.2,
    );
    TextStyle text(TextStyle? base) => base!.copyWith(
      fontFamily: textFamily,
      fontFamilyFallback: _serifFallback,
    );
    const base = AppTypography.textTheme;
    return TextTheme(
      titleLarge: display(base.titleLarge, 0.4),
      titleMedium: display(base.titleMedium, 0.3),
      titleSmall: text(base.titleSmall),
      bodyLarge: text(base.bodyLarge),
      bodyMedium: text(base.bodyMedium),
      bodySmall: text(base.bodySmall),
      labelLarge: text(base.labelLarge).copyWith(fontWeight: FontWeight.w600),
      labelMedium: text(base.labelMedium),
      labelSmall: text(base.labelSmall),
    );
  }

  static final ThemeData data = _build();

  static ThemeData _build() {
    final base = AppTheme.fromScheme(_scheme, textTheme: _text);
    const square = RoundedRectangleBorder(borderRadius: _corner);
    OutlineInputBorder field(Color color, {double width = 1}) =>
        OutlineInputBorder(
          borderRadius: _corner,
          borderSide: BorderSide(color: color, width: width),
        );
    ButtonStyle button(ButtonStyle? style) =>
        style!.copyWith(shape: const WidgetStatePropertyAll(square));

    return base.copyWith(
      extensions: const <ThemeExtension<dynamic>>[_Marker1999()],
      splashFactory: InkSparkle.splashFactory,
      cardTheme: base.cardTheme.copyWith(shape: const BrokenRuleBorder()),
      dialogTheme: base.dialogTheme.copyWith(
        shape: const RoundedRectangleBorder(
          borderRadius: _corner,
          side: BorderSide(color: hairline),
        ),
      ),
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: char,
        titleTextStyle: _text.titleLarge!.copyWith(color: ivory),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: button(base.filledButtonTheme.style).copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? _scheme.onSurface.withValues(alpha: 0.12)
                : rust,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? _scheme.onSurface.withValues(
                    alpha: AppTheme.disabledContentAlpha,
                  )
                : const Color(0xFFFBF8F2),
          ),
          backgroundBuilder: (context, states, child) => CustomPaint(
            painter: states.contains(WidgetState.disabled)
                ? null
                : const _PrintMarksPainter(),
            child: child,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: button(base.outlinedButtonTheme.style),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: button(base.elevatedButtonTheme.style),
      ),
      textButtonTheme: TextButtonThemeData(
        style: button(base.textButtonTheme.style),
      ),
      chipTheme: base.chipTheme.copyWith(shape: square),
      tooltipTheme: base.tooltipTheme.copyWith(
        decoration: const BoxDecoration(color: paper, borderRadius: _corner),
      ),
      snackBarTheme: base.snackBarTheme.copyWith(shape: square),
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        enabledBorder: field(_scheme.outline),
        focusedBorder: field(_scheme.primary, width: 2),
        errorBorder: field(_scheme.error),
        focusedErrorBorder: field(_scheme.error, width: 2),
        disabledBorder: field(_scheme.onSurface.withValues(alpha: 0.12)),
      ),
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          for (final platform in TargetPlatform.values)
            platform: const _CutInTransition(),
        },
      ),
    );
  }
}

/// Marks a [ThemeData] as the 1999 look; see [Theme1999.isActive].
class _Marker1999 extends ThemeExtension<_Marker1999> {
  const _Marker1999();

  @override
  _Marker1999 copyWith() => this;

  @override
  _Marker1999 lerp(_Marker1999? other, double t) => this;
}

/// A new page appears in place and then holds still; nothing slides.
class _CutInTransition extends PageTransitionsBuilder {
  const _CutInTransition();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(
    opacity: CurvedAnimation(
      parent: animation,
      curve: const Cubic(0.16, 1, 0.3, 1),
    ),
    child: child,
  );
}

/// A sheet ruled at the top and bottom instead of boxed on four sides, so
/// cards read as entries on a page and not as form boxes.
class BrokenRuleBorder extends ShapeBorder {
  const BrokenRuleBorder({this.color = Theme1999.hairline});

  final Color color;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(2)));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    paintBrokenRule(canvas, rect.left, rect.right, rect.top + 0.5, color);
    paintBrokenRule(canvas, rect.left, rect.right, rect.bottom - 0.5, color);
  }

  @override
  ShapeBorder scale(double t) => this;
}

/// A 1px horizontal rule that breaks up at its right end (long, short, dot).
void paintBrokenRule(
  Canvas canvas,
  double left,
  double right,
  double y,
  Color color,
) {
  final paint = Paint()
    ..color = color
    ..strokeWidth = 1;
  final tail = math.min(28.0, (right - left) / 4);
  void dash(double from, double to) =>
      canvas.drawLine(Offset(from, y), Offset(to, y), paint);
  dash(left, right - tail);
  dash(right - tail * 0.75, right - tail * 0.25);
  dash(right - tail * 0.08, right);
}

/// The printer's marks on a main button: two hollow triangles and a dot block.
class _PrintMarksPainter extends CustomPainter {
  const _PrintMarksPainter();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 72) return;
    final line = Paint()
      ..color = const Color(0x8CFBF8F2)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    for (final x in [size.width - 9.0, size.width - 16.0]) {
      canvas.drawPath(
        Path()
          ..moveTo(x - 2.5, 5)
          ..lineTo(x + 2.5, 5)
          ..lineTo(x, 9)
          ..close(),
        line,
      );
    }
    final dot = Paint()..color = const Color(0x59FBF8F2);
    for (var column = 0; column < 3; column++) {
      for (var row = 0; row < 2; row++) {
        canvas.drawCircle(
          Offset(size.width - 7 - column * 4, size.height - 6 - row * 4),
          0.8,
          dot,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_PrintMarksPainter oldDelegate) => false;
}

/// Lays film grain and a warm corner glow over the whole app.
///
/// It sits in `MaterialApp.builder`, above every route and dialog, and never
/// takes part in layout, hit testing or semantics. The widget shape is the same
/// in both states, so switching the mode keeps the navigation stack.
class FilmLayer1999 extends StatelessWidget {
  const FilmLayer1999({super.key, required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      child,
      if (enabled)
        const Positioned.fill(
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: RepaintBoundary(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment(1.1, -1.2),
                      radius: 1.1,
                      colors: [Color(0x1F8A664E), Color(0x008A664E)],
                    ),
                    image: DecorationImage(
                      image: AssetImage('assets/re1999/grain.png'),
                      repeat: ImageRepeat.repeat,
                      opacity: 0.7,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
