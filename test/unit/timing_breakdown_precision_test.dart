import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// `models_test.dart` locks the representative `TimingBreakdown` values and
/// the label/percentage mismatch (see UX-REVIEW.md, "Timing label/percentage
/// mismatch"). It does not pin the exact thresholds where `_fmtMs` switches
/// units, the rounding it applies inside the millisecond band, or the clamp
/// extremes of `idlePct`. Those are the contracts these tests lock: the stats
/// screen renders these strings verbatim, so a one-digit change in a boundary
/// is a visible regression even though every line stays covered.
void main() {
  group('TimingBreakdown._fmtMs unit boundaries', () {
    test('the ms band rounds to whole milliseconds, not seconds', () {
      expect(TimingBreakdown(generatingMs: 0).generatingLabel, '0ms');
      expect(TimingBreakdown(generatingMs: 999).generatingLabel, '999ms');
      // 999.6 rounds up to "1000ms" rather than entering the seconds band:
      // the band is chosen on the raw value, before toStringAsFixed(0).
      expect(TimingBreakdown(generatingMs: 999.6).generatingLabel, '1000ms');
    });

    test('the seconds band starts exactly at 1000ms and keeps one decimal', () {
      expect(TimingBreakdown(totalMs: 1000).totalLabel, '1.0s');
      expect(TimingBreakdown(totalMs: 1004).totalLabel, '1.0s');
      expect(TimingBreakdown(totalMs: 1500).totalLabel, '1.5s');
      expect(TimingBreakdown(totalMs: 59999).totalLabel, '60.0s');
    });

    test('the minute band starts exactly at 60000ms', () {
      expect(TimingBreakdown(totalMs: 60000).totalLabel, '1.0m');
      expect(TimingBreakdown(totalMs: 65000).totalLabel, '1.1m');
      expect(TimingBreakdown(totalMs: 3600000).totalLabel, '60.0m');
    });

    test('negative values are formatted without clamping', () {
      // Backend timing values should be non-negative, but _fmtMs has no
      // guard: a negative drift is shown verbatim with its sign.
      expect(TimingBreakdown(harnessMs: -5).harnessLabel, '-5ms');
      // Both band checks are `>=`, so a negative value can never reach the
      // seconds/minutes branches — it is rendered in the ms band verbatim.
      expect(TimingBreakdown(totalMs: -1500).totalLabel, '-1500ms');
    });
  });

  group('TimingBreakdown.idlePct clamp extremes', () {
    test('overbooked timings clamp idle to 0 percent', () {
      final timing = TimingBreakdown(
        generatingMs: 600,
        harnessMs: 300,
        waitRequestedMs: 200,
        totalMs: 1000,
      );
      expect(timing.idlePct, 0);
    });

    test('negative components clamp idle to 100 percent', () {
      // remainingMs/idlePct share the same total-based formulas. A negative
      // generating component makes `accounted` smaller than total, pushing
      // the ratio above 1; the clamp folds that back to a full idle bar.
      final timing = TimingBreakdown(
        generatingMs: -200,
        harnessMs: 0,
        waitRequestedMs: 0,
        totalMs: 1000,
      );
      expect(timing.idlePct, 100);
      expect(timing.remainingMs, 1200.0);
    });

    test('component percentages are not clamped, unlike idlePct', () {
      // generatingPct/harnessPct/waitPct are raw component/total ratios with
      // no clamp; only idlePct is clamped. A negative backend component thus
      // renders a negative percentage in the stats legend. Pin the asymmetry
      // so a blanket clamp on all four getters cannot slip in silently.
      final timing = TimingBreakdown(generatingMs: -200, totalMs: 1000);
      expect(timing.generatingPct, -20.0);
      expect(timing.harnessPct, 0.0);
      expect(timing.waitPct, 0.0);
      expect(timing.idlePct, 100);
    });

    test('a non-positive total yields 0 percent for every derived field', () {
      final zero = TimingBreakdown.fromJson({});
      expect(zero.idlePct, 0);
      expect(zero.generatingPct, 0);
      expect(zero.harnessPct, 0);
      expect(zero.waitPct, 0);

      final negative = TimingBreakdown(
        generatingMs: 100,
        totalMs: -1,
      );
      expect(negative.idlePct, 0);
      expect(negative.generatingPct, 0);
    });
  });

  group('TimingBreakdown wire coercion tripwires', () {
    test('integer JSON fields are widened to doubles', () async {
      final timing = TimingBreakdown.fromJson(jsonDecode(
            '{"generating_ms":250,"harness_ms":100,"wait_requested_ms":50,'
            '"total_ms":1000,"runs":3}',
          ) as Map<String, dynamic>);

      expect(timing.generatingMs, 250.0);
      expect(timing.harnessMs, 100.0);
      expect(timing.waitRequestedMs, 50.0);
      expect(timing.totalMs, 1000.0);
      expect(timing.runs, 3);
      expect(timing.totalLabel, '1.0s');
    });

    test('stringified numeric fields throw on the strict num cast', () {
      // Other model readers in the suite have coercion tripwires; the timing
      // reader is strict. Lock that asymmetry so a future coercion pass has
      // to update this expectation deliberately.
      expect(
        () => TimingBreakdown.fromJson({'total_ms': '1000'}),
        throwsA(isA<TypeError>()),
      );
      expect(
        () => TimingBreakdown.fromJson({'generating_ms': '250'}),
        throwsA(isA<TypeError>()),
      );
    });

    test('a non-integer runs value throws on the strict int cast', () {
      expect(
        () => TimingBreakdown.fromJson({'runs': 3.5}),
        throwsA(isA<TypeError>()),
      );
    });
  });
}
