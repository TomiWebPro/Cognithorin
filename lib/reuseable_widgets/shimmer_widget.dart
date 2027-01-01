import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';

/// Drives every [ShimmerWidget] below it from a **single** animation controller.
///
/// A skeleton such as [DashboardShimmer] contains a dozen-plus [ShimmerWidget]s
/// per card. Before this provider each box owned its own
/// `AnimationController` + `SingleTickerProviderStateMixin` and called
/// `repeat()` in `didChangeDependencies`, so showing the dashboard loading state
/// started ~58 independent 60 fps tickers at once (13 per card × 4 cards, plus
/// the settings skeleton). Besides the needless battery/jank cost on the
/// mobile devices this app targets, every box rebuilt and reallocated its
/// gradient every frame. One ticker drives all of them here, and each box just
/// reads the shared [Animation] via [ShimmerAnimation.maybeOf].
///
/// The shared controller honours the OS "reduce motion" setting exactly once
/// (stopped under reduce motion, repeated otherwise), so [AppMotion]'s policy
/// stays a single source of truth. A [ShimmerWidget] used standalone (with no
/// ancestor provider) still owns and runs its own controller, so this is purely
/// additive — existing call sites are unaffected.
class ShimmerAnimation extends StatefulWidget {
  const ShimmerAnimation({super.key, required this.child});

  /// The single animation shared by descendant [ShimmerWidget]s, or `null` when
  /// there is no provider above (a standalone shimmer then self-animates).
  static Animation<double>? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_ShimmerAnimationScope>()
      ?.animation;

  final Widget child;

  @override
  State<ShimmerAnimation> createState() => _ShimmerAnimationState();
}

class _ShimmerAnimationState extends State<ShimmerAnimation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: AppMotion.shimmerDuration,
    );
    _animation = AppMotion.shimmerAnimation(_controller);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // One controller for the whole skeleton. didChangeDependencies re-runs when
    // the MediaQuery "disable animations" aspect changes, so a live OS toggle
    // is picked up here. AppMotion's `maybe…` lookup keeps this safe with no
    // MediaQuery ancestor.
    if (AppMotion.reduceMotion(context)) {
      if (_controller.isAnimating) _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _ShimmerAnimationScope(animation: _animation, child: widget.child);
}

class _ShimmerAnimationScope extends InheritedWidget {
  const _ShimmerAnimationScope({required this.animation, required super.child});

  final Animation<double> animation;

  @override
  bool updateShouldNotify(_ShimmerAnimationScope old) =>
      old.animation != animation;
}

class ShimmerWidget extends StatefulWidget {
  final double width;
  final double height;
  final double borderRadius;

  /// Optional announcement for assistive technology.
  ///
  /// A shimmer box is pure decoration, so by default it is hidden from the
  /// semantics tree. Aggregate loading views (see [DashboardShimmer] and
  /// [SettingsShimmer]) instead expose a single live region labelled
  /// "Loading…", which avoids one announcement per placeholder. Standalone
  /// shimmers may pass a label when they are the only loading affordance.
  final String? semanticsLabel;

  const ShimmerWidget({
    super.key,
    this.width = double.infinity,
    required this.height,
    this.borderRadius = AppSpacing.radiusSm,
    this.semanticsLabel,
  });

  @override
  State<ShimmerWidget> createState() => _ShimmerWidgetState();
}

class _ShimmerWidgetState extends State<ShimmerWidget>
    with SingleTickerProviderStateMixin {
  // Created lazily: a box inside a [ShimmerAnimation] skeleton never needs its
  // own controller/ticker, so we avoid allocating ~58 of them there. Only a
  // standalone shimmer (no provider ancestor) builds these via the getters.
  AnimationController? _ownController;
  Animation<double>? _ownAnimation;

  AnimationController get _controller => _ownController ??= AnimationController(
    vsync: this,
    duration: AppMotion.shimmerDuration,
  );

  Animation<double> get _animation =>
      _ownAnimation ??= AppMotion.shimmerAnimation(_controller);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // When a [ShimmerAnimation] ancestor exists it owns the single ticker for
    // the whole skeleton (and applies the reduce-motion policy), so this box
    // never creates its own controller at all. Standalone shimmers self-animate.
    if (ShimmerAnimation.maybeOf(context) != null) return;
    // Apply the shared motion-accessibility policy. didChangeDependencies
    // re-runs when the MediaQuery aspect changes, so toggling the setting is
    // picked up live; AppMotion's `maybe…` lookup keeps a standalone shimmer
    // safe when it has no MediaQuery ancestor.
    if (AppMotion.reduceMotion(context)) {
      if (_ownController?.isAnimating ?? false) _ownController!.stop();
    } else if (!(_ownController?.isAnimating ?? false)) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _ownController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Prefer the one animation shared by a [ShimmerAnimation] ancestor (all
    // boxes in a skeleton tick together from one controller); fall back to this
    // box's own controller when used standalone.
    final animation = ShimmerAnimation.maybeOf(context) ?? _animation;

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isLight = theme.brightness == Brightness.light;
    // Derive both stops from surface-container roles so the shimmer adapts to
    // light/dark schemes and the highlight always reads brighter than the base.
    final baseColor = isLight
        ? colors.surfaceContainerHigh
        : colors.surfaceContainerLow;
    final highlightColor = isLight
        ? colors.surfaceContainerLowest
        : colors.surfaceContainerHighest;

    // With "reduce motion" enabled, render a calm, static placeholder instead
    // of the sweeping gradient (the ticker is paused in didChangeDependencies).
    final Widget placeholder = AppMotion.reduceMotion(context)
        ? Container(
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              color: baseColor,
              borderRadius: BorderRadius.circular(widget.borderRadius),
            ),
          )
        : AnimatedBuilder(
            animation: animation,
            builder: (context, child) {
              return Container(
                width: widget.width,
                height: widget.height,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(widget.borderRadius),
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [baseColor, highlightColor, baseColor],
                    stops: [
                      animation.value.clamp(0.0, 1.0),
                      (animation.value + 0.3).clamp(0.0, 1.0),
                      (animation.value + 0.6).clamp(0.0, 1.0),
                    ],
                  ),
                ),
              );
            },
          );

    // The shimmer geometry carries no meaning on its own, so keep it out of
    // the semantics tree and surface at most one coherent announcement.
    final label = widget.semanticsLabel;
    if (label == null) return ExcludeSemantics(child: placeholder);

    return Semantics(
      container: true,
      liveRegion: true,
      label: label,
      child: ExcludeSemantics(child: placeholder),
    );
  }
}

/// Skeleton placeholder for the dashboard's loading state.
///
/// Its gutters, gaps and radii come from [AppSpacing] (not hand-rolled pixel
/// literals), so the loading scaffold shares the same spacing rhythm as the
/// real cards that replace it. Only the intrinsic shape geometry of each
/// placeholder line/block is left as literal sizes.
class DashboardShimmer extends StatelessWidget {
  const DashboardShimmer({super.key});

  @override
  Widget build(BuildContext context) {
    return ShimmerAnimation(
      // One ticker drives every placeholder box in this skeleton instead of
      // one ticker per box (see [ShimmerAnimation]).
      child: Semantics(
        container: true,
        liveRegion: true,
        label: tr('Loading dashboard…'),
        child: ExcludeSemantics(
          child: ListView.builder(
            padding: const EdgeInsets.only(
              top: AppSpacing.xs,
              bottom: AppSpacing.lg,
            ),
            itemCount: 4,
            itemBuilder: (context, index) {
              return Card(
                margin: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: 6,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
                ),
                child: Padding(
                  padding: AppSpacing.padding,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const ShimmerWidget(
                            width: 10,
                            height: 10,
                            borderRadius: 5,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: ShimmerWidget(height: 18, borderRadius: 4),
                          ),
                          ShimmerWidget(width: 60, height: 22, borderRadius: 8),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const ShimmerWidget(height: 14, borderRadius: 4),
                      const SizedBox(height: 2),
                      const ShimmerWidget(
                        width: 120,
                        height: 12,
                        borderRadius: 4,
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      const Divider(height: AppSpacing.xs),
                      Row(
                        children: [
                          _miniChipShimmer(),
                          const SizedBox(width: AppSpacing.sm),
                          _miniChipShimmer(),
                          const SizedBox(width: AppSpacing.sm),
                          _miniChipShimmer(),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          ShimmerWidget(
                            width: 32,
                            height: 32,
                            borderRadius: AppSpacing.radiusLg,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          ShimmerWidget(
                            width: 32,
                            height: 32,
                            borderRadius: AppSpacing.radiusLg,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _miniChipShimmer() {
    return const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ShimmerWidget(width: 14, height: 14, borderRadius: 7),
        SizedBox(width: AppSpacing.xxs),
        ShimmerWidget(width: 20, height: 12, borderRadius: 4),
      ],
    );
  }
}

/// Skeleton placeholder for the settings' loading state.
///
/// As with [DashboardShimmer], padding/gaps use [AppSpacing] tokens so the
/// placeholder keeps the app's spacing rhythm at any OS text scale.
///
/// The fixed-height rows are wrapped in a [SingleChildScrollView] so the
/// skeleton is viewport-safe: a short viewport (a landscape phone, a split
/// screen, or a small desktop/web window) gives the body less height than the
/// five rows need, and a bare [Column] there threw a `RenderFlex` overflow and
/// clipped the lower placeholders. [DashboardShimmer] already scrolls (it uses
/// a `ListView.builder`); this keeps the two skeletons consistent. Scrolling is
/// purely layout — the one "Loading settings…" live region and the
/// decorative-only [ExcludeSemantics] treatment are unchanged.
class SettingsShimmer extends StatelessWidget {
  const SettingsShimmer({super.key});

  @override
  Widget build(BuildContext context) {
    return ShimmerAnimation(
      // One ticker drives every placeholder box in this skeleton instead of
      // one ticker per box (see [ShimmerAnimation]).
      child: Semantics(
        container: true,
        liveRegion: true,
        label: tr('Loading settings…'),
        child: const ExcludeSemantics(
          // Keep the top-aligned layout but let it scroll when the viewport is
          // shorter than the skeleton (see the class doc). Moving the page inset
          // from a Padding to the scroll view's padding keeps it with the
          // content so it still scrolls into view at the bottom.
          child: SingleChildScrollView(
            padding: AppSpacing.padding,
            child: Column(
              children: [
                ShimmerWidget(height: 14, borderRadius: 4),
                SizedBox(height: AppSpacing.lg),
                ShimmerWidget(height: 60, borderRadius: AppSpacing.radiusMd),
                SizedBox(height: AppSpacing.sm),
                ShimmerWidget(height: 60, borderRadius: AppSpacing.radiusMd),
                SizedBox(height: AppSpacing.sm),
                ShimmerWidget(height: 60, borderRadius: AppSpacing.radiusMd),
                SizedBox(height: AppSpacing.sm),
                ShimmerWidget(height: 60, borderRadius: AppSpacing.radiusMd),
                SizedBox(height: AppSpacing.sm),
                ShimmerWidget(height: 60, borderRadius: AppSpacing.radiusMd),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
