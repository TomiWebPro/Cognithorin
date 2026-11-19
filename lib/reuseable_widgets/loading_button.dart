import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// Visual variant of a [LoadingButton].
enum LoadingButtonVariant { filled, outlined, text }

/// Static in-progress arc used for the busy spinner when the OS "reduce motion"
/// setting is on. Deliberately not a percentage: no false progress is claimed,
/// the button keeps its (unchanged) accessible name via its [LoadingButton.label].
const double _staticProgress = 0.35;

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
///  * the inline spinner is themed to the button's *foreground* (so it is
///    visible on every variant, in light and dark schemes) and excluded from
///    the semantics tree to avoid a duplicate/unnamed node;
///  * the button is disabled while busy to prevent double submission, and
///    every variant keeps a 48dp minimum tap target.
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

    // Honour the OS "reduce motion" setting: freeze the indeterminate busy
    // spinner into a static in-progress mark instead of looping forever (the
    // same behaviour as LoadingIndicator and the shimmer widgets). The label
    // never changes, so no false progress is announced. `maybe…` keeps this
    // usable in isolation when there is no MediaQuery ancestor.
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    // The button's accessible name comes from the always-present Text below.
    // The spinner is decorative, so keep it out of the semantics tree; giving
    // it the button's foreground colour makes it visible on every variant and
    // in both themes (a default `primary` spinner would vanish on a filled
    // `primary` button).
    final spinner = ExcludeSemantics(
      child: SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(
          value: reduceMotion ? _staticProgress : null,
          strokeWidth: 2,
          color: _foreground(colors),
        ),
      ),
    );

    final children = <Widget>[
      if (busy)
        spinner
      else if (icon != null) ...[
        Icon(icon, size: 18),
        const SizedBox(width: AppSpacing.xs),
      ],
      Text(resolvedLabel),
    ];

    final Widget button = switch (variant) {
      LoadingButtonVariant.filled => FilledButton(
        onPressed: busy ? null : onPressed,
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, AppSpacing.tapTarget),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      ),
      LoadingButtonVariant.outlined => OutlinedButton(
        onPressed: busy ? null : onPressed,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, AppSpacing.tapTarget),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      ),
      LoadingButtonVariant.text => TextButton(
        onPressed: busy ? null : onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size(64, AppSpacing.tapTarget),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      ),
    };

    return width == null ? button : SizedBox(width: width, child: button);
  }

  /// The colour the spinner must use to contrast with this variant's surface.
  Color _foreground(ColorScheme colors) => switch (variant) {
    LoadingButtonVariant.filled => colors.onPrimary,
    LoadingButtonVariant.outlined ||
    LoadingButtonVariant.text => colors.primary,
  };
}
