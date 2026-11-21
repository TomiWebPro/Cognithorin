import 'package:flutter/material.dart';

/// Centralised motion-accessibility policy for the design system.
///
/// Several shared controls show an *indeterminate* spinner or shimmer while
/// work is in flight: `LoadingIndicator`, `LoadingButton`, `StatusBanner` and
/// `ShimmerWidget`. Each must freeze that endless animation into a calm,
/// static mark when the OS "reduce motion" setting is on, while determinate
/// progress is always drawn at its exact value. That policy — and the frozen
/// mark's value — used to be duplicated in every widget, so the same class of
/// bug had to be fixed more than once (passes 28 and 29). Keeping one source of
/// truth here means a future change is made once and propagates everywhere.
///
/// The shimmer sweep spec (duration, tween range and curve) is centralised here
/// too: `ShimmerAnimation` (the shared skeleton ticker) and the standalone
/// `ShimmerWidget` fallback must sweep identically, and used to duplicate the
/// same three literals, so tuning the sweep only needed changing in two places.
abstract final class AppMotion {
  /// The frozen "in progress" mark drawn in place of an indeterminate
  /// spinner/bar under reduce-motion. Deliberately not 0 or 1: it reads as
  /// "work ongoing" without claiming a real percentage. Callers keep their
  /// spoken label/percentage unchanged, so no false progress is announced.
  static const double frozenProgress = 0.35;

  /// Whether the user has asked the OS to reduce motion.
  ///
  /// Uses the `maybe…` form with a safe `false` fallback so a widget stays
  /// usable in isolation (e.g. a bare widget test with no [MediaQuery]
  /// ancestor) and simply animates when there is no setting to consult.
  static bool reduceMotion(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// Resolves the progress value a control should draw under the shared policy.
  ///
  /// * determinate progress ([value] != null) is always returned unchanged;
  /// * indeterminate progress ([value] == null) becomes [frozenProgress] only
  ///   when [reduceMotion] is true, otherwise it stays null (animate normally).
  ///
  /// Callers must still derive any spoken percentage from their *original*
  /// [value], not the returned mark, so the frozen glyph never announces a
  /// fabricated value.
  static double? resolvedProgress(BuildContext context, double? value) =>
      value == null && reduceMotion(context) ? frozenProgress : value;

  /// Duration of one full shimmer sweep.
  ///
  /// Shared by the `ShimmerAnimation` skeleton ticker and the standalone
  /// `ShimmerWidget` fallback so a speed tune is made once, not twice.
  static const Duration shimmerDuration = Duration(milliseconds: 1500);

  // The sweep's tween range and easing are an implementation detail of
  // shimmerAnimation; kept private so the single public entry point is the
  // only way to build a shimmer animation.
  static const double _shimmerSweepBegin = -1.0;
  static const double _shimmerSweepEnd = 2.0;

  /// Builds the shimmer sweep animation driven by [controller].
  ///
  /// Used by both the shared skeleton ticker and the standalone fallback so the
  /// time/range/curve cannot drift between them. The caller owns and disposes
  /// the controller and decides whether/when to run it (including applying
  /// [reduceMotion]); this only fixes the animation's shape.
  static Animation<double> shimmerAnimation(AnimationController controller) =>
      Tween<double>(begin: _shimmerSweepBegin, end: _shimmerSweepEnd).animate(
        CurvedAnimation(parent: controller, curve: Curves.easeInOutSine),
      );
}
