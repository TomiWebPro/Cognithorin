import 'dart:async';
import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Hand fake that lets a test hold an enable/disable write open with a
/// [Completer]. The stock [FakeAppService] in `apps_tab_test.dart` resolves
/// immediately, so the `_togglingApps` busy branch (spinner instead of the
/// Switch, re-entry guard, `finally` cleanup) is unreachable with it.
class GatedAppService extends AppService {
  GatedAppService() : super(ApiClient());

  List<AppRecord> apps = <AppRecord>[];
  final Map<String, List<AgentAppRecord>> _installed = {};

  /// When set, both enable and disable await it before mutating state.
  Completer<void>? toggleGate;
  Object? toggleError;

  final List<String> enableCalls = <String>[];
  final List<String> disableCalls = <String>[];

  void seedInstalled(String agentId, AgentAppRecord record) =>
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
  Future<AgentAppRecord> enableApp(String agentId, String appId) async {
    enableCalls.add('$agentId:$appId');
    if (toggleGate != null) await toggleGate!.future;
    if (toggleError != null) throw toggleError!;
    _setEnabled(agentId, appId, true);
    return AgentAppRecord(agentId: agentId, appId: appId, isEnabled: true);
  }

  @override
  Future<AgentAppRecord> disableApp(String agentId, String appId) async {
    disableCalls.add('$agentId:$appId');
    if (toggleGate != null) await toggleGate!.future;
    if (toggleError != null) throw toggleError!;
    _setEnabled(agentId, appId, false);
    return AgentAppRecord(agentId: agentId, appId: appId, isEnabled: false);
  }

  @override
  Future<AgentAppRecord> setAppConfig(String agentId, String appId,
          Map<String, dynamic> config) async =>
      AgentAppRecord(agentId: agentId, appId: appId);

  void _setEnabled(String agentId, String appId, bool value) {
    final list = _installed[agentId];
    if (list == null) return;
    final idx = list.indexWhere((a) => a.appId == appId);
    if (idx < 0) return;
    final old = list[idx];
    list[idx] = AgentAppRecord(
      id: old.id,
      agentId: old.agentId,
      appId: old.appId,
      isEnabled: value,
      config: old.config,
      installedAt: old.installedAt,
      updatedAt: old.updatedAt,
    );
  }
}

void main() {
  late GatedAppService apps;
  final cache = DataCache.instance;
  final agents = <AgentRecord>[AgentRecord(agentId: 'a1', name: 'Alpha')];

  setUp(() {
    cache.invalidateAll();
    apps = GatedAppService();
  });

  tearDown(() => cache.invalidateAll());

  AppRecord weather({String? manifest}) => AppRecord(
        appId: 'weather',
        name: 'Weather',
        manifest: manifest,
      );

  Future<void> pumpApps(WidgetTester tester, AppRecord app) async {
    apps.apps = [app];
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
  }

  Future<void> expandFirstApp(WidgetTester tester) async {
    final tile = find.byType(ExpansionTile).first;
    await tester.ensureVisible(tile);
    await pumpSettled(tester);
    await tester.tap(tile);
    await pumpSettled(tester);
  }

  Future<void> tapFirstSwitch(WidgetTester tester) async {
    final sw = find.byType(Switch);
    await tester.ensureVisible(sw);
    await pumpSettled(tester);
    await tester.tap(sw);
    await pumpSettled(tester);
  }

  group('AppsTab in-flight toggle', () {
    testWidgets('a pending enable replaces the Switch with a spinner and '
        'blocks a second write until it lands', (tester) async {
      apps.seedInstalled(
        'a1',
        AgentAppRecord(agentId: 'a1', appId: 'weather', isEnabled: false),
      );
      apps.toggleGate = Completer<void>();

      await pumpApps(tester, weather());
      await expandFirstApp(tester);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);

      await tapFirstSwitch(tester);
      await tester.pump();

      // The write is dispatched and held open: the optimistic flip is hidden
      // behind the busy indicator, and the Switch is gone so it cannot be
      // tapped again to queue a duplicate enable.
      expect(apps.enableCalls, ['a1:weather']);
      expect(apps.disableCalls, isEmpty);
      expect(find.byType(Switch), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.tap(find.byType(CircularProgressIndicator));
      await tester.pump();
      expect(apps.enableCalls, hasLength(1));

      apps.toggleGate!.complete();
      await pumpSettled(tester);

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(Switch), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect(apps.enableCalls, hasLength(1));
    });

    testWidgets('a pending disable settles to disabled and clears the busy '
        'state', (tester) async {
      apps.seedInstalled(
        'a1',
        AgentAppRecord(agentId: 'a1', appId: 'weather', isEnabled: true),
      );
      apps.toggleGate = Completer<void>();

      await pumpApps(tester, weather());
      await expandFirstApp(tester);
      await tapFirstSwitch(tester);
      await tester.pump();

      expect(apps.disableCalls, ['a1:weather']);
      expect(find.byType(Switch), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      apps.toggleGate!.complete();
      await pumpSettled(tester);

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    });

    testWidgets('a failed toggle rolls back, clears the busy flag and allows '
        'a later retry', (tester) async {
      apps.seedInstalled(
        'a1',
        AgentAppRecord(agentId: 'a1', appId: 'weather', isEnabled: false),
      );
      apps.toggleGate = Completer<void>();

      await pumpApps(tester, weather());
      await expandFirstApp(tester);
      await tapFirstSwitch(tester);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      apps.toggleError = StateError('enable failed');
      apps.toggleGate!.completeError(StateError('enable failed'));
      await pumpSettled(tester);

      // The `finally` block removes the key from `_togglingApps`: the spinner
      // is gone, the switch is interactive again and rolled back to off.
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNotNull);
      expect(find.textContaining('enable failed'), findsOneWidget);

      // A subsequent tap must be accepted — proving the re-entry guard was
      // released even though the write failed.
      apps.toggleGate = null;
      apps.toggleError = null;
      await tapFirstSwitch(tester);

      expect(apps.enableCalls, ['a1:weather', 'a1:weather']);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    });
  });

  group('AppsTab malformed backend manifest/config', () {
    Future<void> openDetails(WidgetTester tester) async {
      final btn = find.widgetWithText(TextButton, 'Details');
      await tester.ensureVisible(btn);
      await pumpSettled(tester);
      await tester.tap(btn);
      await pumpSettled(tester);
    }

    Future<void> openConfigure(WidgetTester tester) async {
      // The configure action only exists on an installed row.
      final btn = find.byIcon(Icons.settings);
      await tester.ensureVisible(btn);
      await pumpSettled(tester);
      await tester.tap(btn);
      await pumpSettled(tester);
    }

    Finder fieldByLabel(String label) => find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == label,
        );

    testWidgets('a non-JSON manifest shows base fields and no manifest '
        'sections without crashing', (tester) async {
      await pumpApps(tester, weather(manifest: 'not-json'));
      await expandFirstApp(tester);
      await openDetails(tester);

      // The `catch (_) {}` around jsonDecode leaves an empty manifest, so the
      // dialog still renders the server-owned base rows but none of the
      // manifest-derived sections.
      expect(find.text('App ID'), findsOneWidget);
      expect(find.text('Name'), findsOneWidget);
      expect(find.text('Weather'), findsWidgets);
      expect(find.textContaining('Parameters ('), findsNothing);
      expect(find.textContaining('Outputs ('), findsNothing);
      expect(find.textContaining('Config Schema ('), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a non-JSON manifest makes Configure explain the missing '
        'settings form', (tester) async {
      apps.seedInstalled(
        'a1',
        AgentAppRecord(agentId: 'a1', appId: 'weather'),
      );

      await pumpApps(tester, weather(manifest: 'not-json'));
      await expandFirstApp(tester);
      await openConfigure(tester);

      expect(find.text('Settings for Weather'), findsOneWidget);
      expect(find.textContaining('no configurable fields'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('malformed installed config falls back to schema defaults',
        (tester) async {
      apps.seedInstalled(
        'a1',
        AgentAppRecord(agentId: 'a1', appId: 'weather', config: 'garbage'),
      );
      await pumpApps(
        tester,
        weather(
          manifest: jsonEncode({
            'config_schema': [
              {
                'name': 'api_key',
                'type': 'string',
                'label': 'API Key',
                'default': 'fallback',
              },
              {
                'name': 'retries',
                'type': 'integer',
                'label': 'Retries',
                'default': 3,
              },
            ],
          }),
        ),
      );
      await expandFirstApp(tester);
      await openConfigure(tester);

      // A non-JSON config is swallowed and the schema defaults are prefilled.
      expect(
        tester.widget<TextField>(fieldByLabel('API Key')).controller!.text,
        'fallback',
      );
      expect(
        tester.widget<TextField>(fieldByLabel('Retries')).controller!.text,
        '3',
      );
      expect(tester.takeException(), isNull);
    });
  });
}
