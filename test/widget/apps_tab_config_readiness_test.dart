/// The Apps tab must make the needs-configuration condition readable without
/// pretending the backend validates settings: an installed app whose manifest
/// declares a required field with no stored value shows a truthful note, while
/// Configure stays a real, working control. These tests drive the real AppsTab
/// with an in-memory service; no socket or platform channel is touched.
library;

import 'dart:convert';

import 'package:cognithor_frontend/capabilities/browser/capability_state_chip.dart';
import 'package:cognithor_frontend/capabilities/browser/config_readiness.dart';
import 'package:cognithor_frontend/capabilities/browser/config_readiness_chip.dart';
import 'package:cognithor_frontend/capabilities/browser/config_readiness_notice.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _ReadinessAppService extends AppService {
  _ReadinessAppService({required this.apps, required this.installed})
      : super(ApiClient());

  List<AppRecord> apps;
  List<AgentAppRecord> installed;
  final List<String> enabledCalls = <String>[];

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
  Future<AgentAppRecord> enableApp(String agentId, String appId) async {
    enabledCalls.add('$agentId:$appId');
    return AgentAppRecord(agentId: agentId, appId: appId, isEnabled: true);
  }
}

void main() {
  late _ReadinessAppService service;
  final cache = DataCache.instance;
  final agents = <AgentRecord>[AgentRecord(agentId: 'a1', name: 'Alpha')];

  setUp(() {
    cache.invalidateAll();
    service = _ReadinessAppService(
      apps: [
        AppRecord(
          appId: 'weather',
          name: 'Weather',
          manifest: jsonEncode({
            'config_schema': [
              {'name': 'api_key', 'type': 'string', 'required': true},
              {'name': 'max_rows', 'type': 'integer', 'required': false},
            ],
          }),
        ),
      ],
      installed: [
        AgentAppRecord(agentId: 'a1', appId: 'weather', isEnabled: false),
      ],
    );
  });

  tearDown(() => cache.invalidateAll());

  Future<void> pump(WidgetTester tester) async {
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
  }

  Future<void> pumpAndExpand(WidgetTester tester) async {
    await pump(tester);
    await tester.ensureVisible(find.byType(ExpansionTile).first);
    await pumpSettled(tester);
    await tester.tap(find.byType(ExpansionTile).first);
    await pumpSettled(tester);
  }

  Future<void> pumpAndConfigure(WidgetTester tester) async {
    await pumpAndExpand(tester);
    await tester.ensureVisible(find.byIcon(Icons.settings));
    await pumpSettled(tester);
    await tester.tap(find.byIcon(Icons.settings));
    await pumpSettled(tester);
  }

  testWidgets('the collapsed row carries needs-configuration next to the '
      'lifecycle chip, without expanding or adding an action', (tester) async {
    await pump(tester);

    final tile = find.byType(ExpansionTile);
    expect(tester.widget<ExpansionTile>(tile).initiallyExpanded, isFalse);
    // The green state chip alone would misreport an unconfigured app as healthy.
    expect(
      find.descendant(of: tile, matching: find.byType(CapabilityStateChip)),
      findsOneWidget,
    );
    final chip = find.descendant(
        of: tile, matching: find.byType(ConfigReadinessChip));
    expect(chip, findsOneWidget);
    expect(
      find.descendant(of: chip, matching: find.text('Needs config (1)')),
      findsOneWidget,
    );
    final tooltip = tester.widget<Tooltip>(
      find.descendant(of: chip, matching: find.byType(Tooltip)),
    );
    expect(tooltip.message, contains(ConfigReadiness.missingConfigNotice));
    expect(tooltip.message, contains('api_key'));
    // Nothing is rendered inside a closed tile that could be tapped as a dead
    // action; the note is read-only.
    expect(find.byIcon(Icons.settings), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a stored value clears the collapsed chip without echoing it',
      (tester) async {
    service.installed = [
      AgentAppRecord(
        agentId: 'a1',
        appId: 'weather',
        isEnabled: false,
        config: jsonEncode({'api_key': 'super-secret'}),
      ),
    ];

    await pump(tester);

    final tile = find.byType(ExpansionTile);
    expect(
      find.descendant(of: tile, matching: find.byType(ConfigReadinessChip)),
      findsNothing,
    );
    expect(find.textContaining('Needs config'), findsNothing);
    expect(find.textContaining('super-secret'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a missing required setting is readable and explains the '
      'backend gap without disabling actions', (tester) async {
    await pumpAndExpand(tester);

    expect(find.text('Needs configuration: api_key'), findsOneWidget);
    final note = tester.widget<Text>(find.text('Needs configuration: api_key'));
    final tooltip = tester.widget<Tooltip>(
      find.ancestor(of: find.text('Needs configuration: api_key'),
          matching: find.byType(Tooltip)),
    );
    expect(tooltip.message, contains(ConfigReadiness.missingConfigNotice));
    expect(note.style?.color, isNotNull);

    // Nothing is disabled on this basis: Configure is real and the switch can
    // still enable, because this backend does not validate or block enablement.
    expect(find.byIcon(Icons.settings), findsOneWidget);
    final sw = tester.widget<Switch>(find.byType(Switch));
    expect(sw.onChanged, isNotNull);
    await tester.tap(find.byType(Switch));
    await pumpSettled(tester);
    expect(service.enabledCalls, ['a1:weather']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a stored value clears the note without echoing it',
      (tester) async {
    service.installed = [
      AgentAppRecord(
        agentId: 'a1',
        appId: 'weather',
        isEnabled: false,
        config: jsonEncode({'api_key': 'super-secret'}),
      ),
    ];

    await pumpAndExpand(tester);

    expect(find.textContaining('Needs configuration'), findsNothing);
    expect(find.textContaining('super-secret'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an app with no such declaration shows no note', (tester) async {
    service.apps = [AppRecord(appId: 'weather', name: 'Weather')];

    await pumpAndExpand(tester);

    expect(find.textContaining('Needs configuration'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('needs configuration inside Configure', () {
    testWidgets('the dialog names the missing required field and keeps the '
        'form and Save live without pretending the backend validates',
        (tester) async {
      await pumpAndConfigure(tester);

      expect(find.text('Configure Weather for Alpha'), findsOneWidget);
      final dialog = find.byType(AlertDialog);
      final notice = find.descendant(
          of: dialog, matching: find.byType(ConfigReadinessNotice));
      expect(notice, findsOneWidget);
      expect(
        find.descendant(
            of: notice,
            matching: find.text('Needs configuration: api_key')),
        findsOneWidget,
      );
      final tooltip = tester.widget<Tooltip>(
        find.descendant(of: notice, matching: find.byType(Tooltip)),
      );
      expect(tooltip.message, contains(ConfigReadiness.missingConfigNotice));
      expect(tooltip.message, contains('api_key'));

      // The note observes, it does not disable: this backend neither validates
      // nor blocks enablement, so Save and the field stay usable.
      final save = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save'),
      );
      expect(save.onPressed, isNotNull);
      expect(find.text('api_key *'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a stored value clears the dialog note', (tester) async {
      service.installed = [
        AgentAppRecord(
          agentId: 'a1',
          appId: 'weather',
          isEnabled: false,
          config: jsonEncode({'api_key': 'a-value'}),
        ),
      ];

      await pumpAndConfigure(tester);

      expect(
        find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(ConfigReadinessNotice)),
        findsNothing,
      );
      expect(find.textContaining('Needs configuration'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the install-with-config dialog does not claim a missing '
        'setting it is collecting', (tester) async {
      service.installed = [];

      await pump(tester);
      await tester.ensureVisible(find.byType(ExpansionTile).first);
      await pumpSettled(tester);
      await tester.tap(find.byType(ExpansionTile).first);
      await pumpSettled(tester);
      await tester.ensureVisible(find.byIcon(Icons.download));
      await pumpSettled(tester);
      await tester.tap(find.byIcon(Icons.download));
      await pumpSettled(tester);

      expect(find.text('Configure & install Weather for Alpha'), findsOneWidget);
      expect(find.byType(ConfigReadinessNotice), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
