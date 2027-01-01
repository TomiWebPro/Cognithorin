import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Hermetic backend: the shell only reads connection state. No socket, timer,
/// secure storage or preference is touched.
class FakeBackend extends BackendConnectionService {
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

Map<String, dynamic> _agentJson(
  String id,
  String name, {
  int contextWindow = 4096,
  int maxPastActions = 15,
  String? modelRef,
}) =>
    {
      'id': 1,
      'agent_id': id,
      'name': name,
      'status': 'active',
      'context_window': contextWindow,
      'max_past_actions': maxPastActions,
      'model_ref': ?modelRef,
    };

Map<String, dynamic> _providerWithModels() => {
      'id': 1,
      'name': 'Acme',
      'base_url': 'http://acme.local',
      // Keys are model names; the service maps them to a Map<String, String>.
      'models': {'gpt-4o': 'gpt-4o', 'claude': 'claude'},
      'active_models': {},
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late FakeBackend backend;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    backend = FakeBackend();
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  /// The decoded JSON body of the matching recorded request.
  Map<String, dynamic> bodyFor(String method, String path) {
    final request = fake.requests.lastWhere(
      (r) => r.method == method && r.url.path == path,
    );
    return jsonDecode((request as http.Request).body) as Map<String, dynamic>;
  }

  Future<void> pumpSettings(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          apiClient: apiClient,
          backendService: backend,
          onDisconnect: () {},
        ),
      ),
    );
    await settle(tester);
  }

  /// Seeds the three init list endpoints, pumps the shell and opens Agents.
  Future<void> openAgents(
    WidgetTester tester, {
    List<dynamic> agents = const <dynamic>[],
    List<dynamic> providers = const <dynamic>[],
  }) async {
    fake.jsonGet('/providers', providers);
    fake.jsonGet('/agents', agents);
    fake.jsonGet('/apps/all', <dynamic>[]);
    await pumpSettings(tester);
    await tester.tap(find.text('Agents'));
    await settle(tester);
  }

  /// Finds a dialog TextField by its label. The Add Agent dialog's three
  /// fields (Name / Context Window / Past Actions) are the only TextFields in
  /// the tree while it is open, but labelling keeps the assertions robust.
  Finder dialogField(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );

  Future<void> expandFirstAgent(WidgetTester tester) async {
    await tester.tap(find.byType(ExpansionTile).first);
    await settle(tester);
  }

  Future<void> tapChip(WidgetTester tester, String label) async {
    final chip = find.widgetWithText(ActionChip, label);
    await tester.ensureVisible(chip);
    await settle(tester);
    await tester.tap(chip);
    await settle(tester);
  }

  group('add agent', () {
    testWidgets('creates an agent, replacing the optimistic temp row with the '
        'persisted record', (tester) async {
      fake.jsonPost(
        '/agents',
        _agentJson('a2', 'Beta', contextWindow: 8192, maxPastActions: 5),
      );

      await withFakeHttp(fake, () async {
        await openAgents(tester);
        await tester.tap(find.text('Add Agent'));
        await settle(tester);

        final nameField = find.byType(TextField).first;
        await tester.enterText(nameField, 'Beta');
        await tester.tap(find.widgetWithText(FilledButton, 'Create'));
        await settle(tester);

        expect(fake.callCount('POST', '/agents'), 1);
        final body = bodyFor('POST', '/agents');
        expect(body['name'], 'Beta');
        expect(body['context_window'], 1000000);
        expect(body['max_past_actions'], 15);
        expect(find.text('Agent Beta created'), findsOneWidget);
        expect(find.textContaining('__temp_'), findsNothing);
        expect(find.text('Beta'), findsOneWidget);
      });
    });

    testWidgets('rejects a past-actions value below 3 without issuing a POST',
        (tester) async {
      fake.jsonPost(
        '/agents',
        _agentJson('a2', 'Beta', contextWindow: 8192, maxPastActions: 3),
      );

      await withFakeHttp(fake, () async {
        await openAgents(tester);
        await tester.tap(find.text('Add Agent'));
        await settle(tester);

        await tester.enterText(dialogField('Name'), 'Beta');
        await tester.enterText(dialogField('Context Window'), '8192');
        await tester.enterText(dialogField('Past Actions Limit (min 3)'), '1');
        await tester.tap(find.widgetWithText(FilledButton, 'Create'));
        await settle(tester);

        // Inline validation blocks the write: no POST, no temp row, and the
        // dialog stays open for correction.
        expect(fake.callCount('POST', '/agents'), 0);
        expect(find.text('Must be at least 3'), findsOneWidget);
        expect(find.textContaining('__temp_'), findsNothing);
        expect(find.text('Agent Beta created'), findsNothing);
      });
    });

    testWidgets('rejects unparseable numeric fields without issuing a POST',
        (tester) async {
      fake.jsonPost('/agents', _agentJson('a2', 'Beta'));

      await withFakeHttp(fake, () async {
        await openAgents(tester);
        await tester.tap(find.text('Add Agent'));
        await settle(tester);

        await tester.enterText(dialogField('Name'), 'Beta');
        await tester.enterText(dialogField('Context Window'), 'not-a-number');
        await tester.enterText(dialogField('Past Actions Limit (min 3)'), 'x');
        await tester.tap(find.widgetWithText(FilledButton, 'Create'));
        await settle(tester);

        // The old silent `int.tryParse(...) ?? 4096/15` fallbacks are gone:
        // both fields are flagged inline and nothing reaches the wire.
        expect(fake.callCount('POST', '/agents'), 0);
        expect(find.text('Enter a positive whole number'), findsOneWidget);
        expect(find.text('Must be at least 3'), findsOneWidget);
        expect(find.textContaining('__temp_'), findsNothing);
      });
    });

    testWidgets('rejects an empty name without issuing a POST', (tester) async {
      await withFakeHttp(fake, () async {
        await openAgents(tester);
        await tester.tap(find.text('Add Agent'));
        await settle(tester);

        await tester.enterText(find.byType(TextField).first, '   ');
        await tester.tap(find.widgetWithText(FilledButton, 'Create'));
        await settle(tester);

        expect(fake.wasCalled('POST', '/agents'), isFalse);
        // Dialog stays open because an empty trimmed name returns early.
        expect(find.widgetWithText(FilledButton, 'Create'), findsOneWidget);
      });
    });

    testWidgets('rolls back the temp row and surfaces an error when create '
        'fails', (tester) async {
      fake.jsonPost(
        '/agents',
        {'detail': 'name taken'},
        statusCode: 500,
      );

      await withFakeHttp(fake, () async {
        await openAgents(tester);
        await tester.tap(find.text('Add Agent'));
        await settle(tester);
        await tester.enterText(find.byType(TextField).first, 'Beta');
        await tester.tap(find.widgetWithText(FilledButton, 'Create'));
        await settle(tester);

        // The temp row is rolled back, but the dialog stays mounted with the
        // typed value intact and the failure inline for a retry.
        expect(find.textContaining('__temp_'), findsNothing);
        expect(find.text('Beta'), findsOneWidget); // the open dialog's field
        expect(find.textContaining('ApiException(500)'), findsOneWidget);
      });
    });

    /// The Add Agent dialog's Cancel button pops with null and must leave the
    /// coordinator untouched. Every other create/dismiss flow in the suite has
    /// a no-op test (provider form, note, alarm, delete confirmations), but this
    /// one did not: an accidental POST or optimistic temp row on dismiss would
    /// go unnoticed.
    testWidgets('cancelling Add Agent issues no POST and adds no temp row',
        (tester) async {
      await withFakeHttp(fake, () async {
        await openAgents(tester);
        await tester.tap(find.text('Add Agent'));
        await settle(tester);

        await tester.enterText(dialogField('Name'), 'Ghost');
        await tester.enterText(dialogField('Context Window'), '8192');
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await settle(tester);

        // Dialog gone; the empty-state Add Agent button is still the only one.
        expect(find.text('Add Agent'), findsOneWidget);
        expect(fake.callCount('POST', '/agents'), 0);
        expect(find.textContaining('__temp_'), findsNothing);
        expect(find.text('Ghost'), findsNothing);
        expect(find.text('Agent Ghost created'), findsNothing);
      });
    });
  });

  group('edit agent fields', () {
    testWidgets('context window edit PUTs the new value and updates the row',
        (tester) async {
      fake.jsonPut(
        '/agents/a1',
        _agentJson('a1', 'Alpha', contextWindow: 8192),
      );

      await withFakeHttp(fake, () async {
        await openAgents(tester, agents: [_agentJson('a1', 'Alpha')]);
        await expandFirstAgent(tester);
        await tapChip(tester, 'CW');

        await tester.enterText(find.byType(TextField).first, '8192');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await settle(tester);

        expect(fake.callCount('PUT', '/agents/a1'), 1);
        expect(bodyFor('PUT', '/agents/a1')['context_window'], 8192);
        expect(find.text('Context window updated'), findsOneWidget);
        expect(find.textContaining('CW: 8192'), findsOneWidget);
      });
    });

    testWidgets('a failed context window edit rolls the row back and shows an '
        'error', (tester) async {
      fake.jsonPut(
        '/agents/a1',
        {'detail': 'nope'},
        statusCode: 500,
      );

      await withFakeHttp(fake, () async {
        await openAgents(tester, agents: [_agentJson('a1', 'Alpha')]);
        await expandFirstAgent(tester);
        await tapChip(tester, 'CW');

        await tester.enterText(find.byType(TextField).first, '8192');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await settle(tester);

        expect(find.textContaining('CW: 4096'), findsOneWidget);
        expect(find.textContaining('CW: 8192'), findsNothing);
        expect(find.textContaining('ApiException(500)'), findsOneWidget);
      });
    });

    testWidgets('a past-actions value below 3 is rejected without a PUT',
        (tester) async {
      await withFakeHttp(fake, () async {
        await openAgents(tester, agents: [_agentJson('a1', 'Alpha')]);
        await expandFirstAgent(tester);
        await tapChip(tester, 'Past Actions');

        await tester.enterText(find.byType(TextField).first, '2');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await settle(tester);

        expect(fake.wasCalled('PUT', '/agents/a1'), isFalse);
        expect(find.widgetWithText(FilledButton, 'Save'), findsOneWidget);
      });
    });
  });

  group('model linking', () {
    testWidgets('linking with no providers configured shows a guidance error',
        (tester) async {
      await withFakeHttp(fake, () async {
        await openAgents(tester, agents: [_agentJson('a1', 'Alpha')]);
        await expandFirstAgent(tester);
        await tapChip(tester, 'Primary');

        expect(
          find.text('No models available yet — add a provider first.'),
          findsOneWidget,
        );
        expect(fake.wasCalled('PUT', '/agents/a1'), isFalse);
      });
    });

    testWidgets('picking a provider model PUTs the primary model ref',
        (tester) async {
      fake.jsonPut(
        '/agents/a1',
        _agentJson('a1', 'Alpha', modelRef: 'Acme::gpt-4o'),
      );

      await withFakeHttp(fake, () async {
        await openAgents(
          tester,
          agents: [_agentJson('a1', 'Alpha')],
          providers: [_providerWithModels()],
        );
        await expandFirstAgent(tester);
        await tapChip(tester, 'Primary');

        final option = find.widgetWithText(ListTile, 'gpt-4o');
        await tester.ensureVisible(option);
        await settle(tester);
        await tester.tap(option);
        await settle(tester);

        expect(fake.callCount('PUT', '/agents/a1'), 1);
        expect(bodyFor('PUT', '/agents/a1')['model_ref'], 'Acme::gpt-4o');
        expect(find.text('Model linked'), findsOneWidget);
        expect(find.text('Acme::gpt-4o'), findsWidgets);
      });
    });
  });

  group('view diary', () {
    testWidgets(
        'tapping Diary navigates to the Diary tab and loads that agent\'s '
        'diary', (tester) async {
      // The transit tabs fetch on mount while the tab animation passes
      // through them; the assertions below only concern the diary fetch.
      fake.jsonGet('/agents/a1/notes', {'notes': <dynamic>[]});
      fake.jsonGet('/agents/a1/tabs', <dynamic>[]);
      fake.jsonGet('/agents/a1/diary', {
        'entries': [
          {'date': '2026-11-18', 'content': 'Finished the migration'},
        ],
      });

      await withFakeHttp(fake, () async {
        await openAgents(tester, agents: [_agentJson('a1', 'Alpha')]);
        await expandFirstAgent(tester);
        await tapChip(tester, 'Diary');

        expect(fake.wasCalled('GET', '/agents/a1/diary'), isTrue);
        expect(find.text('Alpha (a1)'), findsOneWidget);
        expect(find.text('Finished the migration'), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
      });
    });

    testWidgets('a diary load failure shows the tab empty state, not a dialog',
        (tester) async {
      fake.jsonGet('/agents/a1/notes', {'notes': <dynamic>[]});
      fake.jsonGet('/agents/a1/tabs', <dynamic>[]);
      fake.jsonGet(
        '/agents/a1/diary',
        {'detail': 'no diary'},
        statusCode: 500,
      );

      await withFakeHttp(fake, () async {
        await openAgents(tester, agents: [_agentJson('a1', 'Alpha')]);
        await expandFirstAgent(tester);
        await tapChip(tester, 'Diary');

        expect(fake.wasCalled('GET', '/agents/a1/diary'), isTrue);
        expect(find.text('No diary entries'), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.takeException(), isNull);
      });
    });
  });
}
