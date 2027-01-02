import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Locks the agent model-linking flow that lives on SettingsScreen. The
/// AgentsTab only forwards the "Primary"/"Backup" chip callbacks (covered in
/// agents_tab_test.dart); the coordinator here is what builds the model list,
/// opens the picker, writes `model_ref` / `backup_model_ref` over HTTP, and
/// updates the row. The backup branch and the picker's selected state had no
/// coverage. All HTTP is in-memory via [FakeHttp] — no socket, plugin or timer.
class _FakeBackend extends BackendConnectionService {
  @override
  bool get isConnected => false;

  @override
  BackendInfo? get backendInfo => null;

  @override
  String? get currentUrl => null;

  @override
  String? get error => null;

  @override
  void startMonitoring() {}

  @override
  void stopMonitoring() {}

  @override
  Future<String?> autoDetect() async => null;
}

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Map<String, dynamic> agentJson(
    String id,
    String name, {
    String? modelRef,
    String? backupModelRef,
  }) =>
      {
        'id': 1,
        'agent_id': id,
        'name': name,
        'status': 'active',
        'context_window': 4096,
        'max_past_actions': 15,
        'model_ref': ?modelRef,
        'backup_model_ref': ?backupModelRef,
      };

  /// One provider exposing two model ids — the picker lists them by name.
  Map<String, dynamic> providerWithModels() => {
        'id': 1,
        'name': 'Acme',
        'base_url': 'http://acme.local',
        'models': {'gpt-4o': 'gpt-4o', 'claude': 'claude'},
        'active_models': {},
      };

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  Map<String, dynamic> bodyFor(String method, String path) {
    final request = fake.requests.lastWhere(
      (r) => r.method == method && r.url.path == path,
    );
    return jsonDecode((request as http.Request).body) as Map<String, dynamic>;
  }

  /// Boots the shell, switches to Agents and expands the single agent row.
  Future<void> openAgentDetail(
    WidgetTester tester, {
    List<dynamic> providers = const <dynamic>[],
    List<dynamic> agents = const <dynamic>[],
  }) async {
    fake.jsonGet('/providers', providers);
    fake.jsonGet('/agents', agents);
    fake.jsonGet('/apps/all', <dynamic>[]);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          apiClient: apiClient,
          backendService: _FakeBackend(),
          onDisconnect: () {},
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('Agents'));
    await settle(tester);
    if (agents.isNotEmpty) {
      await tester.tap(find.byType(ExpansionTile).first);
      await settle(tester);
    }
  }

  Future<void> tapChip(WidgetTester tester, String label) async {
    final chip = find.widgetWithText(ActionChip, label);
    await tester.ensureVisible(chip);
    await settle(tester);
    await tester.tap(chip);
    await settle(tester);
  }

  group('backup model linking', () {
    testWidgets('the Backup chip writes backup_model_ref and updates the row',
        (tester) async {
      fake.jsonPut('/agents/a1', agentJson('a1', 'Alpha',
          modelRef: 'Acme::gpt-4o', backupModelRef: 'Acme::claude'));

      await withFakeHttp(fake, () async {
        // Starts with only a primary model: the link must set the backup field
        // without disturbing the primary ref.
        await openAgentDetail(
          tester,
          providers: [providerWithModels()],
          agents: [agentJson('a1', 'Alpha', modelRef: 'Acme::gpt-4o')],
        );

        await tapChip(tester, 'Backup');
        expect(find.text('Link Backup Model'), findsOneWidget);
        expect(find.text('Link Primary Model'), findsNothing);

        await tester.tap(find.widgetWithText(ListTile, 'claude'));
        await settle(tester);

        expect(fake.callCount('PUT', '/agents/a1'), 1);
        final body = bodyFor('PUT', '/agents/a1');
        expect(body['backup_model_ref'], 'Acme::claude');
        // Only the backup field is sent; the coordinator does not echo back
        // the current primary ref.
        expect(body.containsKey('model_ref'), isFalse);
        expect(find.text('Model linked'), findsOneWidget);
        expect(find.text('Acme::claude'), findsWidgets);
      });
    });

    testWidgets('with no providers configured the Backup chip shows guidance',
        (tester) async {
      await withFakeHttp(fake, () async {
        await openAgentDetail(tester, agents: [agentJson('a1', 'Alpha')]);

        await tapChip(tester, 'Backup');

        expect(
          find.text('No models available yet — add a provider first.'),
          findsOneWidget,
        );
        expect(fake.wasCalled('PUT', '/agents/a1'), isFalse);
      });
    });

    testWidgets('a failed link rolls the row back and does not persist the ref',
        (tester) async {
      fake.jsonPut(
        '/agents/a1',
        {'detail': 'no'},
        statusCode: 500,
      );

      await withFakeHttp(fake, () async {
        await openAgentDetail(
          tester,
          providers: [providerWithModels()],
          agents: [agentJson('a1', 'Alpha')],
        );

        await tapChip(tester, 'Backup');
        await tester.tap(find.widgetWithText(ListTile, 'claude'));
        await settle(tester);

        expect(fake.callCount('PUT', '/agents/a1'), 1);
        // _updateAgentField restores the old record on failure, so the picked
        // model never appears in the row.
        expect(find.text('Acme::claude'), findsNothing);
        expect(find.text('Acme::gpt-4o'), findsNothing);
        // The fixed coordinator only reports success when the backend accepts
        // the write: the error surfaces and no success is queued behind it.
        expect(find.textContaining('ApiException(500)'), findsOneWidget);
        ScaffoldMessenger.of(tester.element(find.byType(SettingsScreen)))
            .hideCurrentSnackBar();
        await settle(tester);
        expect(find.text('Model linked'), findsNothing);
      });
    });
  });

  group('model picker preselection', () {
    testWidgets('the primary picker marks the current primary model selected',
        (tester) async {
      await withFakeHttp(fake, () async {
        await openAgentDetail(
          tester,
          providers: [providerWithModels()],
          agents: [
            agentJson('a1', 'Alpha', modelRef: 'Acme::gpt-4o'),
          ],
        );

        await tapChip(tester, 'Primary');
        expect(find.text('Link Primary Model'), findsOneWidget);

        final selected = tester.widget<ListTile>(
          find.widgetWithText(ListTile, 'gpt-4o'),
        );
        final other = tester.widget<ListTile>(
          find.widgetWithText(ListTile, 'claude'),
        );
        expect(selected.selected, isTrue);
        expect(other.selected, isFalse);
      });
    });

    testWidgets('the backup picker marks the current backup model selected',
        (tester) async {
      await withFakeHttp(fake, () async {
        await openAgentDetail(
          tester,
          providers: [providerWithModels()],
          agents: [
            agentJson('a1', 'Alpha', backupModelRef: 'Acme::claude'),
          ],
        );

        await tapChip(tester, 'Backup');
        expect(find.text('Link Backup Model'), findsOneWidget);

        final selected = tester.widget<ListTile>(
          find.widgetWithText(ListTile, 'claude'),
        );
        final other = tester.widget<ListTile>(
          find.widgetWithText(ListTile, 'gpt-4o'),
        );
        expect(selected.selected, isTrue);
        expect(other.selected, isFalse);
      });
    });
  });
}
