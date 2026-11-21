import 'dart:async';

import 'package:cognithor_frontend/dashboard/agent_card.dart';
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

/// Minimal fake: DashboardScreen only passes this through to SettingsScreen.
class FakeBackend extends BackendConnectionService {}

Map<String, dynamic> runtimeJson({
  required String id,
  required String name,
  String status = 'active',
  int notesCount = 0,
  int diaryCount = 0,
  int alarmsCount = 0,
  int installedAppsCount = 0,
  int enabledAppsCount = 0,
}) =>
    {
      'agent': {
        'agent_id': id,
        'name': name,
        'status': status,
        'context_window': 8192,
      },
      'notes_count': notesCount,
      'diary_count': diaryCount,
      'alarms_count': alarmsCount,
      'installed_apps_count': installedAppsCount,
      'enabled_apps_count': enabledAppsCount,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late FakeBackend backend;
  late int disconnects;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    // The merged dashboard treats a missing token as no committed session
    // and drops the runtime fetch as stale; authenticate so data loads.
    apiClient.setToken('test-jwt');
    backend = FakeBackend();
    disconnects = 0;
    DataCache.instance.invalidateAll();
    // The screen prefetches settings in the background; give those calls
    // harmless empty responses so no test depends on a missing-route 404.
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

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

  Future<void> startDashboard(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DashboardScreen(
          apiClient: apiClient,
          backendService: backend,
          onDisconnect: () => disconnects++,
        ),
      ),
    );
    await tester.pump();
  }

  group('DashboardScreen states', () {
    testWidgets('shows the shimmer while runtimes are loading', (tester) async {
      final gate = Completer<http.StreamedResponse>();
      fake.handle('GET', '/agents/runtime', (_) => gate.future);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);

        expect(find.byType(DashboardShimmer), findsOneWidget);
        expect(find.text('No agents configured'), findsNothing);

        gate.complete(FakeHttp.json(200, <dynamic>[
          runtimeJson(id: 'a1', name: 'Alpha')
        ]));
        await pumpSettled(tester);

        expect(find.byType(DashboardShimmer), findsNothing);
        expect(find.text('Alpha'), findsOneWidget);
      });
    });

    testWidgets('shows the empty state when there are no agents',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[]);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);
      });

      expect(find.byType(DashboardShimmer), findsNothing);
      expect(find.text('No agents configured'), findsOneWidget);
      expect(
        find.text(
          'Open Settings, choose the Agents tab, then create an agent to get started',
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, 'Open Settings'), findsOneWidget);
      expect(find.byType(AgentCard), findsNothing);
    });

    testWidgets('renders one card per runtime', (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        runtimeJson(id: 'a1', name: 'Alpha', status: 'active', notesCount: 3),
        runtimeJson(id: 'b2', name: 'Bravo', status: 'paused', diaryCount: 7),
      ]);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);
      });

      expect(find.byType(AgentCard), findsNWidgets(2));
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Bravo'), findsOneWidget);
      expect(find.text('No agents configured'), findsNothing);
      expect(find.byType(ErrorWithRetry), findsNothing);
    });

    testWidgets('surfaces a load error and retries successfully',
        (tester) async {
      var attempt = 0;
      fake.handle('GET', '/agents/runtime', (_) {
        attempt++;
        return Future.value(attempt == 1
            ? FakeHttp.json(500, {'detail': 'boom'})
            : FakeHttp.json(200, <dynamic>[
                runtimeJson(id: 'a1', name: 'Recovered')
              ]));
      });

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);
      });

      expect(find.byType(ErrorWithRetry), findsOneWidget);
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
      expect(find.byType(AgentCard), findsNothing);

      await withFakeHttp(fake, () async {
        await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
        await pumpSettled(tester);
      });

      expect(attempt, 2);
      expect(find.byType(ErrorWithRetry), findsNothing);
      expect(find.text('Recovered'), findsOneWidget);
    });

    testWidgets('uses cached runtimes immediately and refreshes in background',
        (tester) async {
      DataCache.instance.set<List<AgentRuntime>>(
        'dashboard:runtimes',
        [AgentRuntime.fromJson(runtimeJson(id: 'c3', name: 'Cached'))],
        group: 'runtimes',
      );
      // Gate the background refresh so the cached value is observable before
      // the fresh response lands.
      final gate = Completer<http.StreamedResponse>();
      fake.handle('GET', '/agents/runtime', (_) => gate.future);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        // The cached branch never shows the shimmer.
        expect(find.byType(DashboardShimmer), findsNothing);
        expect(find.text('Cached'), findsOneWidget);
        gate.complete(FakeHttp.json(200, <dynamic>[
          runtimeJson(id: 'c3', name: 'Fresh from server')
        ]));
        await pumpSettled(tester);
      });

      expect(fake.callCount('GET', '/agents/runtime'), 1);
      expect(find.text('Fresh from server'), findsOneWidget);
    });
  });

  group('DashboardScreen agent actions', () {
    testWidgets('pause updates optimistically and confirms via snackbar',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        runtimeJson(id: 'a1', name: 'Alpha', status: 'active')
      ]);
      fake.jsonPut('/agents/a1', <String, dynamic>{});

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        await selectStatus(tester, 'Active', 'Paused');
      });

      expect(fake.wasCalled('PUT', '/agents/a1'), isTrue);
      expect(find.text('Paused'), findsOneWidget);
      expect(find.text('Agent paused'), findsOneWidget);
    });

    testWidgets('a failed pause rolls the status back and shows an error dialog',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        runtimeJson(id: 'a1', name: 'Alpha', status: 'active')
      ]);
      fake.jsonPut('/agents/a1', {'detail': 'cannot pause'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        await selectStatus(tester, 'Active', 'Paused');
      });

      expect(find.text('Active'), findsOneWidget); // rolled back
      expect(find.text('Operation Failed'), findsOneWidget);
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
    });

    testWidgets('view context opens a dialog that loads and closes',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        runtimeJson(id: 'a1', name: 'Alpha')
      ]);
      fake.jsonGet('/agents/a1/context', {
        'context': 'Remember the milk',
        'last_updated': '2026-01-01T00:00:00Z',
      });

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        await tester.tap(find.byIcon(Icons.visibility_outlined));
        await pumpSettled(tester);

        expect(find.text('Context — Alpha'), findsOneWidget);
        expect(find.text('Remember the milk'), findsOneWidget);
        // The timestamp formatter keeps (and labels) the UTC zone marker.
        expect(
          find.text('Last updated: 2026-01-01 00:00:00 UTC'),
          findsOneWidget,
        );

        expect(find.byIcon(Icons.close), findsOneWidget);
        await tester.tap(find.byIcon(Icons.close));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(find.text('Context — Alpha'), findsNothing);
      });
    });
  });
}
