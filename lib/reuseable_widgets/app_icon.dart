import 'package:flutter/material.dart';

import 'status_indicator.dart';

/// A themed, accessible icon glyph for the many decorative and status icons in
/// the app.
///
/// Screens currently draw ~80 raw `Icon(...)` widgets, and the audit tracker
/// repeatedly files the same two problems against them:
///
///  * a purely decorative glyph (a state arrow, a leading `ExpansionTile` icon,
///    a check next to a label) is left in the semantics tree, so assistive
///    technology announces a stray "play arrow" / "person" graphic beside the
///    label that already says "Resume Agent" / "Connection" (the per-icon
///    filing pattern — e.g. #216, #232, #307, #325, #342, #395, #481);
///  * its colour is pinned with a bare `Colors.green/red/orange/grey` literal,
///    which ignores dark mode and often fails contrast, and drifts from the
///    app's semantic status palette (the global status-colour finding).
///
/// [AppIcon] makes the accessible, theme-aware choice the default:
///
///  * it is **decorative by default** — the `Icon` is wrapped in
///    [ExcludeSemantics] so no stray glyph is ever announced. When a glyph
///    actually carries meaning, pass [semanticLabel] and it becomes exactly one
///    labelled semantics node (the visual is still excluded, so nothing is
///    spoken twice);
///  * colour is always theme-derived: an explicit [color] wins, otherwise a
///    [tone] resolves through the shared, guaranteed-contrast
///    [StatusToneStyle] palette, otherwise the ambient `IconTheme` colour is
///    used. There is no hardcoded `Colors.*` fallback, so the glyph is correct
///    in both light and dark schemes;
///  * sizing defaults to a single token-backed value and stays overridable.
///
/// This is a non-interactive display widget: it adds no tap target of its own
/// and does not replace an `IconButton` for anything tappable. Per-screen
/// adoption (swapping raw decorative icons for this primitive) stays with the
/// owning dept; this is the authored single source of truth they adopt.
class AppIcon extends StatelessWidget {
  /// Creates a themed icon.
  ///
  /// With no [semanticLabel] the glyph is decorative and excluded from the
  /// semantics tree. Supply a [semanticLabel] only when the icon itself carries
  /// information not conveyed by nearby text.
  const AppIcon(
    this.icon, {
    super.key,
    this.size = AppIcon.defaultSize,
    this.color,
    this.tone,
    this.semanticLabel,
    this.semanticContainer = true,
  }) : assert(size > 0, 'size must be positive');

  /// Default glyph diameter, in logical pixels.
  static const double defaultSize = 20;

  /// The Material icon to draw.
  final IconData icon;

  /// Glyph diameter in logical pixels. Defaults to [defaultSize].
  final double size;

  /// Explicit colour override. When set, wins over [tone] and the theme.
  final Color? color;

  /// Optional semantic status role. Resolves to the palette's guaranteed-
  /// contrast mid-tone colour when [color] is not supplied.
  final StatusTone? tone;

  /// When provided, makes the glyph a single labelled semantics node instead
  /// of a decorative (excluded) one. The visual icon is never announced twice.
  final String? semanticLabel;

  /// Whether the labelled node should be a distinct `Semantics` container
  /// rather than merging with an ancestor. Only relevant with [semanticLabel].
  ///
  /// Defaults to `true`: a meaningful icon is spoken as its own node, so when a
  /// labelled `AppIcon` sits inside a labelled ancestor (e.g. a card wrapped in
  /// `Semantics(container: true, label: …)`) the two labels stay separate.
  /// With `container: false` Flutter folds the icon's label into the ancestor's,
  /// yielding a single garbled phrase such as "Connection status\nActive"
  /// instead of a browsable, meaningful icon — the same WCAG 1.3.1/4.1.2 failure
  /// the pass-108 `AppHeading` fix addressed for headings. Every other labelled
  /// node in this design system already uses a container; this matches them.
  final bool semanticContainer;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    // Resolve in priority order: explicit override, semantic status tone, then
    // the ambient IconTheme (which Theme already derives from the ColorScheme,
    // so it is dark-mode safe). No bare `Colors.*` fallback.
    // Looking the IconTheme up with `dependOnInheritedWidgetOfExactType` (the
    // implementation behind `maybeOf` in newer Flutter) keeps this usable in
    // isolation, e.g. a bare widget test with no MaterialApp/Theme ancestor:
    // with no IconTheme there is simply no fallback colour and the Icon uses its
    // own default rather than throwing.
    final iconTheme = context.dependOnInheritedWidgetOfExactType<IconTheme>();
    final Color? resolvedColor =
        color ?? tone?.style(colors).dot ?? iconTheme?.data.color;

    // The visual is always excluded: an Icon has no useful spoken name, so it
    // must never leak a stray glyph into the semantics tree.
    final Widget visual = ExcludeSemantics(
      child: Icon(icon, size: size, color: resolvedColor),
    );

    if (semanticLabel == null) return visual;

    return Semantics(
      container: semanticContainer,
      label: semanticLabel,
      child: visual,
    );
  }
}
