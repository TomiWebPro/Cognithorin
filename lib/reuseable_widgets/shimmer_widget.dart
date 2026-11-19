import 'package:flutter/material.dart';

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
    this.borderRadius = 8,
    this.semanticsLabel,
  });

  @override
  State<ShimmerWidget> createState() => _ShimmerWidgetState();
}

class _ShimmerWidgetState extends State<ShimmerWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
    _animation = Tween<double>(begin: -1.0, end: 2.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOutSine),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Honour the OS "reduce motion" setting. This also re-runs when the
    // MediaQuery aspect changes, so toggling the setting is picked up live.
    // Use the `maybe…` form (with a safe fallback) so a standalone shimmer does
    // not assert when it has no MediaQuery ancestor, matching LoadingIndicator.
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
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
  Widget build(BuildContext context) {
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
    final Widget placeholder =
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
        ? Container(
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              color: baseColor,
              borderRadius: BorderRadius.circular(widget.borderRadius),
            ),
          )
        : AnimatedBuilder(
            animation: _animation,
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
                      _animation.value.clamp(0.0, 1.0),
                      (_animation.value + 0.3).clamp(0.0, 1.0),
                      (_animation.value + 0.6).clamp(0.0, 1.0),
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

class DashboardShimmer extends StatelessWidget {
  const DashboardShimmer({super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Loading dashboard…',
      child: ExcludeSemantics(
        child: ListView.builder(
          padding: const EdgeInsets.only(top: 8, bottom: 24),
          itemCount: 4,
          itemBuilder: (context, index) {
            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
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
                    const SizedBox(height: 12),
                    const Divider(height: 8),
                    Row(
                      children: [
                        _miniChipShimmer(),
                        const SizedBox(width: 12),
                        _miniChipShimmer(),
                        const SizedBox(width: 12),
                        _miniChipShimmer(),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        ShimmerWidget(width: 32, height: 32, borderRadius: 16),
                        const SizedBox(width: 8),
                        ShimmerWidget(width: 32, height: 32, borderRadius: 16),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _miniChipShimmer() {
    return const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ShimmerWidget(width: 14, height: 14, borderRadius: 7),
        SizedBox(width: 4),
        ShimmerWidget(width: 20, height: 12, borderRadius: 4),
      ],
    );
  }
}

class SettingsShimmer extends StatelessWidget {
  const SettingsShimmer({super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Loading settings…',
      child: const ExcludeSemantics(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Column(
            children: [
              ShimmerWidget(height: 14, borderRadius: 4),
              SizedBox(height: 24),
              ShimmerWidget(height: 60, borderRadius: 12),
              SizedBox(height: 12),
              ShimmerWidget(height: 60, borderRadius: 12),
              SizedBox(height: 12),
              ShimmerWidget(height: 60, borderRadius: 12),
              SizedBox(height: 12),
              ShimmerWidget(height: 60, borderRadius: 12),
              SizedBox(height: 12),
              ShimmerWidget(height: 60, borderRadius: 12),
            ],
          ),
        ),
      ),
    );
  }
}
