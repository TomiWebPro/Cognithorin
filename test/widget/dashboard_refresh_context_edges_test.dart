/// Hermetic coverage for dashboard branches introduced by the UX-overhaul
/// (caching + silent background refresh) that the existing dashboard suites
/// never exercise:
///   * the RefreshIndicator.onRefresh callback wired to _load(),
///   * the silent-failure path of _refreshInBackground on a cache hit,
///   * the transient "Loading context..." state of _AgentContextDialog,
///   * reset of the _contextDialogOpen guard after the dialog is dismissed.
///
/// All HTTP is routed through FakeHttp; the background settings prefetch is
/// stubbed with harmless empty responses so no assertion depends on a 404.
library;

import 'dart:async';

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

class FakeBackend extends BackendConnectionService {}

Map<String, dynamic> runtimeJson({
  String id = 'a1',
  String name = 'Alpha',
  String status = 'active',
}) =>
    {
      'agent': {
        'agent_id': id,
        'name': name,
        'status': status,
        'context_window': 8192,
      },
      'notes_count': 0,
      'diary_count': 0,
      'alarms_count': 0,
      'installed_apps_count': 0,
      'enabled_apps_count': 0,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    // The merged dashboard treats a missing token as no committed session
    // and drops the runtime fetch as stale; authenticate so data loads.
    apiClient.setToken('test-jwt');
    DataCache.instance.invalidateAll();
    // DashboardScreen prefetches settings in the background.
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> startDashboard(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DashboardScreen(
          apiClient: apiClient,
          backendService: FakeBackend(),
          onDisconnect: () {},
        ),
      ),
    );
    await pumpSettled(tester);
  }

  Future<void> pumpDialogClose(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  group('dashboard pull-to-refresh', () {
    testWidgets('the RefreshIndicator callback re-fetches runtimes and '
        'replaces cached rows with the fresh response', (tester) async {
      var attempt = 0;
      fake.handle('GET', '/agents/runtime', (_) {
        attempt++;
        return Future.value(FakeHttp.json(200, <dynamic>[
          runtimeJson(id: 'a1', name: attempt == 1 ? 'Alpha' : 'Refreshed'),
        ]));
      });

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        expect(find.text('Alpha'), findsOneWidget);
        expect(attempt, 1);

        // Invoke the exact callback wired to RefreshIndicator.onRefresh. The
        // first load populated the cache, so _load() takes the cached branch:
        // it shows the cached rows at once and kicks off a background re-fetch
        // of /agents/runtime.
        final indicator =
            tester.widget<RefreshIndicator>(find.byType(RefreshIndicator));
        await indicator.onRefresh();
        await pumpSettled(tester);

        expect(attempt, 2);
        expect(find.text('Refreshed'), findsOneWidget);
        expect(find.text('Alpha'), findsNothing);
      });
    });
  });

  group('dashboard background refresh failure', () {
    testWidgets('a failed silent refresh keeps the cached runtimes on screen '
        'instead of surfacing an error', (tester) async {
      DataCache.instance.set<List<AgentRuntime>>(
        'dashboard:runtimes',
        [AgentRuntime.fromJson(runtimeJson(id: 'c3', name: 'Cached'))],
        group: 'runtimes',
      );
      var attempt = 0;
      fake.handle('GET', '/agents/runtime', (_) {
        attempt++;
        return Future.value(attempt == 1
            ? FakeHttp.json(500, {'detail': 'refresh failed'})
            : FakeHttp.json(200, <dynamic>[
                runtimeJson(id: 'c3', name: 'Fresh from server')
              ]));
      });

      await withFakeHttp(fake, () async {
        await startDashboard(tester);

        // Cached value is shown immediately and the silent GET fails; the
        // catch(_) branch must leave the stale rows visible, not flip to the
        // error/retry screen or the shimmer.
        expect(find.byType(DashboardShimmer), findsNothing);
        expect(find.text('Cached'), findsOneWidget);
        expect(find.byType(ErrorWithRetry), findsNothing);
        expect(attempt, 1);
      });
    });
  });

  group('agent context dialog transient + guard reset', () {
    testWidgets('shows "Loading context..." until the future resolves',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[runtimeJson()]);
      final gate = Completer<http.StreamedResponse>();
      fake.handle('GET', '/agents/a1/context', (_) => gate.future);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await tester.tap(find.byIcon(Icons.visibility_outlined));
        await tester.pump();

        expect(find.text('Context — Alpha'), findsOneWidget);
        expect(find.text('Loading context...'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        gate.complete(FakeHttp.json(200, {'context': 'Loaded late'}));
        await pumpSettled(tester);

        expect(find.text('Loading context...'), findsNothing);
        expect(find.text('Loaded late'), findsOneWidget);
      });
    });

    testWidgets('the context dialog can be reopened after it is dismissed',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[runtimeJson()]);
      fake.jsonGet('/agents/a1/context', {'context': 'Some context'});

      await withFakeHttp(fake, () async {
        await startDashboard(tester);

        await tester.tap(find.byIcon(Icons.visibility_outlined));
        await pumpSettled(tester);
        expect(find.text('Context — Alpha'), findsOneWidget);
        expect(fake.callCount('GET', '/agents/a1/context'), 1);

        // Dismissing the dialog resets _contextDialogOpen in the showDialog
        // future's .then, so a later tap must open a fresh dialog and issue a
        // second request rather than being suppressed by a stuck guard.
        await tester.tap(find.byIcon(Icons.close));
        await pumpDialogClose(tester);
        expect(find.text('Context — Alpha'), findsNothing);

        await tester.tap(find.byIcon(Icons.visibility_outlined));
        await pumpSettled(tester);
        expect(find.text('Context — Alpha'), findsOneWidget);
        expect(fake.callCount('GET', '/agents/a1/context'), 2);
      });
    });
  });
}
