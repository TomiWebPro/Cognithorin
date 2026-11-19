import 'package:flutter/material.dart';

/// Shared spatial design tokens.
///
/// Screens in this app hand-roll padding and sizing (`EdgeInsets.all(16)`,
/// `SizedBox(height: 8)`, …), which lets spacing drift between features.
/// Reference these tokens instead so the app has one consistent rhythm and a
/// single change propagates everywhere.
abstract final class AppSpacing {
  /// 4dp — the base grid unit.
  static const double xxs = 4;

  /// 8dp — tight spacing between related elements.
  static const double xs = 8;

  /// 12dp — spacing between compact controls.
  static const double sm = 12;

  /// 16dp — the default gutter and card padding.
  static const double md = 16;

  /// 24dp — spacing between sections.
  static const double lg = 24;

  /// 32dp — generous separation between page-level sections.
  static const double xl = 32;

  /// 20dp — vertical gap between a full-page state's message block and its
  /// recovery action.
  ///
  /// The established rhythm in the shared state views (`EmptyState` and
  /// `ErrorWithRetry`), which used to hardcode `SizedBox(height: 20)` in each
  /// file. Named here so the gap stays consistent and is expressed as an
  /// [AppSpacing] token like every other space in the design system.
  static const double actionGap = 20;

  /// Minimum touch-target size required by Material 3 and WCAG 2.5.8.
  ///
  /// Any interactive icon/text control should be at least this wide and tall.
  static const double tapTarget = 48;

  /// Small corner radius for chips, text fields and small surfaces.
  static const double radiusSm = 8;

  /// Medium corner radius for buttons and list cards.
  static const double radiusMd = 12;

  /// Large corner radius for cards and sheets.
  static const double radiusLg = 16;

  /// Standard page / card inset.
  static const EdgeInsets padding = EdgeInsets.all(md);

  /// List tile padding: normal gutter, tighter vertical rhythm.
  static const EdgeInsets tile =
      EdgeInsets.symmetric(horizontal: md, vertical: xs);

  /// A reusable medium vertical gap between list items or form fields.
  static const SizedBox gap = SizedBox(height: md);

  /// A reusable small vertical gap between tightly related elements.
  static const SizedBox gapSmall = SizedBox(height: xs);
}
