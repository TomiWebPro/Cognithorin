import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';
import 'loading_indicator.dart';
import 'state_view.dart';

/// A themed, accessible **full-page** loading state.
///
/// `EmptyState`, `ErrorWithRetry` and the two shimmer skeletons cover the
/// empty, error and list-loading states, but the full-page spinner state had no
/// shared primitive: screens repeatedly hand-roll
/// `Center(child: CircularProgressIndicator())` (main.dart's boot spinner, the
/// stats/settings tab loaders, the dashboard context dialog, …). A bare
/// indicator has three defects this dept's other state widgets already fix:
///
///  * it carries **no accessible label** — a screen reader announces nothing
///    useful, so a user cannot tell the app is loading (#60);
///  * it **loops forever** under the OS "reduce motion" setting, unlike every
///    shared progress control which freezes via [AppMotion] (#473);
///  * a bare `Center` cannot grow/scroll, so a custom caption at a large OS
///    text scale (or on a short device / with the keyboard open) would clip.
///
/// [LoadingState] is the single source of truth for that state. It composes
/// two existing primitives — [StateView] (the viewport-safe scaffold that
/// keeps short content centred and grows/scrolls when it is tall) and
/// [LoadingIndicator] (one labelled live region, themed colours, a determinate
/// percentage when [value] is supplied, and the shared reduce-motion policy) —
/// so there is no new layout, colour, spacing or semantics logic to drift.
/// Its visual and spoken content is deliberately just a reconfigure of those
/// two widgets: change the policy once there and every full-page loader here
/// inherits it.
///
/// Typical use — replace a bare full-page spinner with one labelled widget:
///
/// ```dart
/// if (_loading) return const LoadingState(label: 'Loading dashboard…');
/// ```
///
/// Pass a [message] to show a visible caption beneath the spinner (the [label]
/// is always the announcement). Pass [value] for determinate work; the spoken
/// percentage is derived from the original value, so the frozen reduce-motion
/// mark never announces a fabricated progress. A linear [type] fills the
/// available width inside the page inset. For a bespoke full-page state,
/// compose [StateView] and [LoadingIndicator] directly.
///
/// Per-screen adoption remains with each owning dept (cross-referenced on
/// #60/#473); this is the authored primitive they adopt.
class LoadingState extends StatelessWidget {
  const LoadingState({
    super.key,
    this.label = 'Loading…',
    this.message,
    this.value,
    this.type = LoadingIndicatorType.circular,
    this.size = 40,
    this.strokeWidth = 4,
    this.width = double.infinity,
    this.padding = const EdgeInsets.all(AppSpacing.xl),
  }) : assert(value == null || (value >= 0 && value <= 1));

  /// The semantic announcement, e.g. 'Loading…' or 'Connecting…'. This is the
  /// single live-region label; the visual spinner/caption are excluded from
  /// the semantics tree by [LoadingIndicator].
  final String label;

  /// Optional visible caption beneath the indicator. When omitted only the
  /// indicator is drawn and [label] is semantic-only.
  final String? message;

  /// Determinate progress in the range 0..1, or `null` for an indeterminate
  /// spinner/bar. When set, [LoadingIndicator] includes a spoken percentage.
  final double? value;

  /// Circular (default) or linear indicator.
  final LoadingIndicatorType type;

  /// Diameter of a circular indicator, in logical pixels.
  final double size;

  /// Stroke thickness of a circular indicator / minimum height of a bar.
  final double strokeWidth;

  /// Width of a linear indicator (defaults to the available page width).
  final double width;

  /// Padding around the state. Defaults to the generous page-level inset from
  /// [AppSpacing], matching `EmptyState`/`ErrorWithRetry`.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return StateView(
      padding: padding,
      // LoadingIndicator supplies its own labelled live region and honours the
      // shared motion policy; zero its inner padding so the page inset above
      // is the only spacing (no double gutter) and short content stays centred.
      child: LoadingIndicator(
        label: tr(label),
        message: message,
        value: value,
        type: type,
        size: size,
        strokeWidth: strokeWidth,
        width: width,
        padding: EdgeInsets.zero,
      ),
    );
  }
}
