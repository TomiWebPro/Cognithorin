import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';
import 'shimmer_widget.dart';

/// A viewport-safe, single-ticker, labelled skeleton for a plain list of
/// placeholder rows.
///
/// Screens with a simple "N identical rows" loading state kept hand-rolling it
/// as a bare `Padding` + `Column` of [ShimmerWidget]s (e.g. the Apps tab's
/// `_loading && _apps.isEmpty` branch). That has three defects the dept's other
/// loading states already fix:
///
///  * a fixed-height `Column` has no height bound, so on a short viewport (a
///    landscape/compact phone, split-screen, or a small desktop/web window) it
///    throws a `RenderFlex` overflow and clips its lower rows with no way to
///    scroll to them — the same defect class fixed for `SettingsShimmer` in the
///    loading view's own widget;
///  * each standalone [ShimmerWidget] allocates its own `AnimationController`
///    and 60 fps ticker, so an N-row skeleton starts N tickers instead of one;
///  * the boxes carry no live region, so assistive technology announces nothing
///    while the list loads.
///
/// [ShimmerList] packages the correct layout once:
///
///  * a [SingleChildScrollView] with the standard page inset lets a tall
///    skeleton scroll instead of overflowing, while a short one keeps its
///    top-aligned position;
///  * one [ShimmerAnimation] drives every row from a single ticker, honouring
///    the shared reduce-motion policy;
///  * one labelled `Semantics(container: true, liveRegion: true)` node announces
///    the wait (the decorative rows stay [ExcludeSemantics]-wrapped);
///  * geometry and colour come from [AppSpacing] and the ambient [ColorScheme],
///    so the skeleton keeps the app's rhythm and reads correctly in dark mode.
///
/// Typical use — replace a hand-rolled shimmer column with one primitive:
///
/// ```dart
/// if (_loading && _apps.isEmpty)
///   const ShimmerList(itemCount: 3, itemHeight: 120, label: 'Loading apps…');
/// ```
///
/// Per-screen adoption remains with each owning dept; this is the authored,
/// viewport-safe primitive those sites adopt.
class ShimmerList extends StatelessWidget {
  const ShimmerList({
    super.key,
    this.itemCount = 3,
    this.itemHeight = 60,
    this.itemGap = AppSpacing.sm,
    this.label = 'Loading…',
    this.padding = AppSpacing.padding,
    this.borderRadius = AppSpacing.radiusMd,
  })  : assert(itemCount > 0, 'itemCount must be positive'),
        assert(itemHeight > 0, 'itemHeight must be positive'),
        assert(itemGap >= 0, 'itemGap must not be negative');

  /// Number of placeholder rows to show.
  final int itemCount;

  /// Height of each placeholder row, in logical pixels.
  final double itemHeight;

  /// Vertical gap between consecutive rows.
  final double itemGap;

  /// The single phrase announced by the live region while loading, e.g.
  /// 'Loading apps…'.
  final String label;

  /// Padding around the whole skeleton. Defaults to the standard page inset so
  /// the gutter scrolls with the content on a short viewport.
  final EdgeInsetsGeometry padding;

  /// Corner radius of each placeholder row.
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    return ShimmerAnimation(
      // One ticker drives every row (see ShimmerAnimation).
      child: Semantics(
        container: true,
        liveRegion: true,
        label: tr(label),
        child: ExcludeSemantics(
          // Scroll rather than overflow when the rows are taller than the
          // viewport; the inset lives on the scroll view so it scrolls with the
          // content instead of adding phantom space outside the scroll extent.
          child: SingleChildScrollView(
            padding: padding,
            child: Column(
              children: [
                for (var i = 0; i < itemCount; i++) ...[
                  if (i > 0) SizedBox(height: itemGap),
                  ShimmerWidget(height: itemHeight, borderRadius: borderRadius),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
