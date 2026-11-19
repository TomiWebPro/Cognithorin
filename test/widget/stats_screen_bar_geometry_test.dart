/// Locks the geometry of the StatsScreen bar painters — the one piece of
/// dashboard rendering that had no coverage. Text values are asserted in
/// `stats_screen_test.dart`, but the three token bars and the timing stack are
/// drawn by private `CustomPainter`s whose sizes were never checked.
///
/// The token bars are currently scaled against `max(input, output)`, so the
/// "Total" bar (`input + output`) always exceeds 1.0 and is clamped to a full
/// track. This is a known app bug (UX-REVIEW.md, "Stats Total token bar always
/// renders 100%" — already fixed on the sibling `build/fe-flow` branch but not
/// merged here). These tests lock the current observable geometry as a
/// tripwire: when that fix lands, update the three token-bar expectations to
/// the new `input/total`, `output/total`, `1.0` values described in UX-REVIEW.
///
/// All HTTP is routed through [FakeHttp]; painters are driven with an in-memory
/// [RecordingCanvas], so no real canvas, socket or animation clock is touched.
library;

import 'package:cognithor_frontend/dashboard/stats_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// A canvas that records the rounded rectangles a painter actually draws,
/// letting tests assert painted widths rather than just internal fields.
/// [Canvas] is an abstract class with a factory constructor, so it cannot be
/// subclassed; `noSuchMethod` forwarders satisfy the rest of its large API.
class RecordingCanvas implements Canvas {
  final List<RRect> rects = <RRect>[];

  @override
  void drawRRect(RRect rrect, Paint paint) => rects.add(rrect);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Map<String, dynamic> _tokens(int input, int output) => {
      'input_tokens': input,
      'output_tokens': output,
      'cost': 0.1,
      'runs': 3,
    };

Map<String, dynamic> _timing(
  double gen,
  double harness,
  double wait,
  double total,
) =>
    {
      'generating_ms': gen,
      'harness_ms': harness,
      'wait_requested_ms': wait,
      'total_ms': total,
      'runs': 7,
    };

/// 24h is asymmetric (input 1500, output 500) so the Total bar exposes the
/// clamp bug; 1h is an all-zero period that drives the "no bar" branch.
Map<String, dynamic> _tokensPayload() => {
      'periods': {
        '24h': _tokens(1500, 500),
        '1h': _tokens(0, 0),
      },
    };

Map<String, dynamic> _timingPayload() => {
      'periods': {
        '24h': _timing(200, 100, 300, 1000), // 20/10/30/40 percent
        '1h': _timing(0, 0, 0, 0),
      },
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> loadStats(WidgetTester tester) async {
    fake.jsonGet('/stats/tokens', _tokensPayload());
    fake.jsonGet('/stats/timing', _timingPayload());
    fake.jsonGet('/stats/tokens/by-agent', {'agents': {}});
    await tester.binding.setSurfaceSize(const Size(1200, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(home: StatsScreen(apiClient: apiClient)),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    });
  }

  /// A `Card`'s `Material` adds an extra `CustomPaint` with a null painter for
  /// its ink layer, so filter those out to get only the real bars.
  Finder realPainters(int cardIndex) => find.descendant(
        of: find.byType(Card).at(cardIndex),
        matching: find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter != null,
        ),
      );

  /// The [index]-th bar painter inside the token card (0=Input, 1=Output,
  /// 2=Total). Read fields off the private painter type via `dynamic`.
  CustomPainter tokenPainter(WidgetTester tester, int index) =>
      tester.widget<CustomPaint>(realPainters(0).at(index)).painter!;

  CustomPainter timingPainter(WidgetTester tester) =>
      tester.widget<CustomPaint>(realPainters(1)).painter!;

  /// Record the rectangles a painter draws into a 100px-wide track.
  List<RRect> paintRects(CustomPainter painter, Size size) {
    final canvas = RecordingCanvas();
    painter.paint(canvas, size);
    return canvas.rects;
  }

  group('token bar geometry', () {
    testWidgets('input/output are scaled against max and Total is clamped '
        'to a full track', (tester) async {
      await loadStats(tester);

      final input = tokenPainter(tester, 0) as dynamic;
      final output = tokenPainter(tester, 1) as dynamic;
      final total = tokenPainter(tester, 2) as dynamic;

      // Exact fractions: maxVal = max(1500, 500) = 1500.
      expect(input.pct, 1.0);
      expect(output.pct, closeTo(1 / 3, 1e-12));
      // Total = 2000 / 1500 > 1 — the shape of the documented bug.
      expect(total.pct, closeTo(4 / 3, 1e-12));

      // Background track + coloured fill for each bar. The fill widths are
      // `pct.clamp(0, 1)`, so the Total bar paints a full 100px track despite
      // its 1.33 ratio. The sibling fe-flow fix will make it exactly 100px too
      // (via pct == 1.0) but shrink Input to 75px and Output to 25px.
      final inputRects = paintRects(input as CustomPainter, const Size(100, 14));
      expect(inputRects, hasLength(2));
      expect(inputRects[0].width, 100);
      expect(inputRects[1].width, closeTo(100, 1e-9));

      final outputRects =
          paintRects(output as CustomPainter, const Size(100, 14));
      expect(outputRects, hasLength(2));
      expect(outputRects[1].width, closeTo(100 / 3, 1e-9));

      final totalRects = paintRects(total as CustomPainter, const Size(100, 14));
      expect(totalRects, hasLength(2));
      expect(totalRects[1].width, closeTo(100, 1e-9));
    });

    testWidgets('an all-zero period draws only the background tracks',
        (tester) async {
      await loadStats(tester);

      await tester.tap(find.widgetWithText(FilterChip, '1H'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      for (var i = 0; i < 3; i++) {
        final painter = tokenPainter(tester, i) as dynamic;
        expect(painter.pct, 0.0);
        // `pct <= 0` returns early: no coloured fill rectangle is drawn.
        expect(paintRects(painter as CustomPainter, const Size(100, 14)),
            hasLength(1));
      }
    });
  });

  group('timing stack geometry', () {
    testWidgets('segments are normalized fractions of the four percentages',
        (tester) async {
      await loadStats(tester);

      final painter = timingPainter(tester) as dynamic;
      // generating/harness/wait/idle percentages are 20/10/30/40, passed to
      // the painter as fractions.
      expect(painter.genPct, closeTo(0.2, 1e-12));
      expect(painter.harnessPct, closeTo(0.1, 1e-12));
      expect(painter.waitPct, closeTo(0.3, 1e-12));
      expect(painter.idlePct, closeTo(0.4, 1e-12));

      // total == 1.0, so each segment keeps its share; the rectangles are laid
      // out left-to-right with no gaps.
      final rects = paintRects(painter as CustomPainter, const Size(100, 20));
      expect(rects, hasLength(4));
      expect(rects.map((r) => r.left), [0, 20, 30, 60]);
      expect(rects.map((r) => r.width), [20, 10, 30, 40]);
    });

    testWidgets('an all-zero period draws a single empty stack track',
        (tester) async {
      await loadStats(tester);

      await tester.tap(find.widgetWithText(FilterChip, '1H'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      final painter = timingPainter(tester) as dynamic;
      expect(painter.genPct, 0.0);
      expect(painter.harnessPct, 0.0);
      expect(painter.waitPct, 0.0);
      expect(painter.idlePct, 0.0);

      // total <= 0 branch: one grey background rect spanning the whole track.
      final rects = paintRects(painter as CustomPainter, const Size(100, 20));
      expect(rects, hasLength(1));
      expect(rects.single.width, 100);
    });
  });
}
