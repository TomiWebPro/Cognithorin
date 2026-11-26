import 'package:cognithor_frontend/capabilities/browser/missing_sources.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// In-memory [AppService] for the lifecycle views. Writes are recorded so a
/// test can prove a withheld control never dispatches a backend call.
class MissingSourcesAppService extends AppService {
  MissingSourcesAppService() : super(ApiClient());

  List<AppRecord> apps = <AppRecord>[];
  final Map<String, List<AgentAppRecord>> _installed = {};
  final List<String> uninstallCalls = <String>[];
  List<TabRecord> tabs = <TabRecord>[];

  void seed(String agentId, AgentAppRecord record) =>
      _installed.putIfAbsent(agentId, () => <AgentAppRecord>[]).add(record);

  @override
  Future<List<AppRecord>> getApps({bool all = false}) async =>
      List<AppRecord>.unmodifiable(apps);

  @override
  Future<List<AgentAppRecord>> getAgentApps(
    String agentId, {
    bool enabledOnly = false,
  }) async =>
      List<AgentAppRecord>.of(_installed[agentId] ?? const <AgentAppRecord>[]);

  @override
  Future<List<TabRecord>> getAgentTabs(String agentId) async =>
      List<TabRecord>.of(tabs);

  @override
  Future<DeleteResult> uninstallApp(String agentId, String appId) async {
    uninstallCalls.add('$agentId:$appId');
    return const DeleteResult(deleted: true);
  }
}

void main() {
  late MissingSourcesAppService apps;
  final cache = DataCache.instance;
  final agents = <AgentRecord>[AgentRecord(agentId: 'a1', name: 'Alpha')];

  setUp(() {
    cache.invalidateAll();
    apps = MissingSourcesAppService();
  });

  tearDown(() => cache.invalidateAll());

  Future<void> pumpApps(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppsTab(
            apiClient: ApiClient(),
            appService: apps,
            agents: agents,
            onRefresh: () {},
          ),
        ),
      ),
    );
    await pumpSettled(tester);
  }

  Finder missingCardUninstall() => find.byTooltip('Uninstall');

  group('AppsTab unavailable (source missing) installations', () {
    testWidgets('an installation with no catalog row is shown with its '
        'unavailable reason and no dead actions', (tester) async {
      apps.apps = [
        AppRecord(appId: 'weather', name: 'Weather', isAvailable: true),
      ];
      apps.seed(
        'a1',
        AgentAppRecord(
          agentId: 'a1',
          appId: 'gone',
          config: '{"api_key":"secret"}',
        ),
      );

      await pumpApps(tester);

      expect(find.text('Unavailable installations'), findsOneWidget);
      expect(find.text('gone'), findsWidgets);
      // The Enabled Apps card flags this orphan too, so scope the reason to the
      // dedicated Unavailable installations card.
      final missingCard = find.ancestor(
        of: find.text('Unavailable installations'),
        matching: find.byType(Card),
      );
      expect(
        find.descendant(
            of: missingCard,
            matching: find.textContaining('Capability source is missing')),
        findsOneWidget,
      );
      expect(find.textContaining(MissingSourceInstallation.configNotice),
          findsOneWidget);
      // Stored values are never echoed into a readable surface.
      expect(find.textContaining('secret'), findsNothing);

      // No enable switch and no Configure action: neither can work without a
      // source. The only offered action is the real uninstall).
      expect(find.byType(Switch), findsNothing);
      expect(find.byIcon(Icons.settings), findsNothing);
      expect(missingCardUninstall(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('uninstall explains its impact and only acts on confirmation',
        (tester) async {
      apps.apps = [
        AppRecord(appId: 'weather', name: 'Weather', isAvailable: true),
      ];
      apps.seed('a1', AgentAppRecord(agentId: 'a1', appId: 'gone'));
      apps.tabs = [TabRecord(tabId: 't1', appId: 'gone')];

      await pumpApps(tester);
      await tester.tap(missingCardUninstall());
      await pumpSettled(tester);

      expect(find.text('Uninstall app'), findsOneWidget);
      expect(find.textContaining('1 open tab for this app'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await pumpSettled(tester);
      expect(apps.uninstallCalls, isEmpty);

      await tester.tap(missingCardUninstall());
      await pumpSettled(tester);
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Uninstall'));
      await pumpSettled(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Uninstall'));
      await pumpSettled(tester);
      expect(apps.uninstallCalls, ['a1:gone']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a catalog row flagged unavailable is not duplicated here',
        (tester) async {
      apps.apps = [
        AppRecord(appId: 'weather', name: 'Weather', isAvailable: false),
      ];
      apps.seed('a1', AgentAppRecord(agentId: 'a1', appId: 'weather'));

      await pumpApps(tester);

      // The regular catalog card renders this state with its lifecycle badge;
      // this view must not double-report it.
      expect(find.text('Unavailable installations'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
