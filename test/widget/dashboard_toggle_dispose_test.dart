/// Tripwires for the dashboard pause/resume action's async-disposal contract.
///
/// `DashboardScreen._togglePause` flips the optimistic agent status, awaits
/// the PUT, then — on failure — rolls the status back with an **unguarded**
/// `setState` before its `if (!mounted) return;` check
/// (`lib/dashboard/dashboard_screen.dart`, catch block of `_togglePause`).
/// If the user leaves the dashboard while a failing PUT is in flight, that
/// rollback calls `setState` on a disposed `State` — a FlutterError in debug.
/// The success path *is* guarded (`if (!mounted) return;` before the SnackBar)
/// and is included here as a control.
///
/// These tests gate the PUT with an in-memory [FakeHttp] handler, dispose the
/// dashboard, then settle the PUT — so the ordering is deterministic and no
/// socket, timer, platform channel or golden is involved. The failure case
/// used to be a TRIPWIRE locking the unguarded-rollback contract (see the
/// 2026-11-20 UX-REVIEW entry "A failing dashboard pause PUT settled after
/// disposal calls setState on an unmounted screen"); the merged screen guards
/// the rollback with `if (!mounted) return`, so both paths are now asserted
/// error-free. The late async errors are captured in a guarded [Zone]; the
/// guard never leaks past the test body.
library;

import 'dart:async';

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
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
}) => {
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

bool _isSetStateAfterDispose(Object error) =>
    '$error'.contains('setState() called after dispose()') &&
    '$error'.contains('_DashboardScreenState');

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
          backendService: _FakeBackend(),
          onDisconnect: () {},
        ),
      ),
    );
    await pumpSettled(tester);
    expect(find.text('Active'), findsOneWidget);
  }

  /// Replace the tree so the DashboardScreen State is disposed while the PUT
  /// is still pending.
  Future<void> disposeDashboard(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump();
  }

  /// Boots the dashboard, taps Pause and holds the PUT open on a gate created
  /// inside the test body (so the zone-bound [FakeHttp] client settles), then
  /// disposes the screen and resolves the PUT with [statusCode].
  Future<List<Object>> runToggleThenDispose(
    WidgetTester tester, {
    required int statusCode,
    required Object body,
  }) async {
    fake.jsonGet('/agents/runtime', <dynamic>[
      _runtimeJson(id: 'a1', name: 'Alpha', status: 'active'),
    ]);
    final putGate = Completer<http.StreamedResponse>();
    fake.handle('PUT', '/agents/a1', (_) => putGate.future);

    final errors = <Object>[];
    await runZonedGuarded(() async {
      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        // The binary pause button became a status menu.
        await tester.tap(find.byTooltip('Change status (Active)'));
        await pumpSettled(tester);
        await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Paused'));
        await pumpSettled(tester);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Paused'), findsOneWidget);
        expect(fake.callCount('PUT', '/agents/a1'), 1);

        await disposeDashboard(tester);
        expect(find.text('Paused'), findsNothing);

        putGate.complete(FakeHttp.json(statusCode, body));
        await pumpSettled(tester);
      });
    }, (error, _) => errors.add(error));
    return errors;
  }

  testWidgets('a failed pause PUT settled after disposal is safely ignored',
      (tester) async {
    final errors = await runToggleThenDispose(
      tester,
      statusCode: 500,
      body: {'detail': 'late failure'},
    );

    // The merged catch block checks `mounted` before rolling back, so no
    // setState-after-dispose error escapes and nothing is rendered.
    expect(errors.where(_isSetStateAfterDispose), isEmpty);
    expect(errors, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a successful pause PUT settled after disposal is safely '
      'ignored', (tester) async {
    final errors = await runToggleThenDispose(
      tester,
      statusCode: 200,
      body: <String, dynamic>{},
    );

    // The success path checks `mounted` before its SnackBar, so nothing is
    // rendered on the disposed screen and no async error escapes.
    expect(errors, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
