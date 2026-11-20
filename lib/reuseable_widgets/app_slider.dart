import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// A themed, accessible continuous-value control (a labelled slider).
///
/// Screens that let the user pick a numeric value hand-roll a bare [Slider]
/// alongside a sibling heading and a `Text` showing the current value. Across
/// the audit that pattern has recurred with the same defects — the Time-tab
/// ratio slider (finding #68) is the canonical example:
///
///  * the control has no accessible *name*, so assistive technology announces a
///    context-free "slider, 0.5" with no idea what it controls;
///  * the current value lives only in a sibling `Text`, so it is never announced
///    as the slider's value and is disconnected from the control that changes it;
///  * the heading and helper text use raw `fontSize: 13` literals instead of
///    `textTheme` tokens, ignoring the theme and the OS text-scaling setting;
///  * the track/thumb colours are left to the framework default or hardcoded,
///    so they look wrong in dark mode and a disabled control is unclear;
///  * a disabled slider (`onChanged: null`) gives no hint why it cannot be used.
///
/// [AppSlider] fixes all of these in one place:
///
///  * one [Semantics] node names the control ([label], e.g. 'Time Ratio'), while
///    the [Slider] keeps its own value/increment/decrement semantics, so the
///    announcement is "Time Ratio, slider, 0.5" and stays fully operable;
///  * [valueLabel] is announced as the slider's value via
///    [Slider.semanticFormatterCallback], so the human-readable value is spoken
///    ("Time Ratio, slider, 0.5x") while [label] names the focusable node. It
///    is also shown as a visible, themed label beside the heading — Flutter
///    reuses [Slider.label] as the floating bubble text, so that bubble (which
///    would show the control name instead of the value) is disabled;
///  * a visible heading ([title], defaulting to [label]) and optional
///    [helperText] use `textTheme` tokens and [AppSpacing];
///  * track, thumb, overlay and disabled colours come from the ambient
///    [ColorScheme] via a local [SliderTheme] — no global theme change needed,
///    so it reads correctly in both light and dark schemes;
///  * the visual heading/helper are excluded from the semantics tree so the
///    phrase is not spoken twice, and a disabled control explains itself.
///
/// Per-screen adoption remains with each owning dept.
class AppSlider extends StatelessWidget {
  const AppSlider({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.title,
    this.valueLabel,
    this.helperText,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.activeColor,
    this.padding = const EdgeInsets.symmetric(vertical: AppSpacing.xs),
  }) : assert(
          min < max && value >= min && value <= max,
          // NaN fails every >= / <= comparison, so a NaN value trips this too.
          'value must be within the inclusive min..max range',
        );

  /// The control's accessible name, e.g. 'Time Ratio (real:agent)'. Announced by
  /// assistive technology so the slider is not a context-free "slider, 0.5".
  final String label;

  /// The current slider position, within the inclusive [min]..[max] range.
  final double value;

  /// Called with the new value as the user drags. Pass null for a disabled
  /// slider; combine with [helperText] to explain why it is unavailable.
  final ValueChanged<double>? onChanged;

  /// Optional visible heading. Defaults to [label] when omitted. It is excluded
  /// from the semantics tree because [label] already names the control.
  final String? title;

  /// Human-readable current value, e.g. '0.5x'. Announced as the slider's
  /// value via [Slider.semanticFormatterCallback]. When null, a range-relative
  /// percentage is announced instead.
  final String? valueLabel;

  /// Optional secondary line, e.g. 'Higher values speed up the agent clock'.
  /// Muted and excluded from semantics while the slider is enabled (it is
  /// decorative guidance). When [onChanged] is null, this text is the reason
  /// the control is unavailable, so it is folded into the focusable slider
  /// node's label — otherwise assistive technology would announce only a
  /// disabled slider with no explanation (see the class doc).
  final String? helperText;

  /// Lowest allowed value. Defaults to 0.
  final double min;

  /// Highest allowed value. Defaults to 1.
  final double max;

  /// Optional number of discrete steps. When null the slider is continuous.
  final int? divisions;

  /// Overrides the themed active track/thumb colour
  /// ([ColorScheme.primary] by default).
  final Color? activeColor;

  /// Padding around the whole control. Defaults to the tight vertical rhythm
  /// from [AppSpacing].
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final enabled = onChanged != null;
    final active = activeColor ?? colors.primary;
    // A disabled slider cannot explain itself through the visually-muted,
    // ExcludeSemantics-wrapped helper below, so append that reason to the
    // focusable node's name (Slider owns that node and sets isSemanticBoundary,
    // so a separate Semantics/hint wrapper would only create a second,
    // non-actionable node). Enabled sliders keep the bare label, preserving the
    // signed-off "helper is decorative" exclusion.
    final accessibleName = !enabled && helperText != null
        ? '$label. $helperText'
        : label;
    // The human-readable value. It is announced as the slider's value via
    // [Slider.semanticFormatterCallback] and shown visually beside the heading
    // below. Flutter's [Slider.label] doubles as the text of the floating value
    // bubble, so it must stay as the accessible NAME — see the [SliderTheme]
    // comment where the misleading bubble is disabled.
    final valueText = valueLabel ?? _percent(value);

    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Heading and human-readable value share a row so a sighted user can
          // read the precise value without relying on the thumb position. Both
          // are excluded from semantics: the name and value are already carried
          // by the focusable slider node below, so leaving these as child nodes
          // would produce a duplicate read-out.
          // A non-flex child of a Row is laid out with an UNBOUNDED main-axis
          // width (RenderFlex._constraintsForNonFlexChild), so a long
          // caller-supplied valueLabel was painted at its full intrinsic width
          // and threw a RenderFlex overflow — `overflow: ellipsis` cannot help
          // a child that is never given a width limit. Cap the value's maxWidth
          // HERE, on the Row's parent (where the incoming constraint is
          // bounded), so it ellipsises instead. Measure here rather than put a
          // `Flexible` on the value: a `Flexible` would always split the row
          // with the Expanded title and shrink the title even for a short
          // value, whereas capping only the maxWidth lets a short value keep
          // its intrinsic width and the title keep the whole remainder.
          // The cap must RESERVE part of the row for the title, not claim all
          // of it: capping the value at `maxWidth - gap` starved the sole
          // Expanded title to ZERO width for a long value (the value took the
          // entire row), hiding the control's only visible name from sighted
          // users. Reserve half the post-gap space for the title so both stay
          // visible; the full value is still the slider node's spoken value via
          // semanticFormatterCallback, so nothing is lost to assistive tech.
          ExcludeSemantics(
            child: LayoutBuilder(
              builder: (context, rowConstraints) {
                final maxValueWidth = !rowConstraints.hasBoundedWidth
                    ? double.infinity
                    : rowConstraints.maxWidth > AppSpacing.sm
                        ? (rowConstraints.maxWidth - AppSpacing.sm) / 2
                        : 0.0;
                return Row(
                  children: [
                    Expanded(
                      child: Text(
                        title ?? label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: enabled
                              ? colors.onSurface
                              : colors.onSurface.withValues(
                                  alpha: AppTheme.disabledLabelAlpha,
                                ),
                        ),
                      ),
                    ),
                    if (valueText.isNotEmpty) ...[
                      const SizedBox(width: AppSpacing.sm),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: maxValueWidth),
                        child: Text(
                          valueText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: enabled
                                ? active
                                : colors.onSurface.withValues(
                                    alpha: AppTheme.disabledContentAlpha,
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
          // [Slider.label] is the accessible NAME of the focusable slider node
          // (Slider copies it straight onto that node's semantics). Putting the
          // name on a surrounding Semantics container instead strands it on a
          // non-focusable grouping node that screen readers never land on, so
          // the focused slider announces only its value ("0.5x, slider, 50%").
          // [semanticFormatterCallback] then supplies the human-readable value
          // as the slider's value, giving one clean node: "Time Ratio, slider,
          // 0.5x" with the increment/decrement actions intact. [accessibleName]
          // adds the disabled helper reason above; see the declaration.
          //
          // Flutter also paints [Slider.label] as the text of the floating value
          // bubble. Because that label must be the NAME, the bubble would show a
          // meaningless phrase like "Time Ratio (real:agent)" instead of the
          // selected value (it appears on discrete sliders, i.e. `divisions !=
          // null`). The value is now shown in the heading row above, so disable
          // the misleading bubble rather than style a second, wrong value cue.
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: active,
              thumbColor: active,
              inactiveTrackColor: colors.surfaceContainerHighest,
              overlayColor: active.withValues(alpha: 0.12),
              showValueIndicator: ShowValueIndicator.never,
              disabledThumbColor:
                  colors.onSurface.withValues(alpha: AppTheme.disabledContentAlpha),
              disabledActiveTrackColor: colors.onSurface.withValues(alpha: 0.12),
              disabledInactiveTrackColor:
                  colors.onSurface.withValues(alpha: 0.12),
            ),
            child: Slider(
              value: value,
              onChanged: onChanged,
              min: min,
              max: max,
              divisions: divisions,
              label: accessibleName,
              semanticFormatterCallback: (double v) =>
                  v == value ? (valueLabel ?? _percent(v)) : _percent(v),
            ),
          ),
          if (helperText != null) ...[
            ExcludeSemantics(
              child: Text(
                helperText!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Range-relative percentage used as the spoken value when [valueLabel] is
  /// absent (or while an accessibility increment/decrement previews a value
  /// other than the current one).
  String _percent(double v) =>
      '${(((v - min) / (max - min)) * 100).round()}%';
}
