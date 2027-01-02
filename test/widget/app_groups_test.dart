import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/settings/app_groups.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppRecord _app(String id) => AppRecord(appId: id, name: 'The $id', icon: '◆');

const _sources = AppGroup(
  id: 'sources',
  name: 'Sources',
  appIds: ['source_rank', 'source_dedup', 'not_here'],
);

class _Service extends AppService {
  _Service({this.old = false}) : super(ApiClient());

  final bool old;
  final Set<String> installed = {'source_rank'};
  int reads = 0;

  @override
  Future<List<AppRecord>> getApps({bool all = false}) async => [
    for (final id in ['git', 'source_dedup', 'source_rank', 'zeta']) _app(id),
  ];

  @override
  Future<List<AgentAppRecord>> getAgentApps(
    String agentId, {
    bool enabledOnly = false,
  }) async {
    if (enabledOnly) reads++;
    return [
      for (final id in installed) AgentAppRecord(agentId: agentId, appId: id),
    ];
  }

  @override
  Future<AgentAppRecord> installApp(
    String agentId,
    String appId, {
    String? config,
  }) async {
    installed.add(appId);
    return AgentAppRecord(agentId: agentId, appId: appId);
  }

  @override
  Future<List<AppSet>> getAppSets() async => const [];

  @override
  Future<List<AppGroup>> getAppGroups() async =>
      old ? throw Exception('404') : const [_sources];
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<_Service> show(WidgetTester tester, {bool old = false}) async {
    final service = _Service(old: old);
    tester.view
      ..physicalSize = const Size(1000, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppsTab(
            key: UniqueKey(),
            apiClient: ApiClient(),
            appService: service,
            agents: [AgentRecord(agentId: 'a1', name: 'Nova')],
            onRefresh: () {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    return service;
  }

  Finder card(String id) => find.byKey(ValueKey(id));

  testWidgets('a group hides its apps until it is opened', (tester) async {
    await show(tester);
    expect(card('git'), findsOneWidget);
    expect(card('source_rank'), findsNothing);
    expect(find.textContaining('1 of 3 added'), findsOneWidget);

    await tester.tap(find.text('Sources'));
    await tester.pump();
    expect(card('source_rank'), findsOneWidget);
    expect(card('source_dedup'), findsOneWidget);
    expect(
      tester.getTopLeft(card('source_dedup')).dy,
      lessThan(tester.getTopLeft(card('zeta')).dy),
    );

    await tester.tap(find.text('Sources'));
    await tester.pump();
    expect(card('source_rank'), findsNothing);
  });

  testWidgets('the enabled apps are read again after an install', (
    tester,
  ) async {
    final service = await show(tester);
    await tester.tap(find.text('The git'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    final before = service.reads;
    await tester.tap(find.byIcon(Icons.download));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(service.installed, contains('git'));
    expect(service.reads, greaterThan(before));
  });

  testWidgets('without groups from the server the list is a plain one', (
    tester,
  ) async {
    await show(tester, old: true);
    for (final id in ['git', 'source_dedup', 'source_rank', 'zeta']) {
      expect(card(id), findsOneWidget);
    }
    expect(find.byType(AppGroupTile), findsNothing);
  });

  test('one app of a group stays on its own', () {
    final rows = groupedApps(
      [_app('git'), _app('source_rank')],
      [_sources],
      {},
    );
    expect([for (final row in rows) row.app?.appId], ['git', 'source_rank']);
  });
}
