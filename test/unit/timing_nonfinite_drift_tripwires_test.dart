/// Hermetic tripwires for two drifted-timing bugs whose fixes live on sibling
/// branches but are not merged into this branch:
///   * `2c0437d` (fe-flow) — clamp non-finite timing percentages in the legend;
///   * `93d9a99` (fe-flow) — guard the idle duration against non-finite values.
///
/// Today `TimingBreakdown` computes `generatingPct`/`harnessPct`/`waitPct` as
/// `component / total * 100` with no clamp, and builds `idleLabel` via
/// `_fmtMs(total - generating - harness)` with no finite guard. A drifted
/// backend payload — a component larger than the total, or an overflowing
/// `1e400` that `jsonDecode` turns into `double.infinity` — therefore renders
/// "200.0%", "Infinity%", "NaNms" or "Infinitym" in the stats legend.
/// `idlePct` *is* clamped and stays finite: that asymmetry is part of the
/// locked contract.
///
/// These tests lock the CURRENT behaviour. Once a fix lands, invert the
/// expectations to the clamped/finite values. See UX-REVIEW.md, "Drifted
/// timing payloads overflow the legend percentages and idle label".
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
      // The idle *label* is not clamped: remainingMs is negative here.
      expect(timing.remainingMs, -1500.0);
      expect(timing.idleLabel, '-1500ms');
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
    test('inf - inf yields NaNms', () {
      final timing = TimingBreakdown.fromJson(jsonDecode(
            '{"generating_ms":1e400,"total_ms":1e400,"runs":1}',
          ) as Map<String, dynamic>);

      expect(timing.remainingMs.isNaN, isTrue);
      expect(timing.idleLabel, 'NaNms');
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
