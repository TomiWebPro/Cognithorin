/// UI-level tripwire for the drifted-timing percentage bug locked at the model
/// layer in `test/unit/timing_nonfinite_drift_tripwires_test.dart` (sibling fix
/// `2c0437d`, not merged here). Line coverage reports the whole timing legend
/// as hit, but only with well-formed payloads — so a refactor of the
/// percentage format or the idle label could start showing "200.0%" or a
/// negative idle duration without any existing assertion noticing.
///
/// A non-finite payload is deliberately NOT rendered here: it crashes the
/// timing-stack painter before the legend builds, so the non-finite labels are
/// locked at the model layer instead. All data flows through the in-memory
/// [FakeHttp] and [DataCache]; no socket, platform channel or real clock.
/// Once a fix lands, invert the expectations to clamped/finite values.
library;

import 'package:cognithor_frontend/dashboard/stats_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  const periods = ['1h', '3h', '12h', '24h', '7d', 'all'];

  Map<String, dynamic> zeroTiming() => {
        'generating_ms': 0,
        'harness_ms': 0,
        'wait_requested_ms': 0,
        'total_ms': 0,
        'runs': 0,
      };

  Map<String, dynamic> tokens(int n) => {
        'input_tokens': n,
        'output_tokens': n,
        'cost': 0.0,
        'runs': 0,
      };

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> loadStats(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(MaterialApp(home: StatsScreen(apiClient: apiClient)));
      // The shimmer animates forever, so pumpAndSettle is not usable here.
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    });
  }

  testWidgets('a component larger than the total renders an over-100 percent '
      'and a negative idle label', (tester) async {
    fake.jsonGet('/stats/tokens', {
      'periods': {for (final p in periods) p: tokens(0)},
    });
    fake.jsonGet('/stats/tokens/by-agent', {'agents': <String, dynamic>{}});
    fake.jsonGet('/stats/timing', {
      'periods': {
        for (final p in periods) p: p == '24h'
            ? {
                'generating_ms': 2000,
                'harness_ms': 100,
                'wait_requested_ms': 0,
                'total_ms': 1000,
                'runs': 2,
              }
            : zeroTiming(),
      },
    });

    await loadStats(tester);

    final timingCard = find.byType(Card).at(1);
    // No clamp on the component percentages: 2000/1000 = 200.0%.
    expect(
      find.descendant(of: timingCard, matching: find.text('200.0%')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: timingCard, matching: find.text('2.0s')),
      findsOneWidget,
    );
    // remainingMs is 1000 - 2000 - 100 = -1100; idlePct clamps to 0 but the
    // label is shown verbatim.
    expect(
      find.descendant(of: timingCard, matching: find.text('-1100ms')),
      findsOneWidget,
    );
  });
}
