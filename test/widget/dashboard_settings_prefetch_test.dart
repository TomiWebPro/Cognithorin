/// Behaviour-level coverage for DashboardScreen's mount-time settings
/// prefetch — the integration point that warms the `settings:*` cache the
/// Settings tabs read from. DataPreloader itself is unit-tested elsewhere;
/// what was unasserted is that mounting the dashboard actually invokes it
/// with the real ApiClient, on the real `/apps/all` route, and that a broken
/// prefetch endpoint neither escapes as an unhandled error nor stops the
/// dashboard (or the sibling preloads) from working.
///
/// All HTTP goes through [FakeHttp]; the process-wide [DataCache] singleton is
/// isolated per test with [DataCache.invalidateAll]. No socket, no timer, no
/// wall-clock wait and no widget snapshot.
library;

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// DashboardScreen only passes this through to SettingsScreen.
class _FakeBackend extends BackendConnectionService {}

Map<String, dynamic> _runtimeJson() => {
      'agent': {
        'agent_id': 'a1',
        'name': 'Alpha',
        'status': 'active',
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

    // The dashboard's own data plus the three settings-prefetch endpoints.
    fake.jsonGet('/agents/runtime', <dynamic>[_runtimeJson()]);
    fake.jsonGet('/providers', <dynamic>[
      {'name': 'Acme', 'base_url': 'https://api.acme.test'},
    ]);
    fake.jsonGet('/agents', <dynamic>[
      {'agent_id': 'a1', 'name': 'Alpha'},
    ]);
    // getApps(all: true) must hit /apps/all, never /apps.
    fake.jsonGet('/apps/all', <dynamic>[
      {'app_id': 'clock', 'name': 'Clock'},
    ]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> startDashboard(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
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
    });
  }

  testWidgets('mounting the dashboard warms the settings cache and still '
      'renders runtime cards', (tester) async {
    await startDashboard(tester);

    // The dashboard's primary load is unaffected by the background work.
    expect(find.text('Alpha'), findsOneWidget);
    expect(fake.callCount('GET', '/agents/runtime'), 1);

    // Every prefetch endpoint fired exactly once, on the correct paths.
    expect(fake.callCount('GET', '/providers'), 1);
    expect(fake.callCount('GET', '/agents'), 1);
    expect(fake.callCount('GET', '/apps/all'), 1);
    expect(fake.callCount('GET', '/apps'), 0);

    // Parsed, typed rows landed under the fixed keys the Settings tabs use.
    final providers =
        DataCache.instance.get<List<ProviderRecord>>('settings:providers');
    expect(providers, hasLength(1));
    expect(providers!.single.name, 'Acme');

    final agents =
        DataCache.instance.get<List<AgentRecord>>('settings:agents');
    expect(agents, hasLength(1));
    expect(agents!.single.agentId, 'a1');

    final apps = DataCache.instance.get<List<AppRecord>>('settings:apps');
    expect(apps, hasLength(1));
    expect(apps!.single.appId, 'clock');
  });

  testWidgets('a failing prefetch endpoint is swallowed; the dashboard and '
      'the other preloads are unaffected', (tester) async {
    fake.jsonGet(
      '/providers',
      <String, dynamic>{'detail': 'boom'},
      statusCode: 500,
    );

    // Completing without an unhandled error is itself an assertion: an
    // unguarded prefetch would throw out of the background Future.
    await startDashboard(tester);

    expect(find.text('Alpha'), findsOneWidget);
    expect(fake.callCount('GET', '/agents/runtime'), 1);
    expect(fake.callCount('GET', '/providers'), 1);
    expect(fake.callCount('GET', '/agents'), 1);
    expect(fake.callCount('GET', '/apps/all'), 1);

    // The failed endpoint caches nothing; the siblings still populate.
    expect(DataCache.instance.get('settings:providers'), isNull);
    expect(
      DataCache.instance.get<List<AgentRecord>>('settings:agents'),
      hasLength(1),
    );
    expect(
      DataCache.instance.get<List<AppRecord>>('settings:apps'),
      hasLength(1),
    );
  });
}
