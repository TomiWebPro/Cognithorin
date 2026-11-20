import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// How prominent an [AppHeading] is, and which `textTheme` role it uses.
///
/// The three levels cover the three repeated heading shapes in the app:
/// page titles, titled card/region headers, and small form-group headers.
enum AppHeadingLevel {
  /// A page/screen title — the most prominent heading (`titleLarge`).
  screen,

  /// A titled region such as a card header (`titleMedium`).
  section,

  /// A small heading inside a form or card (`titleSmall`).
  group,
}

/// A themed, accessible heading used for screen titles, card headers and
/// form-group labels.
///
/// Titles were hand-rolled as a plain `Text` (often preceded by a decorative
/// `Icon`), which caused three recurring problems filed across several screens:
///
///  * the title carried no `Semantics(header: true)`, so screen-reader users
///    could not navigate the screen by heading (WCAG 1.3.1 — findings #406 and
///    #409 explicitly ask for a shared themed heading widget);
///  * a decorative leading icon was left in the semantics tree, so assistive
///    technology announced a stray "vpn key" / "person" / "psychology" graphic
///    beside the already-spoken title (findings #307, #325, #395);
///  * the type was pinned with a raw `fontSize: 13/14` literal, ignoring the
///    text theme and the OS text-scaling setting, and its colour was re-derived
///    per screen (findings #322, #373).
///
/// [AppHeading] fixes all three in one place:
///
///  * one `Semantics(header: true, container: true, label: …)` node makes the
///    heading browsable (the container keeps it distinct from any labelled
///    ancestor so it cannot be merged into a garbled region heading)
///    and announces it exactly once — the visual [Text] (and optional [icon])
///    are wrapped in [ExcludeSemantics] so nothing is read twice;
///  * typography always comes from a `textTheme` token selected by [level], and
///    colours come from the ambient [ColorScheme], so headings scale with the
///    OS text setting and read correctly in light and dark themes;
///  * an optional decorative [icon] is tinted from the scheme and always
///    excluded from semantics, and the text is [Flexible] with an ellipsis so a
///    long title can never throw a render-overflow error.
///
/// This is a non-interactive display widget, so it carries no tap target.
class AppHeading extends StatelessWidget {
  const AppHeading(
    this.title, {
    super.key,
    this.level = AppHeadingLevel.section,
    this.icon,
    this.iconSize = 20,
    this.iconColor,
    this.color,
    this.semanticLabel,
    this.textAlign,
    this.maxLines = 2,
  }) : assert(maxLines > 0, 'maxLines must be positive');

  /// The visible heading text, e.g. 'Connection Info' or 'Cognithor'.
  final String title;

  /// Controls the type role and default colour. Defaults to [AppHeadingLevel.section].
  final AppHeadingLevel level;

  /// An optional purely decorative leading glyph (excluded from semantics).
  final IconData? icon;

  /// Diameter of the leading [icon] in logical pixels. Defaults to 20.
  final double iconSize;

  /// Overrides the leading icon's colour. Defaults to the resolved title colour.
  final Color? iconColor;

  /// Overrides the resolved title colour for this level.
  final Color? color;

  /// Overrides the spoken heading label, e.g. when [title] is abbreviated.
  final String? semanticLabel;

  /// Optional text alignment for the heading text.
  final TextAlign? textAlign;

  /// Maximum lines before the title ellipsises. Defaults to 2.
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    // Title levels use high-emphasis surface text; small form-group headers use
    // the primary colour, matching the app's existing section-header treatment.
    final TextStyle? baseStyle;
    final Color defaultColor;
    switch (level) {
      case AppHeadingLevel.screen:
        baseStyle = theme.textTheme.titleLarge;
        defaultColor = colors.onSurface;
      case AppHeadingLevel.section:
        baseStyle = theme.textTheme.titleMedium;
        defaultColor = colors.onSurface;
      case AppHeadingLevel.group:
        baseStyle = theme.textTheme.titleSmall;
        defaultColor = colors.primary;
    }

    final resolvedColor = color ?? defaultColor;

    return Semantics(
      // `container: true` guarantees this is a distinct semantics node. Without
      // it, a header node merges into a labelled ancestor (e.g. a Card wrapped
      // in `Semantics(container: true, label: ...)`), producing a single garbled
      // heading "Card\nConnection Info" instead of a browsable "Connection Info"
      // heading — a WCAG 1.3.1 heading-navigation failure. Every other shared
      // labelled-Semantics widget uses this flag for the same reason.
      container: true,
      header: true,
      label: semanticLabel ?? title,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: iconSize, color: iconColor ?? resolvedColor),
              const SizedBox(width: AppSpacing.xs),
            ],
            Flexible(
              child: Text(
                title,
                style: baseStyle?.copyWith(color: resolvedColor),
                textAlign: textAlign,
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
