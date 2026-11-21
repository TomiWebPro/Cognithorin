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
/// recovery is locked in `dashboard_screen_test.dart`, but nothing couples a
/// *persistent* parse drift to the mounted screen's Retry loop. These tests do
/// exactly that, and lock the CURRENT dead-end as a tripwire. A fix on the
/// sibling `build/fe-flow` branch (coerce/count-guard runtime fields instead
/// of strict casts) is awaiting merge into this branch; when it lands, invert
/// the "Retry dead-end" expectations to a rendered card / empty state.
///
/// Hermetic by construction: all HTTP is in-memory via [FakeHttp], the backend
/// service is a hand fake, and no timers, sockets or snapshots are used.
library;

import 'package:cognithor_frontend/dashboard/agent_card.dart';
import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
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

  group('dashboard runtime-field drift is a permanent Retry dead-end', () {
    testWidgets('a stringified count parses as an error and Retry never '
        'recovers against the same payload', (tester) async {
      serveDrifted(<dynamic>[
        runtime(id: 'a1', name: 'Alpha', notesCount: '3'),
      ]);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);

        // The 200 response is accepted by the transport, then the strict cast
        // `notes_count as int?` throws inside AgentRuntime.fromJson. The
        // dashboard cannot tell this from a network failure.
        expect(find.byType(ErrorWithRetry), findsOneWidget);
        expect(find.textContaining("type 'String' is not a subtype"), findsOneWidget);
        expect(find.byType(AgentCard), findsNothing);
        expect(find.byType(DashboardShimmer), findsNothing);
        expect(runtimeGets, 1);

        await tapRetry(tester);
      });

      // TRIPWIRE: Retry re-fetches the identical payload and lands in the
      // identical error state — no card, no recovery, no diagnosis.
      expect(runtimeGets, 2);
      expect(find.byType(ErrorWithRetry), findsOneWidget);
      expect(find.byType(AgentCard), findsNothing);
    });

    testWidgets('a float context window is likewise an unrecoverable parse '
        'error', (tester) async {
      serveDrifted(<dynamic>[
        runtime(id: 'b2', name: 'Bravo', contextWindow: 12.5),
      ]);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);

        expect(find.byType(ErrorWithRetry), findsOneWidget);
        expect(find.textContaining("type 'double' is not a subtype"), findsOneWidget);
        expect(find.byType(AgentCard), findsNothing);

        await tapRetry(tester);
      });

      expect(runtimeGets, 2);
      expect(find.byType(ErrorWithRetry), findsOneWidget);
      expect(find.byType(AgentCard), findsNothing);
    });

    testWidgets('a scalar list element fails the runtime cast and Retry '
        'repeats it', (tester) async {
      serveDrifted(<dynamic>['not-a-runtime-map']);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);

        expect(find.byType(ErrorWithRetry), findsOneWidget);
        expect(find.textContaining('is not a subtype'), findsOneWidget);
        expect(find.byType(AgentCard), findsNothing);

        await tapRetry(tester);
      });

      expect(runtimeGets, 2);
      expect(find.byType(ErrorWithRetry), findsOneWidget);
      expect(find.byType(AgentCard), findsNothing);
    });
  });

  group('contrast: Retry itself works when the drift is corrected', () {
    testWidgets('a changed, well-shaped payload on Retry does render cards',
        (tester) async {
      var attempt = 0;
      fake.handle('GET', '/agents/runtime', (_) async {
        runtimeGets++;
        attempt++;
        return Future.value(attempt == 1
            ? FakeHttp.json(200, <dynamic>[
                runtime(id: 'a1', name: 'Alpha', notesCount: '3'),
              ])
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

      // The Retry wiring is fine: it is the *persistent* drift that dead-ends.
      expect(runtimeGets, 2);
      expect(find.byType(ErrorWithRetry), findsNothing);
      expect(find.byType(AgentCard), findsOneWidget);
      expect(find.text('Alpha'), findsOneWidget);
    });
  });
}
