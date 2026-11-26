import 'package:cognithor_frontend/capabilities/browser/capability_lifecycle.dart';
import 'package:cognithor_frontend/capabilities/browser/capability_state_badge.dart';
import 'package:cognithor_frontend/capabilities/browser/capability_state_chip.dart';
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
  final List<String> uninstallCalls = <String>[];
  List<TabRecord> tabs = <TabRecord>[];
  bool failTabs = false;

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

  @override
  Future<List<TabRecord>> getAgentTabs(String agentId) async {
    if (failTabs) throw StateError('tabs failed');
    return List<TabRecord>.of(tabs);
  }

  @override
  Future<DeleteResult> uninstallApp(String agentId, String appId) async {
    uninstallCalls.add('$agentId:$appId');
    return const DeleteResult(deleted: true);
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

  /// Per-agent uninstall icon (size 18); the registry-level unregister icon is
  /// size 16, so scope the finder to avoid tapping the wrong action.
  Finder uninstallButton() => find.byWidgetPredicate(
        (w) => w is Icon && w.icon == Icons.delete_outline && w.size == 18,
      );

  Future<void> tapUninstall(WidgetTester tester) async {
    await tester.ensureVisible(uninstallButton());
    await pumpSettled(tester);
    await tester.tap(uninstallButton());
    await pumpSettled(tester);
  }

  group('AppsTab capability lifecycle states', () {
    testWidgets('unavailable installation is explained, cannot be enabled and '
        'keeps settings inspectable', (tester) async {
      apps.apps = [app(available: false)];
      apps.seed('a1', installed());

      await pumpApps(tester);
      await expandFirstApp(tester);

      // The Enabled Apps card now also flags this unavailable row, so scope the
      // state assertions to the per-agent catalog card.
      final catalogTile = find.byType(ExpansionTile);
      // The collapsed row now carries a chip with the same label, so scope the
      // expanded-badge assertion to the badge itself.
      final catalogBadge = find.descendant(
          of: catalogTile, matching: find.byType(CapabilityStateBadge));
      expect(
        find.descendant(
            of: catalogBadge, matching: find.text('Unavailable')),
        findsOneWidget,
      );
      expect(
        find.descendant(
            of: catalogTile, matching: find.textContaining('cannot be enabled')),
        findsOneWidget,
      );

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

      expect(
        find.descendant(
            of: find.byType(CapabilityStateBadge),
            matching: find.text('Installed, disabled')),
        findsOneWidget,
      );
      // The browser must show the truthful backend gap for this state: the
      // tool surface goes inactive but open tabs are not archived.
      expect(
        find.textContaining(CapabilityLifecycle.disabledTabsNotice),
        findsOneWidget,
      );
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

      expect(
        find.descendant(
            of: find.byType(CapabilityStateBadge),
            matching: find.text('Enabled')),
        findsOneWidget,
      );
      expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a not-installed app shows available state with no enable '
        'control', (tester) async {
      apps.apps = [app()];

      await pumpApps(tester);
      await expandFirstApp(tester);

      expect(
        find.descendant(
            of: find.byType(CapabilityStateBadge),
            matching: find.text('Available')),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.download), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('uninstall explains its tab and config impact before acting',
        (tester) async {
      apps.apps = [app()];
      apps.seed(
        'a1',
        AgentAppRecord(
          agentId: 'a1',
          appId: 'weather',
          config: '{"api_key":"x"}',
        ),
      );
      apps.tabs = [
        TabRecord(tabId: 't1', appId: 'weather'),
        TabRecord(tabId: 't2', appId: 'weather'),
        TabRecord(tabId: 't3', appId: 'other'),
      ];

      await pumpApps(tester);
      await expandFirstApp(tester);
      await tapUninstall(tester);

      expect(find.text('Uninstall app'), findsOneWidget);
      expect(find.textContaining('2 open tabs for this app'), findsOneWidget);
      expect(find.textContaining('configuration will be removed'), findsOneWidget);
      expect(find.textContaining('no retention choice'), findsOneWidget);

      // Cancel is a real no-op: no backend write is dispatched.
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await pumpSettled(tester);
      expect(apps.uninstallCalls, isEmpty);

      // Confirming performs the one destructive action.
      await tapUninstall(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Uninstall'));
      await pumpSettled(tester);
      expect(apps.uninstallCalls, ['a1:weather']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('uninstall reports unknown tabs when the tab read fails but '
        'still allows the action', (tester) async {
      apps.apps = [app()];
      apps.seed('a1', installed());
      apps.failTabs = true;

      await pumpApps(tester);
      await expandFirstApp(tester);
      await tapUninstall(tester);

      expect(find.textContaining('Open tabs could not be checked'), findsOneWidget);
      expect(find.textContaining('no retention choice'), findsOneWidget);
      expect(apps.uninstallCalls, isEmpty);

      await tester.tap(find.widgetWithText(FilledButton, 'Uninstall'));
      await pumpSettled(tester);
      expect(apps.uninstallCalls, ['a1:weather']);
      expect(tester.takeException(), isNull);
    });
  });

  group('AppsTab collapsed capability states', () {
    testWidgets('each collapsed row states the selected agent lifecycle '
        'without being expanded', (tester) async {
      apps.apps = [app()];
      apps.seed('a1', installed());

      await pumpApps(tester);

      final tile = find.byType(ExpansionTile);
      expect(tile, findsOneWidget);
      expect(tester.widget<ExpansionTile>(tile).initiallyExpanded, isFalse);
      expect(
        find.descendant(of: tile, matching: find.byType(CapabilityStateChip)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tile, matching: find.text('Installed, disabled')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('an unavailable app is marked before expansion and keeps its '
        'reason inspectable', (tester) async {
      apps.apps = [app(available: false)];
      apps.seed('a1', installed());

      await pumpApps(tester);

      final tile = find.byType(ExpansionTile);
      final chip = find.descendant(
          of: tile, matching: find.byType(CapabilityStateChip));
      expect(chip, findsOneWidget);
      expect(
        find.descendant(of: tile, matching: find.text('Unavailable')),
        findsOneWidget,
      );
      final tooltip = tester.widget<Tooltip>(
        find.descendant(of: chip, matching: find.byType(Tooltip)),
      );
      expect(tooltip.message, contains('cannot be enabled'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('no agent means no guessed state on the collapsed row',
        (tester) async {
      apps.apps = [app()];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AppsTab(
            apiClient: ApiClient(),
            appService: apps,
            agents: const <AgentRecord>[],
            onRefresh: () {},
          ),
        ),
      ));
      await pumpSettled(tester);

      expect(find.byType(CapabilityStateChip), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
