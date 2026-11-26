import 'package:cognithor_frontend/dashboard/agent_world_screen.dart';
import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/settings/tabs/agents_tab.dart';
import 'package:cognithor_frontend/settings/tabs/connection_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Hermetic backend for the screens pushed from the dashboard. The Settings
/// shell reads connection state and toggles monitoring; no socket, timer,
/// secure storage or preference is touched.
class FakeBackend extends BackendConnectionService {
  @override
  bool get isConnected => false;

  @override
  BackendInfo? get backendInfo => null;

  @override
  String? get currentUrl => null;

  @override
  String? get error => null;

  @override
  void startMonitoring() {}

  @override
  void stopMonitoring() {}

  @override
  Future<String?> autoDetect() async => null;
}

Map<String, dynamic> runtimeJson({
  required String id,
  required String name,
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
    // The dashboard prefetches these, and the pushed Settings shell loads
    // them again. Harmless empty lists keep navigation independent of them.
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
    // The Settings shell's Apps loader uses /apps/all; register it too so the
    // pushed shell reaches its loaded body instead of the retry view.
    fake.jsonGet('/apps/all', <dynamic>[]);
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

  /// The pushed Settings shell loads three lists through a Future.wait; give
  /// those async responses enough frames to resolve so its lazy tab body builds.
  Future<void> pumpSettingsLoaded(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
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

  group('DashboardScreen navigation', () {
    testWidgets('Agent World button pushes the read-only observer',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        runtimeJson(id: 'a1', name: 'Alpha'),
      ]);
      // The observer reads these two endpoints for the loaded agents; harmless
      // empty responses keep the navigation test independent of their content.
      fake.jsonGet('/agents/a1/tabs', <dynamic>[]);
      fake.jsonGet('/agents/a1/context', {
        'context': '',
        'last_updated': null,
      });

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        await tester.tap(find.byTooltip('Agent World'));
        await pumpSettled(tester);

        expect(find.byType(AgentWorldScreen), findsOneWidget);
        expect(find.text('No open tabs'), findsOneWidget);
        expect(find.text('No persisted context'), findsOneWidget);
        // No mutation affordance is exposed on the pushed route.
        expect(find.byTooltip('Close tab'), findsNothing);
        expect(find.byTooltip('Execute tab'), findsNothing);
      });
    });

    testWidgets('Token Stats button pushes the stats screen', (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        runtimeJson(id: 'a1', name: 'Alpha'),
      ]);
      fake.jsonGet('/stats/tokens', <String, dynamic>{});
      fake.jsonGet('/stats/timing', <String, dynamic>{});
      fake.jsonGet('/stats/tokens/by-agent', <String, dynamic>{});

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        await tester.tap(find.byTooltip('Token Stats'));
        await pumpSettled(tester);

        expect(find.text('Token Usage Stats'), findsOneWidget);
        expect(fake.wasCalled('GET', '/stats/tokens'), isTrue);
      });
    });

    testWidgets('Settings button opens settings and reloads runtimes on return',
        (tester) async {
      var loads = 0;
      fake.handle('GET', '/agents/runtime', (_) async {
        loads++;
        return FakeHttp.json(200, <dynamic>[
          runtimeJson(id: 'a1', name: 'Alpha'),
          // The second fetch (after returning from Settings) reveals a new
          // agent, proving the dashboard reloaded rather than showing cache.
          if (loads >= 2) runtimeJson(id: 'b2', name: 'Bravo'),
        ]);
      });

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);
        expect(find.text('Alpha'), findsOneWidget);
        expect(find.text('Bravo'), findsNothing);

        await tester.tap(find.byTooltip('Settings'));
        await pumpSettled(tester);
        expect(find.byType(SettingsScreen), findsOneWidget);

        await tester.tap(find.byType(BackButton));
        await pumpSettled(tester);
        // Let the pushed route's exit animation finish before asserting it is
        // gone from the tree.
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();

        expect(loads, 2);
        expect(find.byType(SettingsScreen), findsNothing);
        expect(find.text('Bravo'), findsOneWidget);
      });
    });

    testWidgets('empty-state Open Settings deep-links to the Agents tab',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[]);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);
        expect(find.text('No agents configured'), findsOneWidget);

        await tester.tap(find.widgetWithText(FilledButton, 'Open Settings'));
        await pumpSettled(tester);
        await pumpSettingsLoaded(tester);

        expect(find.byType(SettingsScreen), findsOneWidget);
        // The CTA's guidance tells the user to create an agent, so the shell
        // must land on the Agents destination rather than the default
        // Connection page (UX-REVIEW #519).
        expect(find.byType(AgentsTab), findsOneWidget);
        expect(find.byType(ConnectionTab), findsNothing);
      });
    });

    testWidgets('app-bar Settings button still opens the Connection tab',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[]);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        await tester.tap(find.byTooltip('Settings'));
        await pumpSettled(tester);
        await pumpSettingsLoaded(tester);

        expect(find.byType(SettingsScreen), findsOneWidget);
        // The app-bar entry point keeps its unchanged default destination.
        expect(find.byType(ConnectionTab), findsOneWidget);
        expect(find.byType(AgentsTab), findsNothing);
      });
    });

    testWidgets('Operation Failed dialog OK button dismisses it',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        runtimeJson(id: 'a1', name: 'Alpha', status: 'active'),
      ]);
      fake.jsonPut('/agents/a1', {'detail': 'cannot pause'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        await selectStatus(tester, 'Active', 'Paused');

        expect(find.text('Operation Failed'), findsOneWidget);
        expect(find.text('Active'), findsOneWidget); // status rolled back

        await tester.tap(find.widgetWithText(FilledButton, 'OK'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();

        expect(find.text('Operation Failed'), findsNothing);
      });
    });
  });
}
