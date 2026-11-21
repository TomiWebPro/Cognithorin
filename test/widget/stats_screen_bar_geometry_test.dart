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
import 'package:cognithor_frontend/services/backend_service.dart';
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

/// A timing payload with a single populated period. Lets a test choose which
/// of the four slots are zero so the painter's last-visible-segment and
/// first-visible-segment geometry can be driven through the real widget.
Map<String, dynamic> _timingPeriod(
  double gen,
  double harness,
  double wait,
  double total,
) =>
    {'periods': {'24h': _timing(gen, harness, wait, total)}};

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    // The merged screens guard every fetch with a committed-session check
    // that requires an authenticated client (JWT is in-memory only).
    apiClient.setToken('test-jwt');
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> loadStats(
    WidgetTester tester, {
    Map<String, dynamic>? timingPayload,
  }) async {
    fake.jsonGet('/stats/tokens', _tokensPayload());
    fake.jsonGet('/stats/timing', timingPayload ?? _timingPayload());
    fake.jsonGet('/stats/tokens/by-agent', {'agents': {}});
    await tester.binding.setSurfaceSize(const Size(1200, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(home: StatsScreen(apiClient: apiClient, backendService: BackendConnectionService())),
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

      // All three bars are scaled against the same total (2000): Input shows
      // its 1500/2000 share, Output its 500/2000 share, and Total fills the
      // track as the reference amount.
      expect(input.pct, closeTo(0.75, 1e-12));
      expect(output.pct, closeTo(0.25, 1e-12));
      expect(total.pct, 1.0);

      // Background track + coloured fill for each bar. The fill widths follow
      // the shares above on a 100px track.
      final inputRects = paintRects(input as CustomPainter, const Size(100, 14));
      expect(inputRects, hasLength(2));
      expect(inputRects[0].width, 100);
      expect(inputRects[1].width, closeTo(75, 1e-9));

      final outputRects =
          paintRects(output as CustomPainter, const Size(100, 14));
      expect(outputRects, hasLength(2));
      expect(outputRects[1].width, closeTo(25, 1e-9));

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

    testWidgets('trailing zero slots make the last visible segment the '
        'rounded end cap', (tester) async {
      // Generating + harness only. `waitRequestedMs` is 0 and `idlePct`
      // clamps to 0, so the painter is handed (2/3, 1/3, 0, 0). Harness is not
      // the literal last slot (idle is), but `_remainingIsZero` must still
      // treat it as the last visible segment and round its trailing edge.
      await loadStats(
        tester,
        timingPayload: _timingPeriod(200, 100, 0, 300),
      );

      final painter = timingPainter(tester) as dynamic;
      expect(painter.genPct, closeTo(2 / 3, 1e-12));
      expect(painter.harnessPct, closeTo(1 / 3, 1e-12));
      expect(painter.waitPct, 0.0);
      expect(painter.idlePct, 0.0);

      final rects = paintRects(painter as CustomPainter, const Size(100, 20));
      expect(rects, hasLength(2));
      // Only the two positive slots are painted, laid out left to right.
      expect(rects[0].left, 0);
      expect(rects[0].width, closeTo(200 / 3, 1e-9));
      expect(rects[1].left, closeTo(200 / 3, 1e-9));
      expect(rects[1].width, closeTo(100 / 3, 1e-9));

      // Generating is the first visible slot: an elliptical(6, 6) radius ->
      // rounded on both axes.
      expect(rects[0].tlRadius.x, 6);
      expect(rects[0].tlRadius.y, 6);
      // Harness is the last visible slot: elliptical(0, 6), i.e. the
      // horizontal radius collapses while the vertical one stays at 6.
      expect(rects[1].tlRadius.x, 0);
      expect(rects[1].tlRadius.y, 6);
    });

    testWidgets('a single non-zero slot is both the first and last visible '
        'segment', (tester) async {
      await loadStats(
        tester,
        timingPayload: _timingPeriod(100, 0, 0, 100),
      );

      final painter = timingPainter(tester) as dynamic;
      expect(painter.genPct, 1.0);
      expect(painter.harnessPct, 0.0);
      expect(painter.waitPct, 0.0);
      expect(painter.idlePct, 0.0);

      final rects = paintRects(painter as CustomPainter, const Size(100, 20));
      expect(rects, hasLength(1));
      expect(rects.single.left, 0);
      expect(rects.single.width, 100);
      // isFirst is true and _remainingIsZero(0) is true, so the lone segment
      // keeps a full elliptical(6, 6) radius.
      expect(rects.single.tlRadius.x, 6);
      expect(rects.single.tlRadius.y, 6);
    });

    testWidgets('a leading zero slot leaves the first painted bar with a '
        'square left edge', (tester) async {
      // Harness + wait only. The generating slot is zero, so the first bar
      // actually painted is at index 1 and `isFirst` (i == 0) is false.
      await loadStats(
        tester,
        timingPayload: _timingPeriod(0, 100, 200, 300),
      );

      final painter = timingPainter(tester) as dynamic;
      expect(painter.genPct, 0.0);
      expect(painter.harnessPct, closeTo(1 / 3, 1e-12));
      expect(painter.waitPct, closeTo(2 / 3, 1e-12));
      expect(painter.idlePct, 0.0);

      final rects = paintRects(painter as CustomPainter, const Size(100, 20));
      expect(rects, hasLength(2));
      // Harness is painted first (slot 0 is skipped): square left edge.
      expect(rects[0].left, 0);
      expect(rects[0].width, closeTo(100 / 3, 1e-9));
      expect(rects[0].tlRadius.x, 0);
      expect(rects[0].tlRadius.y, 0);
      // Wait is the last visible slot because idle is zero.
      expect(rects[1].left, closeTo(100 / 3, 1e-9));
      expect(rects[1].width, closeTo(200 / 3, 1e-9));
      expect(rects[1].tlRadius.x, 0);
      expect(rects[1].tlRadius.y, 6);
    });
  });
}
