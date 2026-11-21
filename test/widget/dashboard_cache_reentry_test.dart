/// Behaviour-level coverage for two DashboardScreen contracts that the existing
/// action tests stop short of asserting:
///   * a successful pause/resume evicts the cached runtime snapshot, so the
///     next mount refetches instead of replaying the pre-action status;
///   * a failed action leaves that snapshot intact (the last known good state
///     must not be thrown away by a refused mutation);
///   * a second "View context" tap while the dialog is open is suppressed and
///     does not issue a duplicate `GET /agents/{id}/context`.
///
/// The cache is a process-wide singleton, so every test isolates it with
/// [DataCache.invalidateAll]. All HTTP goes through [FakeHttp] and the two
/// gated responses are driven through [Completer]s — no socket, no real timer,
/// no wall-clock wait, and no widget snapshot.
library;

import 'dart:async';

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// DashboardScreen only passes this through to SettingsScreen.
class _FakeBackend extends BackendConnectionService {}

Map<String, dynamic> _runtimeJson({
  required String id,
  required String name,
  required String status,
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
  late _FakeBackend backend;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    // The merged dashboard treats a missing token as no committed session
    // and drops the runtime fetch as stale; authenticate so data loads.
    apiClient.setToken('test-jwt');
    backend = _FakeBackend();
    DataCache.instance.invalidateAll();
    // The screen prefetches settings in the background; harmless empty
    // responses keep these tests independent of missing-route 404s.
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
          backendService: backend,
          onDisconnect: () {},
        ),
      ),
    );
    await tester.pump();
  }

  /// Unmount the screen and mount a fresh one over the same process-wide
  /// cache — this is what navigating away to Settings and back does, minus
  /// the unrelated Settings widget tree.
  Future<void> remountDashboard(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await startDashboard(tester);
    await tester.pump();
  }

  /// The context dialog's close button pops a route whose reverse animation
  /// needs more than [pumpSettled]'s single 100 ms frame.
  Future<void> pumpDialogClose(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  Finder viewContextButton() => find.byWidgetPredicate(
        (w) => w is IconButton && w.tooltip == 'View agent context',
      );

  /// The card's binary pause/resume button became a status menu: tap the menu
  /// button for the current status, then pick the target status item.
  Future<void> selectStatus(
    WidgetTester tester,
    String current,
    String target,
  ) async {
    await tester.tap(find.byTooltip('Change status ($current)'));
    await pumpSettled(tester);
    await tester.tap(find.widgetWithText(PopupMenuItem<String>, target));
    await pumpSettled(tester);
    // Let the menu's pop transition finish so its items leave the tree
    // before badge-text assertions run (well under the SnackBar lifetime).
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('runtime cache invalidation on agent actions', () {
    testWidgets('a successful pause evicts the snapshot so the next mount '
        'shows the shimmer and refetches', (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        _runtimeJson(id: 'a1', name: 'Alpha', status: 'active')
      ]);
      fake.jsonPut('/agents/a1', <String, dynamic>{});

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);
        expect(find.text('Active'), findsOneWidget);
        expect(fake.callCount('GET', '/agents/runtime'), 1);

        await selectStatus(tester, 'Active', 'Paused');
        expect(fake.callCount('PUT', '/agents/a1'), 1);

        // Gate the next GET. A cache hit would render the cached 'active' row
        // immediately and refresh silently in the background; a cache miss
        // must enter the loading state and wait for this response.
        final gated = Completer<http.StreamedResponse>();
        fake.handle('GET', '/agents/runtime', (_) => gated.future);

        await remountDashboard(tester);

        expect(find.byType(DashboardShimmer), findsOneWidget);
        expect(find.text('Alpha'), findsNothing);
        expect(fake.callCount('GET', '/agents/runtime'), 2);

        gated.complete(FakeHttp.json(200, <dynamic>[
          _runtimeJson(id: 'a1', name: 'Alpha', status: 'paused')
        ]));
        await pumpSettled(tester);

        expect(find.byType(DashboardShimmer), findsNothing);
        expect(find.text('Paused'), findsOneWidget);
        expect(find.text('Active'), findsNothing);
      });
    });

    testWidgets('a failed pause keeps the snapshot so the next mount renders '
        'the rolled-back row immediately', (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        _runtimeJson(id: 'a1', name: 'Alpha', status: 'active')
      ]);
      fake.jsonPut('/agents/a1', {'detail': 'denied'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        await selectStatus(tester, 'Active', 'Paused');
        expect(find.text('Operation Failed'), findsOneWidget);
        expect(find.text('Active'), findsOneWidget); // rolled back

        await tester.tap(find.widgetWithText(FilledButton, 'OK'));
        await pumpSettled(tester);

        final gated = Completer<http.StreamedResponse>();
        fake.handle('GET', '/agents/runtime', (_) => gated.future);

        await remountDashboard(tester);

        // The refused mutation must not discard the last known good snapshot:
        // no shimmer, the 'active' row is visible at once, and the only GET is
        // the silent background refresh.
        expect(find.byType(DashboardShimmer), findsNothing);
        expect(find.text('Alpha'), findsOneWidget);
        expect(find.text('Active'), findsOneWidget);
        expect(fake.callCount('GET', '/agents/runtime'), 2);

        gated.complete(FakeHttp.json(200, <dynamic>[
          _runtimeJson(id: 'a1', name: 'Alpha', status: 'paused')
        ]));
        await pumpSettled(tester);

        expect(find.text('Paused'), findsOneWidget);
      });
    });
  });

  group('context dialog re-entry', () {
    testWidgets('a second open while the dialog is up issues no second GET '
        'and opens no second dialog', (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        _runtimeJson(id: 'a1', name: 'Alpha', status: 'active')
      ]);
      final gate = Completer<http.StreamedResponse>();
      fake.handle('GET', '/agents/a1/context', (_) => gate.future);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        await tester.tap(viewContextButton());
        await pumpSettled(tester);

        expect(find.text('Context — Alpha'), findsOneWidget);
        expect(fake.callCount('GET', '/agents/a1/context'), 1);

        // Invoke the very same button callback again while the modal is up.
        // A pointer tap would be swallowed by the barrier and would not reach
        // the guard, so call the callback directly to exercise it.
        tester.widget<IconButton>(viewContextButton()).onPressed!.call();
        await pumpSettled(tester);

        expect(find.text('Context — Alpha'), findsOneWidget);
        expect(fake.callCount('GET', '/agents/a1/context'), 1);

        gate.complete(FakeHttp.json(200, {'context': 'Loaded late'}));
        await pumpSettled(tester);

        expect(find.text('Loaded late'), findsOneWidget);
        expect(find.text('Context — Alpha'), findsOneWidget);
        expect(fake.callCount('GET', '/agents/a1/context'), 1);
      });
    });

    testWidgets('a fresh tap after the dialog is dismissed issues a second '
        'GET', (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        _runtimeJson(id: 'a1', name: 'Alpha', status: 'active')
      ]);
      fake.jsonGet('/agents/a1/context', {'context': 'First load'});

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        await tester.tap(viewContextButton());
        await pumpSettled(tester);
        expect(find.text('First load'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.close));
        await pumpDialogClose(tester);
        expect(find.text('Context — Alpha'), findsNothing);

        await tester.tap(viewContextButton());
        await pumpSettled(tester);

        expect(find.text('First load'), findsOneWidget);
        expect(fake.callCount('GET', '/agents/a1/context'), 2);
      });
    });
  });
}
