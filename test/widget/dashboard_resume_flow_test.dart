/// Behaviour-level coverage for the *resume* half of the dashboard's
/// pause/resume toggle. The existing action tests drive `_togglePause(id, true)`
/// (pausing an active agent) and `AgentCard` drives only the button wiring for
/// resume; no test has ever driven `_togglePause(id, false)` through the real
/// DashboardScreen. That path is a distinct branch: it PUTs `status: 'active'`,
/// flips the optimistic label to "Active", confirms with "Agent resumed" (not
/// "Agent paused"), and evicts the cached runtime snapshot.
///
/// These tests exercise that branch end-to-end with the in-memory [FakeHttp];
/// no socket, platform channel, golden or wall-clock wait is involved.
library;

import 'dart:async';
import 'dart:convert';

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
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

  Future<void> remountDashboard(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await startDashboard(tester);
    await tester.pump();
  }

  http.Request putAt(int index) => fake.requests
      .where((r) => r.method == 'PUT')
      .toList()[index] as http.Request;

  /// The card's binary pause/resume button became a status menu: tap the menu
  /// button for the current status, then pick the target status item.
  Future<void> selectStatus(
    WidgetTester tester,
    String current,
    String target,
  ) async {
    await tester.tap(find.byTooltip('Change status ($current)'));
    await pumpSettled(tester);
    await tester
        .tap(find.widgetWithText(PopupMenuItem<String>, target));
    await pumpSettled(tester);
    // Let the menu's pop transition finish so its items leave the tree
    // before badge-text assertions run (well under the SnackBar lifetime).
    await tester.pump(const Duration(milliseconds: 300));
  }
  // Authenticated writes go over the wire encrypted; decrypt before
  // asserting on the payload the backend would apply.
  Map<String, dynamic> putBodyAt(int index) => jsonDecode(
        EncryptionService.decrypt(
          jsonDecode(putAt(index).body) as Map<String, dynamic>,
          apiClient.derivedKey!,
        ),
      ) as Map<String, dynamic>;

  group('DashboardScreen resume flow', () {
    testWidgets('resuming a paused agent PUTs active and confirms via snackbar',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        _runtimeJson(id: 'a1', name: 'Alpha', status: 'paused')
      ]);
      fake.jsonPut('/agents/a1', <String, dynamic>{});

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);
        expect(find.text('Paused'), findsOneWidget);

        await selectStatus(tester, 'Paused', 'Active');
      });

      expect(fake.callCount('PUT', '/agents/a1'), 1);
      expect(putAt(0).url.path, '/agents/a1');
      expect(putBodyAt(0), {'status': 'active'});
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('Agent resumed'), findsOneWidget);
      // The pause-specific confirmation must not leak onto the resume path.
      expect(find.text('Agent paused'), findsNothing);
    });

    testWidgets('a failed resume rolls back to paused and shows the error '
        'dialog', (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        _runtimeJson(id: 'a1', name: 'Alpha', status: 'paused')
      ]);
      fake.jsonPut('/agents/a1', {'detail': 'cannot resume'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        await selectStatus(tester, 'Paused', 'Active');
      });

      expect(fake.callCount('PUT', '/agents/a1'), 1);
      expect(putBodyAt(0), {'status': 'active'});
      // Optimistic 'active' is rolled back to the last known status.
      expect(find.text('Paused'), findsOneWidget);
      expect(find.text('Active'), findsNothing);
      expect(find.text('Operation Failed'), findsOneWidget);
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
      // A refused write must not report success.
      expect(find.text('Agent resumed'), findsNothing);
    });

    testWidgets('pausing then resuming issues both writes with the correct '
        'status bodies', (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        _runtimeJson(id: 'a1', name: 'Alpha', status: 'active')
      ]);
      fake.jsonPut('/agents/a1', <String, dynamic>{});

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        await selectStatus(tester, 'Active', 'Paused');
        expect(find.text('Paused'), findsOneWidget);

        await selectStatus(tester, 'Paused', 'Active');
      });

      expect(fake.callCount('PUT', '/agents/a1'), 2);
      expect(putBodyAt(0), {'status': 'paused'});
      expect(putBodyAt(1), {'status': 'active'});
      expect(find.text('Active'), findsOneWidget);
    });

    testWidgets('a successful resume evicts the snapshot so the next mount '
        'refetches', (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        _runtimeJson(id: 'a1', name: 'Alpha', status: 'paused')
      ]);
      fake.jsonPut('/agents/a1', <String, dynamic>{});

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        await selectStatus(tester, 'Paused', 'Active');
        expect(fake.callCount('PUT', '/agents/a1'), 1);

        // Gate the next GET. A cache hit would render the resumed 'active'
        // row immediately; a cache miss must enter the loading state and wait.
        final gated = Completer<http.StreamedResponse>();
        fake.handle('GET', '/agents/runtime', (_) => gated.future);

        await remountDashboard(tester);

        expect(find.byType(DashboardShimmer), findsOneWidget);
        expect(find.text('Alpha'), findsNothing);
        expect(fake.callCount('GET', '/agents/runtime'), 2);

        gated.complete(FakeHttp.json(200, <dynamic>[
          _runtimeJson(id: 'a1', name: 'Alpha', status: 'active')
        ]));
        await pumpSettled(tester);

        expect(find.byType(DashboardShimmer), findsNothing);
        expect(find.text('Active'), findsOneWidget);
      });
    });
  });
}
