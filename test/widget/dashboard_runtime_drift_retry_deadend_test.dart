/// Behavior-level tripwires for a dashboard seam that is covered only in
/// pieces: `RuntimeService.getAllRuntimes()` performs strict `as` casts while
/// parsing `/agents/runtime`, and `DashboardScreen._load` funnels any parse
/// error into the same `ErrorWithRetry` state it uses for transport errors.
///
/// A version-skewed backend can answer 200 with a well-formed envelope whose
/// *field types* have drifted (e.g. a count delivered as a JSON string, a
/// context window as a float, or a list element that is a scalar). The cast
/// throws **inside** the successful response's parse. `_load` catches it into
/// `_error`, the screen shows Retry, and tapping Retry re-issues the identical
/// GET against the identical payload — which throws identically. The user is
/// stuck in a permanent Retry loop with no diagnosis and no way forward.
///
/// The lower layer's cast failures are locked in isolation elsewhere
/// (`service_response_cast_tripwires_test.dart`) and the screen's 500 -> 200
/// recovery is locked in `dashboard_screen_test.dart`. The `build/fe-flow`
/// tolerant-parse fix has landed: field-level drift now degrades through
/// `_fetchRuntimes`' guarded fallback instead of parking on ErrorWithRetry.
/// These tests lock that recovery: drifted payloads render (with defaulted
/// fields) or degrade to the refreshable empty state — never a Retry
/// dead-end.
///
/// Hermetic by construction: all HTTP is in-memory via [FakeHttp], the backend
/// service is a hand fake, and no timers, sockets or snapshots are used.
library;

import 'package:cognithor_frontend/dashboard/agent_card.dart';
import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// DashboardScreen only passes this through to SettingsScreen.
class _FakeBackend extends BackendConnectionService {}

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late int runtimeGets;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    // The merged dashboard treats a missing token as no committed session
    // and drops the runtime fetch as stale; authenticate so data loads.
    apiClient.setToken('test-jwt');
    runtimeGets = 0;
    DataCache.instance.invalidateAll();

    // The screen prefetches settings in the background on mount. Give those
    // calls harmless empty responses so they cannot add noise to the count of
    // `/agents/runtime` requests or surface unrelated errors.
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

  /// Serve the same drifted 200 payload on every `/agents/runtime` GET and
  /// record how many times the dashboard asks for it.
  void serveDrifted(Object body) {
    fake.handle('GET', '/agents/runtime', (_) async {
      runtimeGets++;
      return FakeHttp.json(200, body);
    });
  }

  Future<void> startDashboard(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DashboardScreen(
          apiClient: apiClient,
          backendService: _FakeBackend(),
          onDisconnect: () {},
        ),
      ),
    );
    await pumpSettled(tester);
  }

  /// Taps the Retry button wired to `_load` and lets the second fetch settle.
  Future<void> tapRetry(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
    await pumpSettled(tester);
  }

  Map<String, dynamic> runtime({
    required String id,
    required String name,
    Object notesCount = 0,
    Object contextWindow = 8192,
  }) =>
      {
        'agent': {
          'agent_id': id,
          'name': name,
          'status': 'active',
          'context_window': contextWindow,
        },
        'notes_count': notesCount,
      };

  group('dashboard runtime-field drift degrades instead of dead-ending', () {
    testWidgets('a stringified count falls back to a defaulted card with no '
        'error state', (tester) async {
      serveDrifted(<dynamic>[
        runtime(id: 'a1', name: 'Alpha', notesCount: '3'),
      ]);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
      });

      // The typed parse throws on the drifted field, so the guarded fallback
      // re-fetches and defaults the unreadable count: the card renders with
      // no ErrorWithRetry and no Retry button at all.
      expect(runtimeGets, 2);
      expect(find.byType(ErrorWithRetry), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Retry'), findsNothing);
      expect(find.byType(AgentCard), findsOneWidget);
      expect(find.text('Alpha'), findsOneWidget);
    });

    testWidgets('a float context window is truncated to an int card',
        (tester) async {
      serveDrifted(<dynamic>[
        runtime(id: 'b2', name: 'Bravo', contextWindow: 12.5),
      ]);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
      });

      // The typed model already coerces a finite double, so no fallback
      // re-fetch is needed — one GET renders the truncated card directly.
      expect(runtimeGets, 1);
      expect(find.byType(ErrorWithRetry), findsNothing);
      expect(find.byType(AgentCard), findsOneWidget);
      expect(find.text('Bravo'), findsOneWidget);
      expect(find.text('CW: 12'), findsOneWidget);
    });

    testWidgets('a scalar list element degrades to the refreshable empty '
        'state', (tester) async {
      serveDrifted(<dynamic>['not-a-runtime-map']);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
      });

      // The non-map element is filtered out, leaving zero runtimes: the
      // refreshable empty state, not a looping Retry.
      expect(runtimeGets, 2);
      expect(find.byType(ErrorWithRetry), findsNothing);
      expect(find.byType(AgentCard), findsNothing);
      expect(find.text('No agents configured'), findsOneWidget);
    });
  });

  group('contrast: genuine transport failures still surface Retry', () {
    testWidgets('a 500 then a good payload still goes through ErrorWithRetry',
        (tester) async {
      var attempt = 0;
      fake.handle('GET', '/agents/runtime', (_) async {
        runtimeGets++;
        attempt++;
        return Future.value(attempt == 1
            ? FakeHttp.json(500, {'detail': 'backend exploded'})
            : FakeHttp.json(200, <dynamic>[
                runtime(id: 'a1', name: 'Alpha', notesCount: 3),
              ]));
      });

      await withFakeHttp(fake, () async {
        await startDashboard(tester);

        expect(find.byType(ErrorWithRetry), findsOneWidget);
        expect(runtimeGets, 1);

        await tapRetry(tester);
      });

      // The Retry wiring is intact for real failures: recovery renders cards.
      expect(runtimeGets, 2);
      expect(find.byType(ErrorWithRetry), findsNothing);
      expect(find.byType(AgentCard), findsOneWidget);
      expect(find.text('Alpha'), findsOneWidget);
    });
  });
}
