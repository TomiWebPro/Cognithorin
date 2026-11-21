/// Hermetic regression coverage for the two [AppsTab] dialogs' defensive
/// fallbacks and their dismiss/no-op paths. The existing AppsTab suites lock
/// the happy paths (typed config fields, manifest parameters/outputs/schema,
/// save success and failure) but three real behaviours had no assertions:
///   * a `manifest` that is not valid JSON, or that decodes to a non-object,
///     must still open the details dialog with only the base rows — no throw,
///   * an installed `config` that is not valid JSON must fall back to the
///     schema defaults when the config dialog prefills its controllers,
///   * dismissing either dialog (Cancel / Close) must be a pure no-op: no
///     service write, no snackbar, and no state leaking into a reopen.
///
/// All reads/writes go through the in-memory [AppService] fake below and the
/// [DataCache] singleton; no socket, platform channel or secure storage.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _FallbackFakeAppService extends AppService {
  _FallbackFakeAppService({required this.apps, required this.installed})
      : super(ApiClient());

  final List<AppRecord> apps;
  final List<AgentAppRecord> installed;
  final List<Map<String, dynamic>> configSaves = [];

  @override
  Future<List<AppRecord>> getApps({bool all = false}) async =>
      List<AppRecord>.unmodifiable(apps);

  @override
  Future<List<AgentAppRecord>> getAgentApps(
    String agentId, {
    bool enabledOnly = false,
  }) async =>
      List<AgentAppRecord>.of(installed);

  @override
  Future<AgentAppRecord> setAppConfig(
    String agentId,
    String appId,
    Map<String, dynamic> config,
  ) async {
    configSaves.add(Map<String, dynamic>.from(config));
    return AgentAppRecord(agentId: agentId, appId: appId);
  }
}

AppRecord _appWithSchema() => AppRecord(
      appId: 'weather',
      name: 'Weather',
      manifest: jsonEncode({
        'config_schema': [
          {'name': 'api_key', 'type': 'string', 'label': 'API Key', 'default': 'fallback'},
          {'name': 'retries', 'type': 'integer', 'label': 'Retries', 'default': 3},
        ],
      }),
    );

void main() {
  late _FallbackFakeAppService apps;
  late ApiClient apiClient;
  final cache = DataCache.instance;
  final agents = [AgentRecord(agentId: 'a1', name: 'Alpha')];

  setUp(() {
    cache.invalidateAll();
    apiClient = ApiClient();
  });

  tearDown(() => cache.invalidateAll());

  Future<void> pumpTab(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppsTab(
            apiClient: apiClient,
            appService: apps,
            agents: agents,
            onRefresh: () {},
          ),
        ),
      ),
    );
    await pumpSettled(tester);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await pumpSettled(tester);
    await tester.tap(finder);
    await pumpSettled(tester);
  }

  Future<void> openDetails(WidgetTester tester) async {
    await pumpTab(tester);
    await tap(tester, find.byType(ExpansionTile).first);
    await tap(tester, find.widgetWithText(TextButton, 'Details'));
    expect(find.text('App ID'), findsOneWidget);
  }

  Future<void> openConfig(WidgetTester tester) async {
    await pumpTab(tester);
    await tap(tester, find.byType(ExpansionTile).first);
    await tap(tester, find.byIcon(Icons.settings));
    expect(find.text('Configure Weather for Alpha'), findsOneWidget);
  }

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );

  TextEditingController controllerOf(WidgetTester tester, String label) =>
      tester.widget<TextField>(fieldByLabel(label)).controller!;

  group('details dialog manifest fallbacks', () {
    testWidgets('a non-JSON manifest still opens the dialog with base rows',
        (tester) async {
      apps = _FallbackFakeAppService(
        apps: [
          AppRecord(appId: 'weather', name: 'Weather', manifest: 'not json{'),
        ],
        installed: [],
      );

      await openDetails(tester);

      // jsonDecode throws; the caught error leaves manifest == {}, so only
      // the always-present detail rows render and no manifest section appears.
      expect(find.text('App ID'), findsOneWidget);
      expect(find.text('Type'), findsOneWidget);
      expect(find.textContaining('Parameters ('), findsNothing);
      expect(find.textContaining('Outputs ('), findsNothing);
      expect(find.textContaining('Config Schema ('), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a JSON manifest that is not an object takes the same fallback',
        (tester) async {
      apps = _FallbackFakeAppService(
        apps: [
          AppRecord(
            appId: 'weather',
            name: 'Weather',
            manifest: jsonEncode([1, 2, 3]),
          ),
        ],
        installed: [],
      );

      await openDetails(tester);

      // jsonDecode succeeds but the `as Map<String, dynamic>` cast throws and
      // is swallowed — the dialog must not crash on a drifted manifest shape.
      expect(find.text('App ID'), findsOneWidget);
      expect(find.textContaining('Parameters ('), findsNothing);
      expect(find.textContaining('Outputs ('), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('config dialog config fallback', () {
    testWidgets('a non-JSON installed config prefills schema defaults',
        (tester) async {
      apps = _FallbackFakeAppService(
        apps: [_appWithSchema()],
        installed: [
          AgentAppRecord(
            agentId: 'a1',
            appId: 'weather',
            config: 'not json{',
          ),
        ],
      );

      await openConfig(tester);

      // jsonDecode of installed.config throws; currentConfig stays {} so the
      // controllers fall back to each field's schema default.
      expect(controllerOf(tester, 'API Key').text, 'fallback');
      expect(controllerOf(tester, 'Retries').text, '3');
      expect(tester.takeException(), isNull);
    });
  });

  group('dialog dismiss is a no-op', () {
    testWidgets('config Cancel writes nothing, shows no snackbar and discards '
        'edits on reopen', (tester) async {
      apps = _FallbackFakeAppService(
        apps: [_appWithSchema()],
        installed: [AgentAppRecord(agentId: 'a1', appId: 'weather')],
      );

      await openConfig(tester);
      await tester.enterText(fieldByLabel('API Key'), 'typed-but-cancelled');
      await pumpSettled(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Configure Weather for Alpha'), findsNothing);
      expect(apps.configSaves, isEmpty);
      expect(find.byType(SnackBar), findsNothing);

      // Controllers are rebuilt on every _configureApp call, so the abandoned
      // edit must not survive into a fresh dialog.
      await tap(tester, find.byIcon(Icons.settings));
      await pumpSettled(tester);
      expect(controllerOf(tester, 'API Key').text, 'fallback');
      expect(apps.configSaves, isEmpty);
    });

    testWidgets('details Close only dismisses the dialog', (tester) async {
      apps = _FallbackFakeAppService(
        apps: [_appWithSchema()],
        installed: [AgentAppRecord(agentId: 'a1', appId: 'weather')],
      );

      await openDetails(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Close'));
      await tester.pumpAndSettle();

      expect(find.text('App ID'), findsNothing);
      expect(apps.configSaves, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
