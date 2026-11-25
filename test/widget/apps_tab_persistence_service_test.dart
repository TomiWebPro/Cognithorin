import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Spy that records the persistence PATCH the Open Tabs switch dispatches.
///
/// The regression this locks down is issue #359: the switch used to hand-roll
/// `http.patch` with its own URI, Bearer header, AES payload and response
/// decryption, bypassing [ApiClient]. If that bypass returns, none of these
/// calls are recorded and every test here fails.
class PersistenceSpyService extends AppService {
  PersistenceSpyService() : super(ApiClient());

  final List<({String tabId, bool persistent})> calls = [];
  Object? error;
  Map<String, dynamic> response = const {
    'tab_id': 't1',
    'is_persistent': true,
  };

  @override
  Future<List<AppRecord>> getApps({bool all = false}) async =>
      <AppRecord>[AppRecord(appId: 'weather', name: 'Weather')];

  @override
  Future<List<AgentAppRecord>> getAgentApps(
    String agentId, {
    bool enabledOnly = false,
  }) async =>
      const <AgentAppRecord>[];

  @override
  Future<TabPersistenceResult> toggleTabPersistence(
    String tabId, {
    bool persistent = true,
  }) async {
    calls.add((tabId: tabId, persistent: persistent));
    if (error != null) throw error!;
    return TabPersistenceResult.fromJson(response);
  }
}

void main() {
  late PersistenceSpyService apps;
  late FakeHttp fake;
  final agents = <AgentRecord>[AgentRecord(agentId: 'a1', name: 'Alpha')];

  setUp(() {
    DataCache.instance.invalidateAll();
    apps = PersistenceSpyService();
    fake = FakeHttp();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> pumpApps(WidgetTester tester) async {
    fake.jsonGet('/agents/a1/tabs', <dynamic>[
      {
        'tab_id': 't1',
        'app_id': 'weather',
        'tab_label': 'Weather',
        'is_persistent': false,
      },
    ]);
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AppsTab(
            apiClient: ApiClient(),
            appService: apps,
            agents: agents,
            onRefresh: () {},
          ),
        ),
      ));
      await pumpSettled(tester);
    });
  }

  Finder tabSwitch() => find.byType(Switch);

  testWidgets('the persistence toggle routes through the typed service',
      (tester) async {
    await pumpApps(tester);

    expect(find.text('Open Tabs'), findsOneWidget);
    expect(tabSwitch(), findsOneWidget);
    expect(tester.widget<Switch>(tabSwitch()).value, isFalse);

    await tester.tap(tabSwitch());
    await pumpSettled(tester);

    expect(apps.calls, hasLength(1));
    expect(apps.calls.single.tabId, 't1');
    expect(apps.calls.single.persistent, isTrue);
    expect(tester.widget<Switch>(tabSwitch()).value, isTrue);
  });

  testWidgets('a failed service write rolls the switch back', (tester) async {
    apps.error = StateError('patch failed');
    await pumpApps(tester);

    await tester.tap(tabSwitch());
    await pumpSettled(tester);

    expect(apps.calls, hasLength(1));
    expect(tester.widget<Switch>(tabSwitch()).value, isFalse);
    expect(find.textContaining('patch failed'), findsOneWidget);
  });

  testWidgets('an ack without is_persistent keeps the optimistic value',
      (tester) async {
    apps.response = const {'tab_id': 't1'};
    await pumpApps(tester);

    await tester.tap(tabSwitch());
    await pumpSettled(tester);

    expect(apps.calls, hasLength(1));
    expect(tester.widget<Switch>(tabSwitch()).value, isTrue);
  });
}
