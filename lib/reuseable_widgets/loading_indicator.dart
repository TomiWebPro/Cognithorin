import 'package:flutter/material.dart';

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
    this.padding = const EdgeInsets.all(16),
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

  final EdgeInsetsGeometry padding;

  /// A static "in progress" arc for indeterminate indicators when the user has
  /// requested reduced motion. Deliberately not a percentage: the semantic
  /// announcement stays 'Loading…' with no value, so no false progress is
  /// claimed — it is simply a non-animated glyph.
  static const double _staticProgress = 0.35;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final indicatorColor = color ?? colors.primary;
    final trackColor = backgroundColor ?? colors.surfaceContainerHighest;

    // Honour the OS "reduce motion" setting. `maybeDisableAnimationsOf` keeps
    // the widget usable in isolation (e.g. a bare widget test with no
    // MediaQuery ancestor), defaulting to animating when there is no setting.
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    // Determinate progress is always exact; only an indeterminate indicator is
    // frozen into a static mark when motion is reduced.
    final resolvedValue =
        reduceMotion && value == null ? _staticProgress : value;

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
      label: label,
      value: semanticsValue,
      child: ExcludeSemantics(
        child: Padding(
          padding: padding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              indicator,
              if (message != null) ...[
                const SizedBox(height: 12),
                Text(
                  message!,
                  textAlign: TextAlign.center,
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
