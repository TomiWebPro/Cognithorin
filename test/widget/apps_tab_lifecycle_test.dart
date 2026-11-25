import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Minimal in-memory [AppService]. The lifecycle view only needs the registry
/// list and per-agent installations; writes are recorded so a test can prove a
/// withheld control never dispatches a backend call.
class LifecycleAppService extends AppService {
  LifecycleAppService() : super(ApiClient());

  List<AppRecord> apps = <AppRecord>[];
  final Map<String, List<AgentAppRecord>> _installed = {};
  final List<String> enableCalls = <String>[];
  final List<String> disableCalls = <String>[];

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
  Future<AgentAppRecord> getAgentApp(String agentId, String appId) async =>
      AgentAppRecord(agentId: agentId, appId: appId);

  @override
  Future<AgentAppRecord> enableApp(String agentId, String appId) async {
    enableCalls.add('$agentId:$appId');
    return AgentAppRecord(agentId: agentId, appId: appId, isEnabled: true);
  }

  @override
  Future<AgentAppRecord> disableApp(String agentId, String appId) async {
    disableCalls.add('$agentId:$appId');
    return AgentAppRecord(agentId: agentId, appId: appId, isEnabled: false);
  }
}

void main() {
  late LifecycleAppService apps;
  final cache = DataCache.instance;
  final agents = <AgentRecord>[AgentRecord(agentId: 'a1', name: 'Alpha')];

  setUp(() {
    cache.invalidateAll();
    apps = LifecycleAppService();
  });

  tearDown(() => cache.invalidateAll());

  AppRecord app({bool available = true}) =>
      AppRecord(appId: 'weather', name: 'Weather', isAvailable: available);

  AgentAppRecord installed({bool enabled = false}) =>
      AgentAppRecord(agentId: 'a1', appId: 'weather', isEnabled: enabled);

  Future<void> pumpApps(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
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

  Future<void> expandFirstApp(WidgetTester tester) async {
    await tester.ensureVisible(find.byType(ExpansionTile).first);
    await pumpSettled(tester);
    await tester.tap(find.byType(ExpansionTile).first);
    await pumpSettled(tester);
  }

  group('AppsTab capability lifecycle states', () {
    testWidgets('unavailable installation is explained, cannot be enabled and '
        'keeps settings inspectable', (tester) async {
      apps.apps = [app(available: false)];
      apps.seed('a1', installed());

      await pumpApps(tester);
      await expandFirstApp(tester);

      expect(find.text('Unavailable'), findsOneWidget);
      expect(find.textContaining('cannot be enabled'), findsOneWidget);

      // The enable/disable control is inert and explains itself via tooltip.
      // No callback means a tap cannot dispatch a write.
      final sw = tester.widget<Switch>(find.byType(Switch));
      expect(sw.onChanged, isNull);
      expect(apps.enableCalls, isEmpty);
      expect(apps.disableCalls, isEmpty);

      // Settings stay inspectable; uninstall remains a real, working action.
      expect(find.byIcon(Icons.settings), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is Icon && w.icon == Icons.delete_outline && w.size == 18,
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('installed-disabled app shows its state and can be enabled', (
      tester,
    ) async {
      apps.apps = [app()];
      apps.seed('a1', installed());

      await pumpApps(tester);
      await expandFirstApp(tester);

      expect(find.text('Installed, disabled'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('enabled app shows its state and can still be disabled', (
      tester,
    ) async {
      apps.apps = [app()];
      apps.seed('a1', installed(enabled: true));

      await pumpApps(tester);
      await expandFirstApp(tester);

      expect(find.text('Enabled'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a not-installed app shows available state with no enable '
        'control', (tester) async {
      apps.apps = [app()];

      await pumpApps(tester);
      await expandFirstApp(tester);

      expect(find.text('Available'), findsOneWidget);
      expect(find.byIcon(Icons.download), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
