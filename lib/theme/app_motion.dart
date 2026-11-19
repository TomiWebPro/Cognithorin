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
}
