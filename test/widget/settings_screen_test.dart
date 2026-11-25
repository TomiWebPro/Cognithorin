import 'dart:async';

import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/settings/tabs/agents_tab.dart';
import 'package:cognithor_frontend/settings/tabs/connection_tab.dart';
import 'package:cognithor_frontend/settings/tabs/security_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Hermetic backend: the shell only reads connection state and toggles
/// monitoring. No socket, timer, secure storage or preference is touched.
class FakeBackend extends BackendConnectionService {
  int monitorStops = 0;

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
  void stopMonitoring() => monitorStops++;

  @override
  Future<String?> autoDetect() async => null;
}

const _labels = <String>[
  'Connection',
  'Providers',
  'Models',
  'Agents',
  'Apps',
  'Notes',
  'Diary',
  'Alarms',
  'Time',
  'Security',
];

Map<String, dynamic> _agentJson(String id, String name) => {
      'id': 1,
      'agent_id': id,
      'name': name,
      'status': 'active',
      'context_window': 4096,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late FakeBackend backend;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    backend = FakeBackend();
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  /// The three list endpoints the shell loads on init. By default they resolve
  /// to empty lists so the tabs appear immediately.
  void emptyLists() {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);
  }

  /// Pumps enough frames and elapsed time for the 200 ms sidebar animation,
  /// the TabBarView page animation and the shimmer's recurring frames.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  Future<void> pumpSettings(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          apiClient: apiClient,
          backendService: backend,
          onDisconnect: () {},
        ),
      ),
    );
    await settle(tester);
  }

  /// The sidebar's AnimatedContainer is the only one whose width toggles
  /// between 200 (expanded) and 56 (collapsed).
  Finder sidebarContainer() => find.byWidgetPredicate(
        (w) => w is AnimatedContainer &&
            (w.constraints?.maxWidth == 200 || w.constraints?.maxWidth == 56),
      );

  group('shell and navigation', () {
    testWidgets('renders the Settings shell with ten destinations and the '
        'Connection tab by default', (tester) async {
      emptyLists();
      await withFakeHttp(fake, () async {
        await pumpSettings(tester);
      });

      expect(find.text('Settings'), findsOneWidget);
      for (final label in _labels) {
        expect(find.text(label), findsWidgets, reason: 'missing $label');
      }
      expect(find.byType(ConnectionTab), findsOneWidget);
      expect(find.byType(SettingsShimmer), findsNothing);
      expect(find.byType(ErrorWithRetry), findsNothing);
      expect(tester.getSize(sidebarContainer()).width.round(), 200);
    });

    testWidgets('tapping a sidebar destination switches the visible tab',
        (tester) async {
      emptyLists();
      await withFakeHttp(fake, () async {
        await pumpSettings(tester);

        expect(find.byType(ConnectionTab), findsOneWidget);

        await tester.tap(find.text('Security'));
        await settle(tester);
        expect(find.byType(SecurityTab), findsOneWidget);

        await tester.tap(find.text('Agents'));
        await settle(tester);
        expect(find.byType(AgentsTab), findsOneWidget);
        expect(find.byType(SecurityTab), findsNothing);
      });
    });

    testWidgets('switching away from Connection keeps app-wide monitoring active',
        (tester) async {
      emptyLists();
      await withFakeHttp(fake, () async {
        await pumpSettings(tester);

        expect(find.byType(ConnectionTab), findsOneWidget);
        expect(backend.monitorStops, 0);

        await tester.tap(find.text('Providers'));
        await settle(tester);

        // TabBarView disposes the Connection tab when it leaves the viewport.
        // That child teardown must not cancel the shared backend health timer.
        expect(find.byType(ConnectionTab), findsNothing);
        expect(backend.monitorStops, 0);

        await tester.tap(find.text('Connection'));
        await settle(tester);

        expect(find.byType(ConnectionTab), findsOneWidget);
        expect(backend.monitorStops, 0);
      });
    });

    testWidgets('the chevron collapses the sidebar', (tester) async {
      emptyLists();
      await withFakeHttp(fake, () async {
        await pumpSettings(tester);

        final chevron = find.byIcon(Icons.chevron_left);
        expect(chevron, findsOneWidget);
        expect(tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).turns, 0.0);
        expect(tester.widget<AnimatedContainer>(sidebarContainer()).constraints!.maxWidth, 200);

        await tester.tap(chevron);
        await tester.pump();

        // Assert the toggle state rather than the animated geometry: the
        // reverse (expand) animation transiently overflows the label Row
        // (see UX-REVIEW.md), so this test only drives the collapse direction.
        expect(tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).turns, 0.5);
        expect(tester.widget<AnimatedContainer>(sidebarContainer()).constraints!.maxWidth, 56);
      });
    });
  });

  group('load states', () {
    testWidgets('shows the shimmer while the three lists load, then the tabs',
        (tester) async {
      final gates = List.generate(
        3,
        (_) => Completer<http.StreamedResponse>(),
      );
      fake.handle('GET', '/providers', (_) => gates[0].future);
      fake.handle('GET', '/agents', (_) => gates[1].future);
      fake.handle('GET', '/apps/all', (_) => gates[2].future);

      await withFakeHttp(fake, () async {
        await tester.pumpWidget(
          MaterialApp(
            home: SettingsScreen(
              apiClient: apiClient,
              backendService: backend,
              onDisconnect: () {},
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(SettingsShimmer), findsOneWidget);
        expect(find.byType(ConnectionTab), findsNothing);

        for (final gate in gates) {
          gate.complete(FakeHttp.json(200, <dynamic>[]));
        }
        await settle(tester);

        expect(find.byType(SettingsShimmer), findsNothing);
        expect(find.byType(ConnectionTab), findsOneWidget);
      });
    });

    testWidgets('shows an error with retry when all loads fail and recovers',
        (tester) async {
      var fail = true;
      Future<http.StreamedResponse> response() async => fail
          ? FakeHttp.json(500, {'detail': 'boom'})
          : FakeHttp.json(200, <dynamic>[]);
      fake.handle('GET', '/providers', (_) => response());
      fake.handle('GET', '/agents', (_) => response());
      fake.handle('GET', '/apps/all', (_) => response());

      await withFakeHttp(fake, () async {
        await pumpSettings(tester);

        expect(find.byType(ErrorWithRetry), findsOneWidget);
        expect(find.textContaining('ApiException(500)'), findsOneWidget);
        expect(find.byType(ConnectionTab), findsNothing);

        fail = false;
        await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
        await settle(tester);

        expect(find.byType(ErrorWithRetry), findsNothing);
        expect(find.byType(ConnectionTab), findsOneWidget);
      });
    });

    testWidgets('hydrates cached lists without a shimmer', (tester) async {
      DataCache.instance.set<List<AgentRecord>>(
        'settings:agents',
        [AgentRecord(agentId: 'a1', name: 'Cached Agent')],
        group: 'agents',
      );
      DataCache.instance.set<List<ProviderRecord>>(
        'settings:providers',
        [ProviderRecord(name: 'Cached Provider', baseUrl: 'http://x')],
        group: 'providers',
      );
      DataCache.instance.set<List<AppRecord>>(
        'settings:apps',
        [AppRecord(appId: 'app1', name: 'Cached App')],
        group: 'apps',
      );
      // Gate the background refresh so cached values stay observable until
      // the assertions are done, then release it to avoid pending timers.
      final gates = List.generate(
        3,
        (_) => Completer<http.StreamedResponse>(),
      );
      fake.handle('GET', '/providers', (_) => gates[0].future);
      fake.handle('GET', '/agents', (_) => gates[1].future);
      fake.handle('GET', '/apps/all', (_) => gates[2].future);

      await withFakeHttp(fake, () async {
        await tester.pumpWidget(
          MaterialApp(
            home: SettingsScreen(
              apiClient: apiClient,
              backendService: backend,
              onDisconnect: () {},
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(SettingsShimmer), findsNothing);
        await tester.tap(find.text('Agents'));
        await settle(tester);
        expect(find.text('Cached Agent'), findsOneWidget);

        for (final gate in gates) {
          gate.complete(FakeHttp.json(200, <dynamic>[]));
        }
        await settle(tester);
      });
    });

    /// The full-cache test above locks the silent background-refresh path.
    /// With only one of the three list keys cached, `_loadAll` must NOT treat
    /// the shell as hydrated: it takes the full, visible load path so the
    /// shimmer covers the still-empty tabs until every list resolves.
    testWidgets('a partial cache takes the full visible load path',
        (tester) async {
      DataCache.instance.set<List<AgentRecord>>(
        'settings:agents',
        [AgentRecord(agentId: 'a1', name: 'Cached Agent')],
        group: 'agents',
      );
      final gates = List.generate(
        3,
        (_) => Completer<http.StreamedResponse>(),
      );
      fake.handle('GET', '/providers', (_) => gates[0].future);
      fake.handle('GET', '/agents', (_) => gates[1].future);
      fake.handle('GET', '/apps/all', (_) => gates[2].future);

      await withFakeHttp(fake, () async {
        await tester.pumpWidget(
          MaterialApp(
            home: SettingsScreen(
              apiClient: apiClient,
              backendService: backend,
              onDisconnect: () {},
            ),
          ),
        );
        await settle(tester);

        // All three endpoints were requested and the shimmer is shown while
        // they are gated — proof this was a full load, not a background one.
        expect(fake.callCount('GET', '/providers'), 1);
        expect(fake.callCount('GET', '/agents'), 1);
        expect(fake.callCount('GET', '/apps/all'), 1);
        expect(find.byType(SettingsShimmer), findsOneWidget);

        for (final gate in gates) {
          gate.complete(FakeHttp.json(200, <dynamic>[]));
        }
        await settle(tester);

        expect(find.byType(SettingsShimmer), findsNothing);
        expect(tester.takeException(), isNull);
      });
    });
  });

  group('agent deletion coordinator', () {
    void emptyListsExceptAgents() {
      fake.jsonGet('/providers', <dynamic>[]);
      fake.jsonGet('/apps/all', <dynamic>[]);
    }

    Future<void> seedAndOpenAgents(WidgetTester tester) async {
      fake.jsonGet('/agents', <dynamic>[_agentJson('a1', 'Alpha')]);
      emptyListsExceptAgents();
      await withFakeHttp(fake, () async {
        await pumpSettings(tester);
        await tester.tap(find.text('Agents'));
        await settle(tester);
        await tester.tap(find.byType(ExpansionTile));
        await settle(tester);
      });
    }

    Future<void> confirmDelete(WidgetTester tester) async {
      await withFakeHttp(fake, () async {
        final chip = find.widgetWithText(ActionChip, 'Delete');
        await tester.ensureVisible(chip);
        await settle(tester);
        await tester.tap(chip);
        await settle(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await settle(tester);
      });
    }

    testWidgets('removes the agent optimistically and confirms with a snackbar',
        (tester) async {
      fake.jsonDelete('/agents/a1');
      await seedAndOpenAgents(tester);
      expect(find.text('Alpha'), findsOneWidget);

      await confirmDelete(tester);

      expect(find.text('Alpha'), findsNothing);
      expect(find.text('Agent deleted'), findsOneWidget);
      expect(fake.wasCalled('DELETE', '/agents/a1'), isTrue);
    });

    testWidgets('rolls the agent back and shows an error when the delete fails',
        (tester) async {
      fake.jsonDelete(
        '/agents/a1',
        body: {'detail': 'cannot delete'},
        statusCode: 500,
      );
      await seedAndOpenAgents(tester);

      await confirmDelete(tester);

      // The failure path re-runs _loadAgents(), restoring the record.
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
    });
  });
}
