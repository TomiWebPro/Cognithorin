/// Hermetic tripwires for two drifted-timing guards that landed with the
/// merged branches:
///   * component percentages still render unbounded (only `idlePct` clamps);
///   * the idle duration now matches `idlePct` accounting and clamps at zero,
///     so overbooked or non-finite rows render `0ms` instead of a negative,
///     `NaNms` or `Infinitym` label.
///
/// `idlePct` *is* clamped and stays finite: that symmetry with `remainingMs`
/// is part of the locked contract.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('unbounded component percentages', () {
    test('a component larger than the total renders over 100 percent', () {
      final timing = TimingBreakdown(
        generatingMs: 2000,
        harnessMs: 500,
        waitRequestedMs: 0,
        totalMs: 1000,
      );

      expect(timing.generatingPct, 200.0);
      expect(timing.harnessPct, 50.0);
      // idlePct is clamped, so it stays at 0 even while the others overflow.
      expect(timing.idlePct, 0);
      // The idle *duration* is clamped too: it can never go negative.
      expect(timing.remainingMs, 0.0);
      expect(timing.idleLabel, '0ms');
    });

    test('an infinite component yields an Infinity percentage and label', () {
      final timing = TimingBreakdown.fromJson(jsonDecode(
            '{"generating_ms":1e400,"total_ms":1000,"runs":1}',
          ) as Map<String, dynamic>);

      expect(timing.generatingMs, double.infinity);
      expect(timing.generatingPct, double.infinity);
      // StatsScreen formats the percentage with toStringAsFixed(1).
      expect(timing.generatingPct.toStringAsFixed(1), 'Infinity');
      expect(timing.generatingLabel, 'Infinitym');
      // idlePct is still finite because totalMs > 0 (its clamp absorbs it).
      expect(timing.idlePct, 0);
    });
  });

  group('non-finite idle label', () {
    test('inf - inf clamps to zero instead of NaNms', () {
      final timing = TimingBreakdown.fromJson(jsonDecode(
            '{"generating_ms":1e400,"total_ms":1e400,"runs":1}',
          ) as Map<String, dynamic>);

      // NaN is not > 0, so the clamp absorbs it exactly like idlePct does.
      expect(timing.remainingMs.isNaN, isFalse);
      expect(timing.remainingMs, 0.0);
      expect(timing.idleLabel, '0ms');
    });

    test('an infinite total with finite components yields Infinitym', () {
      final timing = TimingBreakdown.fromJson(jsonDecode(
            '{"generating_ms":10,"harness_ms":5,"total_ms":1e400,"runs":1}',
          ) as Map<String, dynamic>);

      expect(timing.remainingMs, double.infinity);
      expect(timing.idleLabel, 'Infinitym');
    });
  });
}
