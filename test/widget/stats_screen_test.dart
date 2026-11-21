import 'dart:async';

import 'package:cognithor_frontend/dashboard/stats_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// The six periods StatsScreen always requests, in the order it sends them.
const _periods = ['1h', '3h', '12h', '24h', '7d', 'all'];

Map<String, dynamic> _tokens(int input, int output, double cost, int runs) => {
      'input_tokens': input,
      'output_tokens': output,
      'cost': cost,
      'runs': runs,
    };

Map<String, dynamic> _timing(
  double gen,
  double harness,
  double wait,
  double total,
  int runs,
) =>
    {
      'generating_ms': gen,
      'harness_ms': harness,
      'wait_requested_ms': wait,
      'total_ms': total,
      'runs': runs,
    };

/// A full /stats/tokens payload matching the backend shape: every period.
Map<String, dynamic> _tokensPayload() => {
      'periods': {
        '1h': _tokens(100, 50, 0.01, 1),
        '3h': _tokens(300, 150, 0.03, 2),
        '12h': _tokens(900, 450, 0.09, 4),
        '24h': _tokens(1500, 500, 0.1234, 7),
        '7d': _tokens(2500000, 500000, 1.5, 30),
        'all': _tokens(5000000, 1000000, 3.0, 60),
      },
    };

/// A full /stats/timing payload. 24h is deliberately non-trivial so the
/// rendered labels/percentages can be asserted.
Map<String, dynamic> _timingPayload() => {
      'periods': {
        for (final p in _periods)
          p: p == '24h'
              ? _timing(200, 100, 300, 1000, 7)
              : _timing(0, 0, 0, 0, 0),
      },
      'idle': {},
    };

/// A full /stats/tokens/by-agent payload. Bravo leads on 24h total tokens,
/// Alpha leads on 7d — so sorting is demonstrably recomputed per period.
Map<String, dynamic> _agentsPayload() => {
      'agents': {
        'alpha-1': {
          '_name': 'Alpha',
          for (final p in _periods)
            p: p == '24h'
                ? _tokens(1500, 500, 0.5, 7)
                : p == '7d'
                    ? _tokens(2500000, 500000, 2.0, 30)
                    : _tokens(0, 0, 0, 0),
        },
        'bravo-2': {
          '_name': 'Bravo',
          for (final p in _periods)
            p: p == '24h'
                ? _tokens(3000, 1000, 1.0, 10)
                : p == '7d'
                    ? _tokens(1000000, 200000, 0.8, 12)
                    : _tokens(0, 0, 0, 0),
        },
      },
    };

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

  /// Mark the stats endpoints with healthy, realistic payloads.
  void registerHealthyRoutes() {
    fake.jsonGet('/stats/tokens', _tokensPayload());
    fake.jsonGet('/stats/timing', _timingPayload());
    fake.jsonGet('/stats/tokens/by-agent', _agentsPayload());
    fake.jsonGet('/stats/timing/by-agent', {'agents': {}});
  }

  Future<void> startStats(WidgetTester tester) async {
    // The stats body is a tall ListView; enlarge the surface so every card is
    // built (off-screen ListView children are not laid out in widget tests).
    await tester.binding.setSurfaceSize(const Size(1200, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(home: StatsScreen(apiClient: apiClient, backendService: BackendConnectionService())),
    );
    await tester.pump();
  }

  /// Three sequential awaits settle over a handful of frames; avoids
  /// pumpAndSettle because the loading spinner animates indefinitely.
  Future<void> pumpStats(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> loadHealthyStats(WidgetTester tester) async {
    registerHealthyRoutes();
    await withFakeHttp(fake, () async {
      await startStats(tester);
      await pumpStats(tester);
    });
  }

  group('StatsScreen loading and fetching', () {
    testWidgets('shows progress while loading, then requests all periods',
        (tester) async {
      final gate = Completer<http.StreamedResponse>();
      fake.handle('GET', '/stats/tokens', (_) => gate.future);
      fake.jsonGet('/stats/timing', _timingPayload());
      fake.jsonGet('/stats/tokens/by-agent', _agentsPayload());

      await withFakeHttp(fake, () async {
        await startStats(tester);
        // The merged loading state is a shimmer skeleton mirroring the
        // period selector and result cards, not a spinner.
        expect(find.byType(ShimmerWidget), findsWidgets);
        expect(find.text('Token Usage Stats'), findsOneWidget);

        gate.complete(FakeHttp.json(200, _tokensPayload()));
        await pumpStats(tester);
      });

      expect(find.byType(ShimmerWidget), findsNothing);
      expect(find.text('Token Usage'), findsOneWidget);
      expect(find.text('Timing Breakdown'), findsOneWidget);
      expect(find.text('Per Agent Breakdown'), findsOneWidget);

      // All four endpoints are hit, each asking for the full period set
      // (tokens + timing overviews and their per-agent breakdowns).
      expect(fake.requests, hasLength(4));
      for (final request in fake.requests) {
        expect(request.url.queryParameters['periods'], _periods.join(','));
      }
      expect(
        fake.requests.map((r) => r.url.path).toSet(),
        {
          '/stats/tokens',
          '/stats/timing',
          '/stats/tokens/by-agent',
          '/stats/timing/by-agent',
        },
      );

      // A successful load warms all three stats cache groups.
      expect(
        DataCache.instance.get('stats:all'),
        isA<Map<String, dynamic>>(),
      );
      expect(
        DataCache.instance.get('stats:timing'),
        isA<Map<String, dynamic>>(),
      );
      expect(
        DataCache.instance.get('stats:agents'),
        isA<Map<String, dynamic>>(),
      );
    });

    testWidgets('surfaces a load error and retries successfully', (tester) async {
      var tokenAttempts = 0;
      fake.handle('GET', '/stats/tokens', (_) {
        tokenAttempts++;
        return Future.value(tokenAttempts == 1
            ? FakeHttp.json(500, {'detail': 'boom'})
            : FakeHttp.json(200, _tokensPayload()));
      });
      fake.jsonGet('/stats/timing', _timingPayload());
      fake.jsonGet('/stats/tokens/by-agent', _agentsPayload());

      await withFakeHttp(fake, () async {
        await startStats(tester);
        await pumpStats(tester);
      });

      expect(find.byType(ErrorWithRetry), findsOneWidget);
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
      expect(find.text('Token Usage'), findsNothing);

      await withFakeHttp(fake, () async {
        await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
        await pumpStats(tester);
      });

      expect(tokenAttempts, 2);
      expect(find.byType(ErrorWithRetry), findsNothing);
      expect(find.text('Token Usage'), findsOneWidget);
    });
  });

  group('StatsScreen value rendering', () {
    testWidgets('formats token counts as K/M and shows cost and runs',
        (tester) async {
      await loadHealthyStats(tester);

      final tokenCard = find.byType(Card).at(0);
      // 24h: input 1500 -> 1.5K, output 500 -> 500, total 2000 -> 2.0K.
      expect(find.descendant(of: tokenCard, matching: find.text('1.5K')),
          findsOneWidget);
      expect(find.descendant(of: tokenCard, matching: find.text('500')),
          findsOneWidget);
      expect(find.descendant(of: tokenCard, matching: find.text('2.0K')),
          findsOneWidget);
      expect(find.descendant(of: tokenCard, matching: find.text('\$0.1234')),
          findsOneWidget);
      expect(find.descendant(of: tokenCard, matching: find.text('7')),
          findsOneWidget);
    });

    testWidgets('renders timing labels and percentages for the period',
        (tester) async {
      await loadHealthyStats(tester);

      final timingCard = find.byType(Card).at(1);
      for (final label in ['Generating', 'Harness', 'Waiting', 'Idle']) {
        expect(find.descendant(of: timingCard, matching: find.text(label)),
            findsOneWidget);
      }
      expect(find.descendant(of: timingCard, matching: find.text('200ms')),
          findsOneWidget);
      expect(find.descendant(of: timingCard, matching: find.text('20.0%')),
          findsOneWidget);
      expect(find.descendant(of: timingCard, matching: find.text('100ms')),
          findsOneWidget);
      expect(find.descendant(of: timingCard, matching: find.text('10.0%')),
          findsOneWidget);
      expect(find.descendant(of: timingCard, matching: find.text('300ms')),
          findsOneWidget);
      expect(find.descendant(of: timingCard, matching: find.text('30.0%')),
          findsOneWidget);
      // The idle label is derived from the same components as idlePct
      // (total - generating - harness - wait = 400ms), so value and
      // percentage agree.
      expect(find.descendant(of: timingCard, matching: find.text('400ms')),
          findsOneWidget);
      expect(find.descendant(of: timingCard, matching: find.text('40.0%')),
          findsOneWidget);
      expect(find.descendant(of: timingCard, matching: find.text('Total Duration')),
          findsOneWidget);
      expect(find.descendant(of: timingCard, matching: find.text('1.0s')),
          findsOneWidget);
      expect(find.descendant(of: timingCard, matching: find.text('Total Runs')),
          findsOneWidget);
    });

    testWidgets('sorts agents by total tokens and expands their details',
        (tester) async {
      await loadHealthyStats(tester);

      final tiles = find.byType(ExpansionTile);
      expect(tiles, findsNWidgets(2));
      // 24h: Bravo 4000 > Alpha 2000, so the highest consumer is first.
      expect(
        find.descendant(of: tiles.at(0), matching: find.text('Bravo')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tiles.at(1), matching: find.text('Alpha')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tiles.at(0), matching: find.text('4.0K')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tiles.at(1), matching: find.text('2.0K')),
        findsOneWidget,
      );

      await tester.tap(tiles.at(1)); // expand Alpha
      await pumpStats(tester);

      final alphaTile = find.byType(ExpansionTile).at(1);
      expect(find.descendant(of: alphaTile, matching: find.text('Input')),
          findsOneWidget);
      expect(find.descendant(of: alphaTile, matching: find.text('Output')),
          findsOneWidget);
      expect(find.descendant(of: alphaTile, matching: find.text('\$0.5000')),
          findsOneWidget);
      expect(find.descendant(of: alphaTile, matching: find.text('Runs')),
          findsOneWidget);
    });
  });

  group('StatsScreen period switching', () {
    testWidgets('applies cached data for another period without refetching',
        (tester) async {
      await loadHealthyStats(tester);

      // 24H starts selected.
      expect(
        tester.widget<FilterChip>(find.widgetWithText(FilterChip, '24H')).selected,
        isTrue,
      );

      final callsBefore = fake.requests.length;

      await tester.tap(find.widgetWithText(FilterChip, '7D'));
      await pumpStats(tester);

      expect(
        tester.widget<FilterChip>(find.widgetWithText(FilterChip, '7D')).selected,
        isTrue,
      );
      // 7d: input 2,500,000 -> 2.5M, total 3,000,000 -> 3.0M.
      final tokenCard = find.byType(Card).at(0);
      expect(find.descendant(of: tokenCard, matching: find.text('2.5M')),
          findsOneWidget);
      expect(find.descendant(of: tokenCard, matching: find.text('3.0M')),
          findsOneWidget);
      // Per-period sorting is recomputed: Alpha (3.0M) now leads Bravo (1.2M).
      final tiles = find.byType(ExpansionTile);
      expect(
        find.descendant(of: tiles.at(0), matching: find.text('Alpha')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tiles.at(1), matching: find.text('Bravo')),
        findsOneWidget,
      );
      // Switching an already-loaded period is purely local.
      expect(fake.requests, hasLength(callsBefore));
    });
  });

  group('StatsScreen empty states', () {
    testWidgets('shows per-section empty messages when a period has no data',
        (tester) async {
      // Only 1h carries data; the default 24h period is empty everywhere.
      fake.jsonGet('/stats/tokens', {
        'periods': {'1h': _tokens(10, 5, 0.01, 1)},
      });
      fake.jsonGet('/stats/timing', {
        'periods': {'1h': _timing(1, 1, 1, 3, 1)},
      });
      fake.jsonGet('/stats/tokens/by-agent', {'agents': {}});

      await withFakeHttp(fake, () async {
        await startStats(tester);
        await pumpStats(tester);
      });

      expect(find.text('No token usage data for this period'), findsOneWidget);
      expect(find.text('No timing data for this period'), findsOneWidget);
      expect(find.text('No agent data for this period'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilterChip, '1H'));
      await pumpStats(tester);

      expect(find.text('No token usage data for this period'), findsNothing);
      expect(find.text('No timing data for this period'), findsNothing);
      expect(find.text('Token Usage'), findsOneWidget);
    });
  });

  group('StatsScreen refresh and per-period fallbacks', () {
    testWidgets('pull-to-refresh after a full load refetches and re-applies '
        'the data', (tester) async {
      await loadHealthyStats(tester);

      final callsBefore = fake.requests.length;
      final indicator = tester.widget<RefreshIndicator>(
        find.byType(RefreshIndicator),
      );

      // Invoke the very callback wired to RefreshIndicator.onRefresh. The
      // merged force-load refetches all four endpoints and re-applies the
      // fresh payloads over the mounted cards.
      await withFakeHttp(fake, () => indicator.onRefresh());
      await pumpStats(tester);

      expect(fake.requests, hasLength(callsBefore + 4));
      expect(find.text('Token Usage'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('an agent with no data for the selected period renders zero '
        'totals instead of crashing', (tester) async {
      // Only 24h carries global data, and the single agent reports numbers for
      // 7d only. The default 24h view must fall back to a zero PeriodTokenUsage
      // for that agent rather than throwing on a missing period key.
      fake.jsonGet('/stats/tokens', {
        'periods': {'24h': _tokens(10, 5, 0.01, 1)},
      });
      fake.jsonGet('/stats/timing', {
        'periods': {'24h': _timing(1, 1, 1, 3, 1)},
      });
      fake.jsonGet('/stats/tokens/by-agent', {
        'agents': {
          'ghost': {
            '_name': 'Ghost',
            '7d': _tokens(900, 100, 1.0, 3),
          },
        },
      });

      await withFakeHttp(fake, () async {
        await startStats(tester);
        await pumpStats(tester);
      });

      final tile = find.byType(ExpansionTile);
      expect(tile, findsOneWidget);
      expect(
        find.descendant(of: tile, matching: find.text('Ghost')),
        findsOneWidget,
      );
      // _fmtTokens(0) == '0' from the PeriodTokenUsage() fallback.
      expect(
        find.descendant(of: tile, matching: find.text('0')),
        findsOneWidget,
      );

      // Switching to 7d re-applies that period's real totals for the agent.
      await tester.tap(find.widgetWithText(FilterChip, '7D'));
      await pumpStats(tester);
      final tile7d = find.byType(ExpansionTile);
      expect(
        find.descendant(of: tile7d, matching: find.text('1.0K')),
        findsOneWidget,
      );
    });
  });
}
