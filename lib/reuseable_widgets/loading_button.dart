import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// Visual variant of a [LoadingButton].
enum LoadingButtonVariant { filled, outlined, text }

/// A button that keeps its accessible name while an action is in flight.
///
/// Several screens hand-roll their Save/Add buttons by *replacing* the label
/// with a bare `CircularProgressIndicator` while saving (see the pass-8
/// `provider_form_screen` and pass-9 `security_tab` audit findings). A button
/// whose only child is a spinner has no textual name, so assistive technology
/// announces an unnamed, disabled "button" and the user cannot tell what is
/// happening. The spinner's colour is also often left to the theme default,
/// which is invisible on a filled (primary-coloured) button.
///
/// [LoadingButton] fixes this in one place:
///
///  * the label never disappears — while [busy] it switches to [busyLabel]
///    (default `'<label>…'`), so the button always carries its own accessible
///    name via a real `Text` child;
///  * the button is disabled while busy to prevent double submission, and the
///    inline spinner is painted in that same *disabled* foreground (a
///    theme-derived, contrast-safe token) so it stays visible on every
///    variant in light and dark schemes — an enabled-foreground spinner would
///    vanish on a disabled, recoloured filled button — and is excluded from
///    the semantics tree to avoid a duplicate/unnamed node;
///  * the busy spinner is separated from the label by the same [AppSpacing.xs]
///    gutter the idle icon uses (no cramped, flush-against-the-arc label), and
///    the label is [Flexible] with a single-line ellipsis so a long [busyLabel]
///    in a width-constrained (e.g. full-width) button shrinks cleanly instead of
///    throwing a `RenderFlex` overflow — the full string remains the button's
///    accessible name;
///  * every variant keeps a 48dp minimum tap target.
class LoadingButton extends StatelessWidget {
  const LoadingButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.busyLabel,
    this.icon,
    this.variant = LoadingButtonVariant.filled,
    this.width,
  });

  /// The resting label, also used as the button's accessible name, e.g.
  /// 'Save Changes' or 'Add Provider'.
  final String label;

  /// Called when the button is tapped. Ignored while [busy].
  final VoidCallback? onPressed;

  /// Whether the action is currently in flight.
  final bool busy;

  /// Label shown while [busy]. Defaults to `'<label>…'`. Pass a clearer value
  /// such as 'Saving…' when the resting label is not a verb.
  final String? busyLabel;

  /// Optional leading icon, shown only while not busy (replaced by the spinner).
  final IconData? icon;

  final LoadingButtonVariant variant;

  /// Optional explicit width (e.g. `double.infinity` for a full-width action).
  final double? width;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final resolvedLabel = busy ? (busyLabel ?? '$label…') : label;

    // While busy the button is disabled (onPressed == null), so Material
    // recolours the *whole* control with its disabled palette: the filled
    // variant's surface becomes onSurface@0.12 (light grey / dark grey) and its
    // foreground onSurface@0.38. Painting the spinner in the variant's *enabled*
    // foreground (onPrimary for filled, primary for the others) made it
    // white-on-light-grey in the light scheme and dark-purple-on-dark-grey in
    // the dark scheme — invisible in both, despite this widget's contrast
    // claim. Use the same disabled-foreground token the label renders in and
    // set it explicitly on every variant, so the spinner and label always
    // share one contrast-safe colour regardless of framework defaults. This
    // is the same token AppIconButton/InlineActionButton use for disabled marks.
    final busyForeground =
        colors.onSurface.withValues(alpha: AppTheme.disabledContentAlpha);

    // Apply the shared motion-accessibility policy: freeze the indeterminate
    // busy spinner into a static in-progress mark instead of looping forever
    // (the same policy as LoadingIndicator and the shimmer widgets). The label
    // never changes, so no false progress is announced. AppMotion's `maybe…`
    // lookup keeps this usable when there is no MediaQuery ancestor.

    // The button's accessible name comes from the always-present Text below.
    // The spinner is decorative, so keep it out of the semantics tree; it uses
    // the disabled foreground above so it stays visible on every variant and
    // in both themes.
    final spinner = ExcludeSemantics(
      child: SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(
          // Indeterminate (value == null) -> AppMotion returns the frozen mark
          // only under reduce-motion, otherwise null (animates normally).
          value: AppMotion.resolvedProgress(context, null),
          strokeWidth: 2,
          color: busyForeground,
        ),
      ),
    );

    final children = <Widget>[
      if (busy) ...[
        spinner,
        // The idle icon path spaces its glyph from the label with AppSpacing.xs;
        // the busy spinner must get the same gutter or "Saving…" renders cramped
        // flush against the arc (a bare [spinner, Text] Row has zero gap).
        const SizedBox(width: AppSpacing.xs),
      ] else if (icon != null) ...[
        Icon(icon, size: 18),
        const SizedBox(width: AppSpacing.xs),
      ],
      // Keep a long busyLabel inside a width-constrained (e.g. full-width)
      // button: a non-flexible Text in a mainAxisSize.min Row throws a
      // RenderFlex overflow. Flexible + single-line ellipsis lets it shrink,
      // while the full string stays the button's accessible name.
      Flexible(
        child: Text(
          resolvedLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ];

    final Widget button = switch (variant) {
      LoadingButtonVariant.filled => FilledButton(
        onPressed: busy ? null : onPressed,
        style: FilledButton.styleFrom(
          minimumSize: AppTheme.buttonMinimumSize,
          disabledForegroundColor: busyForeground,
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      ),
      LoadingButtonVariant.outlined => OutlinedButton(
        onPressed: busy ? null : onPressed,
        style: OutlinedButton.styleFrom(
          minimumSize: AppTheme.buttonMinimumSize,
          disabledForegroundColor: busyForeground,
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      ),
      LoadingButtonVariant.text => TextButton(
        onPressed: busy ? null : onPressed,
        style: TextButton.styleFrom(
          minimumSize: AppTheme.buttonMinimumSize,
          disabledForegroundColor: busyForeground,
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      ),
    };

    return width == null ? button : SizedBox(width: width, child: button);
  }
}
