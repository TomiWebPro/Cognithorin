/// An installed capability whose manifest declares no config fields still
/// offers a Configure control. That control must never be a dead action that
/// only shows an error: the lifecycle browser must explain honestly that there
/// are no fields to edit and whether a stored configuration exists, without
/// inventing a form or echoing stored values.
///
/// Reads/writes go through the in-memory [AppService] fake and the [DataCache]
/// singleton; no socket, secure storage or platform channel is touched.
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

class _NoSettingsFakeAppService extends AppService {
  _NoSettingsFakeAppService({required this.apps, required this.installed})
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
  Future<AgentAppRecord> getAgentApp(String agentId, String appId) async =>
      installed.firstWhere(
        (record) => record.appId == appId,
        orElse: () => AgentAppRecord(agentId: agentId, appId: appId),
      );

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

void main() {
  late _NoSettingsFakeAppService apps;
  late ApiClient apiClient;
  final cache = DataCache.instance;
  final agents = <AgentRecord>[AgentRecord(agentId: 'a1', name: 'Alpha')];

  setUp(() {
    cache.invalidateAll();
    apiClient = ApiClient();
  });

  tearDown(() => cache.invalidateAll());

  /// No manifest and no config-schema route: there are genuinely no fields.
  AppRecord zeroConfigApp() => AppRecord(appId: 'weather', name: 'Weather');

  Future<void> pumpTab(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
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
    await tester.ensureVisible(find.byType(ExpansionTile).first);
    await pumpSettled(tester);
    await tester.tap(find.byType(ExpansionTile).first);
    await pumpSettled(tester);
  }

  Future<void> tapConfigure(WidgetTester tester) async {
    await tester.ensureVisible(find.byIcon(Icons.settings));
    await pumpSettled(tester);
    await tester.tap(find.byIcon(Icons.settings));
    await pumpSettled(tester);
  }

  testWidgets('Configure with no schema explains why instead of erroring',
      (tester) async {
    apps = _NoSettingsFakeAppService(
      apps: [zeroConfigApp()],
      installed: [AgentAppRecord(agentId: 'a1', appId: 'weather')],
    );

    await pumpTab(tester);
    await tapConfigure(tester);

    // The control is real: it opens a readable view, not a snackbar error.
    expect(find.text('Settings for Weather'), findsOneWidget);
    expect(find.textContaining('no configurable fields'), findsOneWidget);
    expect(find.textContaining('No configuration is stored'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(apps.configSaves, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Configure with no schema reports a stored config without '
      'echoing its values', (tester) async {
    apps = _NoSettingsFakeAppService(
      apps: [zeroConfigApp()],
      installed: [
        AgentAppRecord(
          agentId: 'a1',
          appId: 'weather',
          config: '{"api_key":"super-secret"}',
        ),
      ],
    );

    await pumpTab(tester);
    await tapConfigure(tester);

    expect(find.text('Settings for Weather'), findsOneWidget);
    expect(find.textContaining('A configuration is stored'), findsOneWidget);
    expect(find.textContaining('super-secret'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(apps.configSaves, isEmpty);
    expect(tester.takeException(), isNull);

    // Closing is a pure no-op.
    await tester.tap(find.widgetWithText(TextButton, 'Close'));
    await tester.pumpAndSettle();
    expect(find.text('Settings for Weather'), findsNothing);
    expect(apps.configSaves, isEmpty);
  });

  testWidgets('a malformed scalar schema is reported as a broken descriptor',
      (tester) async {
    apps = _NoSettingsFakeAppService(
      apps: [
        AppRecord(
          appId: 'weather',
          name: 'Weather',
          manifest: jsonEncode({'config_schema': 'not-a-list'}),
        ),
      ],
      installed: [AgentAppRecord(agentId: 'a1', appId: 'weather')],
    );

    await pumpTab(tester);
    await tapConfigure(tester);

    // A corrupted descriptor is not a genuinely schema-less capability; its
    // established defensive report stays, and no inspect view is invented.
    expect(find.text('This app has no configurable settings'), findsOneWidget);
    expect(find.text('Settings for Weather'), findsNothing);
    expect(apps.configSaves, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
