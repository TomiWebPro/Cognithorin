/// The installed-disabled lifecycle state must keep settings inspectable and
/// editable while marking them inactive: a saved-but-inactive setting has to
/// say so. These tests drive the real AppsTab with an in-memory service; no
/// socket, secure storage or platform channel is touched. They pin that the
/// Configure form shows the inactive notice only for a disabled installation,
/// stays a real editable action, and never echoes stored values.
library;

import 'dart:convert';

import 'package:cognithor_frontend/capabilities/browser/inactive_settings_notice.dart';
import 'package:cognithor_frontend/capabilities/browser/settings_apply_state.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _InactiveSettingsAppService extends AppService {
  _InactiveSettingsAppService({required this.apps, required this.installed})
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
      List<AgentAppRecord>.of(
        enabledOnly ? installed.where((a) => a.isEnabled) : installed,
      );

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
  late _InactiveSettingsAppService service;
  final cache = DataCache.instance;
  final agents = <AgentRecord>[AgentRecord(agentId: 'a1', name: 'Alpha')];

  setUp(() => cache.invalidateAll());
  tearDown(() => cache.invalidateAll());

  AppRecord appWithSchema() => AppRecord(
        appId: 'weather',
        name: 'Weather',
        manifest: jsonEncode({
          'config_schema': [
            {'name': 'max_rows', 'type': 'integer', 'label': 'Max rows', 'default': 20},
          ],
        }),
      );

  AgentAppRecord installation({bool enabled = false, String? config}) =>
      AgentAppRecord(
        agentId: 'a1',
        appId: 'weather',
        isEnabled: enabled,
        config: config,
      );

  Future<void> pumpAndConfigure(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppsTab(
            apiClient: ApiClient(),
            appService: service,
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
    await tester.ensureVisible(find.byIcon(Icons.settings));
    await pumpSettled(tester);
    await tester.tap(find.byIcon(Icons.settings));
    await pumpSettled(tester);
  }

  group('AppsTab inactive settings', () {
    testWidgets('a disabled capability marks its settings inactive but keeps '
        'them inspectable and editable', (tester) async {
      service = _InactiveSettingsAppService(
        apps: [appWithSchema()],
        installed: [installation(config: '{"max_rows": 30}')],
      );

      await pumpAndConfigure(tester);

      expect(find.text('Configure Weather for Alpha'), findsOneWidget);
      final notice = find.byType(InactiveSettingsNotice);
      expect(notice, findsOneWidget);
      expect(
        find.descendant(
          of: notice,
          matching: find.text(SettingsApplyState.inactiveNotice),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: notice,
          matching: find.text(SettingsApplyState.applyTimingGap),
        ),
        findsOneWidget,
      );
      // The stored value never appears in the explanation, which names only
      // the state and the backend gap. (The editable field itself legitimately
      // shows the stored value.)
      final tooltip = tester.widget<Tooltip>(
        find.descendant(of: notice, matching: find.byType(Tooltip)),
      );
      expect(tooltip.message, isNot(contains('30')));
      expect(
        find.descendant(of: notice, matching: find.textContaining('30')),
        findsNothing,
      );

      // The Save action stays real: nothing is disabled merely because the
      // capability is inactive (the backend has no validation/revision gate).
      final save = find.widgetWithText(FilledButton, 'Save');
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      await tester.tap(save);
      await pumpSettled(tester);
      expect(service.configSaves, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('an enabled capability shows no inactive notice', (
      tester,
    ) async {
      service = _InactiveSettingsAppService(
        apps: [appWithSchema()],
        installed: [installation(enabled: true)],
      );

      await pumpAndConfigure(tester);

      expect(find.text('Configure Weather for Alpha'), findsOneWidget);
      expect(find.text(SettingsApplyState.inactiveNotice), findsNothing);
      expect(find.text(SettingsApplyState.applyTimingGap), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an unavailable disabled capability never suggests an enable '
        'that cannot work', (tester) async {
      service = _InactiveSettingsAppService(
        apps: [
          AppRecord(
            appId: 'weather',
            name: 'Weather',
            isAvailable: false,
            manifest: appWithSchema().manifest,
          ),
        ],
        installed: [installation()],
      );

      await pumpAndConfigure(tester);

      expect(find.text('Configure Weather for Alpha'), findsOneWidget);
      expect(find.text(SettingsApplyState.cannotEnableNotice), findsOneWidget);
      expect(find.textContaining('Enable it'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an unavailable capability flagged enabled marks its settings '
        'inactive but keeps them editable', (tester) async {
      // The backend's enabled list returns this row because is_enabled is still
      // true, and Configure is still offered, so the form must not claim the
      // settings apply. No dead action is added and no value is echoed.
      service = _InactiveSettingsAppService(
        apps: [
          AppRecord(
            appId: 'weather',
            name: 'Weather',
            isAvailable: false,
            manifest: appWithSchema().manifest,
          ),
        ],
        installed: [installation(enabled: true)],
      );

      await pumpAndConfigure(tester);

      expect(find.text('Configure Weather for Alpha'), findsOneWidget);
      final notice = find.byType(InactiveSettingsNotice);
      expect(notice, findsOneWidget);
      expect(
        find.descendant(
          of: notice,
          matching: find.text(SettingsApplyState.unavailableNotice),
        ),
        findsOneWidget,
      );
      expect(find.text(SettingsApplyState.cannotEnableNotice), findsNothing);
      // Settings stay inspectable and the write action stays real: the backend
      // has no validation/revision gate to make Save dead here.
      final save = find.widgetWithText(FilledButton, 'Save');
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a disabled capability with no schema still explains itself '
        'once', (tester) async {
      // The schema-less path renders NoSettingsDialog; it must not also render
      // the new inactive notice, so the user sees one honest explanation.
      service = _InactiveSettingsAppService(
        apps: [AppRecord(appId: 'weather', name: 'Weather')],
        installed: [installation()],
      );

      await pumpAndConfigure(tester);

      expect(find.text('Settings for Weather'), findsOneWidget);
      expect(find.byType(InactiveSettingsNotice), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
