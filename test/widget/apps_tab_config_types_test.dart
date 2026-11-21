import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Locks the AppsTab config-dialog behaviour for the config field types the
/// backend's data-driven apps actually declare (cross-checked against the
/// `config_schema` blocks of `claim_audit`, `source_compare`, `relevance_score`,
/// `loop_control` and `notify` manifests): `string`, `integer`, `boolean`,
/// `number`, `float`, `list`, `object` and `password`.
///
/// Only `boolean` and `integer` get specialised treatment in the dialog. Every
/// other type falls through to a plain [TextField] whose text is sent as a raw
/// string on save — which is compatible with the backend (e.g. `claim_audit`
/// handler coerces `tolerance` with `_float`). No network, secure storage or
/// platform channels are touched: all reads/writes go through this in-memory
/// [AppService] fake and the [DataCache] singleton.
class _ConfigFakeAppService extends AppService {
  _ConfigFakeAppService({required this.apps, required this.installed})
      : super(ApiClient());

  final List<AppRecord> apps;
  List<AgentAppRecord> installed;
  final List<Map<String, dynamic>> savedConfigs = [];

  @override
  Future<List<AppRecord>> getApps({bool all = false}) async => apps;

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
    savedConfigs.add(Map<String, dynamic>.from(config));
    return AgentAppRecord(agentId: agentId, appId: appId);
  }
}

AppRecord _appWithSchema() => AppRecord(
      appId: 'claim_audit',
      name: 'Claim Audit',
      manifest: jsonEncode({
        'config_schema': [
          {
            'name': 'tolerance',
            'type': 'number',
            'description': 'Agreement tolerance',
            'default': 0.0,
          },
          {
            'name': 'api_key',
            'type': 'password',
            'label': 'API Key',
            'description': 'Optional bearer token',
            'default': '',
          },
          {'name': 'stopwords_extra', 'type': 'list', 'default': []},
          {'name': 'context', 'type': 'object', 'default': {}},
          {
            'name': 'max_rows',
            'type': 'integer',
            'label': 'Max Rows',
            'default': 30,
          },
          {'name': 'verbose', 'type': 'boolean', 'default': false},
        ],
      }),
    );

void main() {
  late _ConfigFakeAppService apps;
  late ApiClient apiClient;
  late List<AgentRecord> agents;
  final cache = DataCache.instance;

  setUp(() {
    cache.invalidateAll();
    apiClient = ApiClient();
    agents = [AgentRecord(agentId: 'a1', name: 'Alpha')];
    apps = _ConfigFakeAppService(
      apps: [_appWithSchema()],
      installed: [AgentAppRecord(agentId: 'a1', appId: 'claim_audit')],
    );
  });

  tearDown(() => cache.invalidateAll());

  TextField fieldByLabel(WidgetTester tester, String label) =>
      tester.widget<TextField>(find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      ));

  Future<void> openConfigDialog(WidgetTester tester) async {
    // Two mini FABs overlay the bottom-right on the default surface and can
    // swallow the settings-icon tap; a taller surface keeps rows tappable.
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

    await tester.ensureVisible(find.byIcon(Icons.settings));
    await pumpSettled(tester);
    await tester.tap(find.byIcon(Icons.settings));
    await pumpSettled(tester);

    expect(find.text('Configure Claim Audit for Alpha'), findsOneWidget);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpSettled(tester);
  }

  group('AppsTab config dialog field types', () {
    testWidgets('renders only boolean as a checkbox and the rest as text '
        'fields with numeric keyboard only for integer', (tester) async {
      await openConfigDialog(tester);

      // Six schema fields: five TextFields + one boolean checkbox.
      expect(find.byType(CheckboxListTile), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(5));

      // Label falls back to the raw field name when no `label` is supplied;
      // description becomes the hint text.
      expect(fieldByLabel(tester, 'tolerance').decoration!.hintText,
          'Agreement tolerance');
      expect(fieldByLabel(tester, 'API Key').decoration!.hintText,
          'Optional bearer token');
      expect(fieldByLabel(tester, 'stopwords_extra'), isNotNull);

      // `integer` gets the plain numeric keyboard; `number` / `float` get the
      // decimal-capable one.
      expect(fieldByLabel(tester, 'Max Rows').keyboardType,
          TextInputType.number);
      expect(fieldByLabel(tester, 'tolerance').keyboardType,
          const TextInputType.numberWithOptions(decimal: true));

      // Secrets stay masked by default.
      expect(fieldByLabel(tester, 'API Key').obscureText, isTrue);
    });

    testWidgets('prefills defaults and saves every value with its declared '
        'schema type', (tester) async {
      await openConfigDialog(tester);

      // Defaults are rendered with `current?.toString()`, not JSON encoding.
      expect(fieldByLabel(tester, 'tolerance').controller!.text, '0.0');
      expect(fieldByLabel(tester, 'stopwords_extra').controller!.text, '[]');
      expect(fieldByLabel(tester, 'context').controller!.text, '{}');
      expect(fieldByLabel(tester, 'Max Rows').controller!.text, '30');

      await save(tester);

      expect(apps.savedConfigs, [
        {
          'tolerance': 0.0,
          'api_key': '',
          'stopwords_extra': <dynamic>[],
          'context': <String, dynamic>{},
          'max_rows': 30,
          'verbose': false,
        },
      ]);
    });

    testWidgets('edited number/list values are saved typed and password stays '
        'a raw string', (tester) async {
      await openConfigDialog(tester);

      await tester.enterText(find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'tolerance',
      ), '0.35');
      await tester.enterText(find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'stopwords_extra',
      ), '["a","b"]');
      await tester.enterText(find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'API Key',
      ), 'topsecret');
      await pumpSettled(tester);

      await save(tester);

      expect(apps.savedConfigs, [
        {
          'tolerance': 0.35,
          'api_key': 'topsecret',
          'stopwords_extra': ['a', 'b'],
          'context': <String, dynamic>{},
          'max_rows': 30,
          'verbose': false,
        },
      ]);
    });

    testWidgets('an installed config overrides defaults and round-trips '
        'typed for a number field', (tester) async {
      apps.installed = [
        AgentAppRecord(
          agentId: 'a1',
          appId: 'claim_audit',
          config: jsonEncode({'tolerance': 0.5, 'api_key': 'existing'}),
        ),
      ];

      await openConfigDialog(tester);

      expect(fieldByLabel(tester, 'tolerance').controller!.text, '0.5');
      expect(fieldByLabel(tester, 'API Key').controller!.text, 'existing');
      // Fields absent from the installed config still fall back to the schema
      // default (a list rendered via Dart toString).
      expect(fieldByLabel(tester, 'stopwords_extra').controller!.text, '[]');

      await save(tester);

      expect(apps.savedConfigs.single['tolerance'], 0.5);
      expect(apps.savedConfigs.single['api_key'], 'existing');
    });
  });
}
