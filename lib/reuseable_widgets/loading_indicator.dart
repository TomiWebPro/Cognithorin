import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';

/// Whether [LoadingIndicator] renders a spinner or a bar.
enum LoadingIndicatorType { circular, linear }

/// A themed, accessible progress indicator.
///
/// Flutter's raw progress indicators carry no label for assistive technology:
/// a bare `CircularProgressIndicator` is announced as nothing useful (or just
/// "progress indicator"). [LoadingIndicator] wraps one in a single labelled
/// live region so screen readers announce that content is loading — and, for
/// determinate tasks, how far along it is.
///
/// All colours come from the ambient [Theme], so the indicator reads correctly
/// in both light and dark schemes. The visual indicator and optional caption
/// are hidden from the semantics tree; the [label] (plus a percentage when
/// [value] is supplied) is the one coherent announcement.
///
/// Pass a dynamic [label] when the status text changes (e.g. 'Connecting…'
/// then 'Loading…') and the live region will announce each change.
///
/// The indicator honours the OS "reduce motion" accessibility setting: when
/// animations are disabled, an indeterminate spinner/bar is frozen into a
/// static in-progress mark instead of looping forever (mirroring the shimmer
/// widgets). Determinate progress is always drawn at its exact [value].
/// The spoken [label]/percentage are unchanged, so this is purely visual.
class LoadingIndicator extends StatelessWidget {
  /// Creates a standard, centred loading indicator.
  const LoadingIndicator({
    super.key,
    this.label = 'Loading…',
    this.message,
    this.value,
    this.type = LoadingIndicatorType.circular,
    this.size = 40,
    this.width = double.infinity,
    this.strokeWidth = 4,
    this.color,
    this.backgroundColor,
    this.padding = const EdgeInsets.all(AppSpacing.md),
  }) : assert(value == null || (value >= 0 && value <= 1));

  /// Compact variant for inline use (buttons, list rows, app bars).
  const LoadingIndicator.small({
    super.key,
    this.label = 'Loading…',
    this.value,
    this.strokeWidth = 2,
    this.color,
    this.backgroundColor,
  })  : message = null,
        type = LoadingIndicatorType.circular,
        size = 16,
        width = double.infinity,
        padding = EdgeInsets.zero,
        assert(value == null || (value >= 0 && value <= 1));

  /// Semantic label announced by assistive technology, e.g. 'Loading…',
  /// 'Connecting…' or 'Testing provider…'.
  final String label;

  /// Optional visible caption shown beneath the indicator. When omitted only
  /// the indicator is drawn and [label] remains semantic-only.
  final String? message;

  /// Determinate progress in the range 0..1, or `null` for an indeterminate
  /// spinner/bar. When set, a percentage is included in the announcement.
  final double? value;

  final LoadingIndicatorType type;

  /// Diameter of a circular indicator, in logical pixels.
  final double size;

  /// Width of a linear indicator (defaults to the available width).
  final double width;

  /// Stroke thickness of a circular indicator / minimum height of a bar.
  final double strokeWidth;

  /// Overrides the themed indicator colour ([ColorScheme.primary]).
  final Color? color;

  /// Overrides the themed track colour
  /// ([ColorScheme.surfaceContainerHighest]).
  final Color? backgroundColor;

  /// Padding around the indicator (and its optional caption). Defaults to the
  /// page/card gutter from [AppSpacing] so this shared control uses the same
  /// spacing token as every other widget in the design system — the last raw
  /// `EdgeInsets.all(16)` literal was replaced by [AppSpacing.md] here.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final indicatorColor = color ?? colors.primary;
    final trackColor = backgroundColor ?? colors.surfaceContainerHighest;

    // Apply the shared motion-accessibility policy: determinate progress is
    // always exact, while an indeterminate indicator freezes to a static mark
    // under reduce-motion. AppMotion's `maybe…` lookup keeps this usable in
    // isolation (e.g. a bare widget test with no MediaQuery ancestor).
    final resolvedValue = AppMotion.resolvedProgress(context, value);

    final Widget indicator = switch (type) {
      LoadingIndicatorType.circular => SizedBox(
          width: size,
          height: size,
          child: CircularProgressIndicator(
            value: resolvedValue,
            color: indicatorColor,
            backgroundColor: trackColor,
            strokeWidth: strokeWidth,
          ),
        ),
      LoadingIndicatorType.linear => SizedBox(
          width: width,
          child: LinearProgressIndicator(
            value: resolvedValue,
            color: indicatorColor,
            backgroundColor: trackColor,
            minHeight: strokeWidth,
          ),
        ),
    };

    final String? semanticsValue = value == null
        ? null
        : '${(value! * 100).round()}%';

    return Semantics(
      container: true,
      liveRegion: true,
      label: tr(label),
      value: semanticsValue,
      child: ExcludeSemantics(
        child: Padding(
          padding: padding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              indicator,
              if (message != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  // A caller can pass an unbreakable caption (a URL or an id);
                  // ellipsise it so it cannot bleed past the viewport at large
                  // OS text scaling. The full caption is not lost: the semantic
                  // label above is unchanged (and callers pass their own spoken
                  // label via [label] for anything longer than a short phrase).
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
