/// Boundary-value rendering locks for `StatsScreen` that the existing stats
/// suites do not pin down. Coverage reports every line of the token card as
/// hit, but only "ordinary" magnitudes (500, 1500, 2.5M) were ever supplied —
/// so a refactor of `_fmtTokens` or of the `maxVal > 0` bar-geometry guard
/// could silently change what users see at the exact K/M thresholds, or start
/// dividing by zero for an all-zero period.
///
/// All values flow through [FakeHttp] and the in-memory [DataCache]; no socket,
/// platform channel or real clock is touched.
library;

import 'package:cognithor_frontend/dashboard/stats_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  const periods = ['1h', '3h', '12h', '24h', '7d', 'all'];

  Map<String, dynamic> tokens(int input, int output) => {
        'input_tokens': input,
        'output_tokens': output,
        'cost': 0.0,
        'runs': 0,
      };

  Map<String, dynamic> timing(int total) => {
        'generating_ms': 0,
        'harness_ms': 0,
        'wait_requested_ms': 0,
        'total_ms': total,
        'runs': 0,
      };

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    // The merged screens guard every fetch with a committed-session check
    // that requires an authenticated client (JWT is in-memory only).
    apiClient.setToken('test-jwt');
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> startStats(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(home: StatsScreen(apiClient: apiClient, backendService: BackendConnectionService())),
    );
  }

  /// Three sequential awaits settle over a handful of frames; the loading
  /// spinner animates indefinitely so pumpAndSettle is not usable here.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// Registers the three stats endpoints. [tokenPeriods] is required; the
  /// timing and by-agent payloads default to empty so the screen can settle.
  void registerRoutes({
    required Map<String, dynamic> tokenPeriods,
    Map<String, dynamic>? timingPeriods,
    Map<String, dynamic>? agents,
  }) {
    fake.jsonGet('/stats/tokens', {'periods': tokenPeriods});
    fake.jsonGet('/stats/timing', {
      'periods': timingPeriods ?? <String, dynamic>{},
    });
    fake.jsonGet('/stats/tokens/by-agent', {
      'agents': agents ?? <String, dynamic>{},
    });
  }

  Future<void> loadStats(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await startStats(tester);
      await settle(tester);
    });
  }

  group('token-count format boundaries', () {
    testWidgets('999 stays raw, 1000 becomes 1.0K and a 1999 total becomes '
        '2.0K', (tester) async {
      registerRoutes(
        tokenPeriods: {
          for (final p in periods) p: tokens(0, 0),
          // Input 999 (below the K threshold), output 1000 (exact K).
          // Total 1999 -> (1999/1000) = '2.0K'.
          '24h': tokens(999, 1000),
        },
      );

      await loadStats(tester);

      final card = find.byType(Card).at(0);
      expect(find.descendant(of: card, matching: find.text('999')),
          findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('1.0K')),
          findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('2.0K')),
          findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('\$0.0000')),
          findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('0')),
          findsOneWidget); // Runs
    });

    testWidgets('1,000,000 becomes 1.0M and billions use the B suffix',
        (tester) async {
      registerRoutes(
        tokenPeriods: {
          for (final p in periods) p: tokens(0, 0),
          '7d': tokens(1000000, 9876543210),
        },
      );

      await loadStats(tester);

      // Switch from the default 24h (all zeros) to the populated 7d period.
      await tester.tap(find.widgetWithText(FilterChip, '7D'));
      await settle(tester);

      final card = find.byType(Card).at(0);
      // _fmtTokens promotes the unit whenever rounding reaches 1000, so
      // billions read as B: 9,876,543,210 -> '9.9B', and the 9,877,543,210
      // total -> '9.9B' as well.
      expect(find.descendant(of: card, matching: find.text('1.0M')),
          findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('9.9B')),
          findsNWidgets(2)); // Output row + Total row
    });

    testWidgets('per-agent tiles use the same K/M boundaries', (tester) async {
      registerRoutes(
        tokenPeriods: {
          for (final p in periods) p: tokens(0, 0),
        },
        timingPeriods: {
          for (final p in periods) p: timing(0),
        },
        agents: {
          // Exactly 1000 total tokens -> the tile header reads '1.0K', not
          // the raw '1000'. No `_name` so the raw id is the label.
          'edge-agent': {
            for (final p in periods) p: p == '24h' ? tokens(1000, 0) : tokens(0, 0),
          },
        },
      );

      await loadStats(tester);

      final tile = find.byType(ExpansionTile);
      expect(tile, findsOneWidget);
      expect(
        find.descendant(of: tile, matching: find.text('edge-agent')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tile, matching: find.text('1.0K')),
        findsOneWidget,
      );
    });
  });

  group('all-zero period', () {
    testWidgets('renders zero token bars without dividing by zero',
        (tester) async {
      registerRoutes(
        tokenPeriods: {
          for (final p in periods) p: tokens(0, 0),
        },
        timingPeriods: {
          for (final p in periods) p: timing(0),
        },
      );

      await loadStats(tester);

      // The period exists, so the real token/timing cards render (not the
      // "No token usage data" empty state) with maxVal == 0 -> pct 0.0.
      final card = find.byType(Card).at(0);
      expect(find.descendant(of: card, matching: find.text('Token Usage')),
          findsOneWidget);
      // Three bars ('0' each) plus the Runs row ('0').
      expect(find.descendant(of: card, matching: find.text('0')),
          findsNWidgets(4));
      expect(find.textContaining('NaN'), findsNothing);
      expect(find.textContaining('Infinity'), findsNothing);

      // Timing also settles to 0% / 0ms rather than NaN.
      final timingCard = find.byType(Card).at(1);
      expect(
        find.descendant(of: timingCard, matching: find.text('0.0%')),
        findsNWidgets(4),
      );
    });
  });
}
