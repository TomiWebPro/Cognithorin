import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _Service extends AppService {
  _Service() : super(ApiClient());

  final installed = <String, Set<String>>{
    'a1': {'shell'},
    'a2': {},
  };
  final calls = <String>[];
  Object? trouble;
  bool known = true;

  @override
  Future<List<AppRecord>> getApps({bool all = false}) async => [
    AppRecord(appId: 'shell', name: 'Shell'),
    AppRecord(appId: 'reader', name: 'Reader'),
    AppRecord(appId: 'broken', name: 'Broken', isAvailable: false),
  ];

  @override
  Future<List<AgentAppRecord>> getAgentApps(
    String agentId, {
    bool enabledOnly = false,
  }) async => [
    for (final id in installed[agentId]!)
      AgentAppRecord(agentId: agentId, appId: id),
  ];

  @override
  Future<List<AppSet>> getAppSets() async => known
      ? const [
          AppSet(
            id: 'coding',
            name: 'Coding',
            appIds: ['shell', 'reader', 'broken', 'unknown'],
          ),
          AppSet(
            id: 'garden',
            name: 'Garden',
            description: 'Plants.',
            appIds: ['shell'],
          ),
        ]
      : throw Exception('404');

  @override
  Future<List<String>> installAppSet(String agentId, String setId) async {
    if (trouble != null) throw trouble!;
    calls.add('$agentId $setId');
    installed[agentId]!.add('reader');
    return ['reader'];
  }
}

void main() {
  late _Service service;

  setUp(() {
    DataCache.instance.invalidateAll();
    service = _Service();
  });
  tearDown(DataCache.instance.invalidateAll);

  Future<void> pump(WidgetTester tester, {String agent = 'a1'}) async {
    await tester.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppsTab(
            apiClient: ApiClient(),
            appService: service,
            agents: [
              AgentRecord(agentId: 'a1', name: 'Alpha'),
              AgentRecord(agentId: 'a2', name: 'Beta'),
            ],
            initialAgentId: agent,
            onRefresh: () {},
          ),
        ),
      ),
    );
    await pumpSettled(tester);
  }

  testWidgets('a set is added in one step and only counts what is missing', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('App sets for Alpha'), findsOneWidget);
    expect(find.text('Added'), findsOneWidget);

    await tester.tap(find.text('Add 1 app'));
    await pumpSettled(tester);

    expect(service.calls, ['a1 coding']);
    expect(find.text('Added 1 app'), findsOneWidget);
    expect(find.text('Added'), findsNWidgets(2));
    expect(find.text('Add 1 app'), findsNothing);
  });

  testWidgets('the apps of a set show on request', (tester) async {
    await pump(tester, agent: 'a2');
    expect(find.text('Shell · Reader · Broken'), findsNothing);
    await tester.tap(find.text('Coding'));
    await pumpSettled(tester);
    expect(find.text('Shell · Reader · Broken'), findsOneWidget);
    expect(find.text('Plants.'), findsOneWidget);
    expect(find.text('Add 2 apps'), findsOneWidget);
  });

  testWidgets('a failure is shown and can be tried again', (tester) async {
    service.trouble = Exception('no');
    await pump(tester);
    await tester.tap(find.text('Add 1 app'));
    await pumpSettled(tester);
    expect(find.text('Add 1 app'), findsOneWidget);
    service.trouble = null;
    await tester.tap(find.text('Add 1 app'));
    await pumpSettled(tester);
    expect(service.calls, ['a1 coding']);
  });

  testWidgets('a server without sets shows no card', (tester) async {
    service.known = false;
    await pump(tester);
    expect(find.textContaining('App sets'), findsNothing);
    expect(find.text('Enabled Apps'), findsOneWidget);
  });
}
