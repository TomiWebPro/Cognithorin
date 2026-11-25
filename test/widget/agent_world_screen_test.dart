import 'dart:async';

import 'package:cognithor_frontend/dashboard/agent_world_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/loading_indicator.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// A hermetic test for the read-only Agent World observer. Every request is
/// served by [FakeHttp], so the two endpoint panes are exercised through the
/// real typed service methods ([AppService.getAgentTabs] /
/// [RuntimeService.getAgentContextTyped]) and therefore through [ApiClient] —
/// no URI, token or decryption logic is re-implemented by the screen (issue
/// #359), and no plaintext credential ever crosses the wire (issue #360).

AgentRecord _agent(String id, String name) =>
    AgentRecord(agentId: id, name: name);

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    // An authenticated client proves the reads carry the session bearer token
    // via ApiClient's single header path rather than a hand-rolled request.
    apiClient.setToken('test-jwt');

    fake.jsonGet('/agents/a1/tabs', <dynamic>[
      {
        'tab_id': 't1',
        'app_id': 'shell',
        'tab_label': 'Shell',
        'is_persistent': true,
      },
      {
        'tab_id': 't2',
        'app_id': 'notes',
        'tab_label': 'Notes',
        'is_persistent': false,
      },
    ]);
    fake.jsonGet('/agents/a1/context', {
      'context': 'The agent remembers the deploy checklist.',
      'last_updated': '2026-11-25T10:30:45Z',
    });
    fake.jsonGet('/agents/b2/tabs', <dynamic>[
      {
        'tab_id': 't3',
        'app_id': 'calendar',
        'tab_label': 'Calendar',
        'is_persistent': false,
      },
    ]);
    fake.jsonGet('/agents/b2/context', {'context': 'Bravo context', 'last_updated': null});
  });

  Future<void> start(
    WidgetTester tester, {
    List<AgentRecord>? agents,
    String? initialAgentId,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AgentWorldScreen(
          apiClient: apiClient,
          agents: agents ?? <AgentRecord>[_agent('a1', 'Alpha'), _agent('b2', 'Bravo')],
          initialAgentId: initialAgentId,
        ),
      ),
    );
    await pumpSettled(tester);
  }

  testWidgets('renders both endpoint panes through the typed services',
      (tester) async {
    await withFakeHttp(fake, () async {
      await start(tester);

      // Observer chrome and the two side-by-side panes.
      expect(find.text('Agent World'), findsOneWidget);
      expect(find.text('Observing Alpha'), findsOneWidget);
      expect(find.text('Open Tabs'), findsOneWidget);
      expect(find.text('Persisted Context'), findsOneWidget);

      // Typed TabRecord / AgentContext values reach the surface.
      expect(find.text('Shell'), findsOneWidget);
      expect(find.text('Notes'), findsOneWidget);
      expect(find.textContaining('App: shell'), findsOneWidget);
      expect(find.text('The agent remembers the deploy checklist.'), findsOneWidget);
      expect(find.textContaining('Last updated:'), findsOneWidget);

      // Exactly the two documented endpoints for the selected agent were
      // called; the other agent's panes were not fetched.
      expect(fake.callCount('GET', '/agents/a1/tabs'), 1);
      expect(fake.callCount('GET', '/agents/a1/context'), 1);
      expect(fake.wasCalled('GET', '/agents/b2/tabs'), isFalse);
      expect(fake.wasCalled('GET', '/agents/b2/context'), isFalse);

      // Both reads went through ApiClient: bearer header present, no request
      // body, no mutating verb and no credential field on the wire.
      final reads = fake.requests.where(
        (r) => r.url.path == '/agents/a1/tabs' || r.url.path == '/agents/a1/context',
      );
      expect(reads.length, 2);
      for (final request in reads) {
        expect(request.method, 'GET');
        expect(request.headers['Authorization'], 'Bearer test-jwt');
        expect((request as http.Request).body, isEmpty);
      }
    });
  });

  testWidgets('is observation only: no tab or command controls', (tester) async {
    await withFakeHttp(fake, () async {
      await start(tester);

      // The agent picker is a read selector, not a control plane. There are no
      // buttons, text fields or toggles that could open/execute/close a tab or
      // send a command, and no persistence toggle on a tab row.
      expect(find.byType(IconButton), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.byType(Switch), findsNothing);
      expect(find.textContaining('Close tab'), findsNothing);
      expect(find.textContaining('Execute'), findsNothing);
      expect(find.textContaining('Send command'), findsNothing);
      expect(find.byTooltip('Open tab'), findsNothing);
      expect(find.byTooltip('Close tab'), findsNothing);

      // Only reads; the persistence PATCH endpoint is never touched.
      expect(fake.requests.every((r) => r.method == 'GET'), isTrue);
      expect(fake.wasCalled('PATCH', '/tabs/t1/persist'), isFalse);
    });
  });

  testWidgets('shows honest empty states when the backend has nothing',
      (tester) async {
    fake.jsonGet('/agents/a1/tabs', <dynamic>[]);
    fake.jsonGet('/agents/a1/context', {'context': '', 'last_updated': null});

    await withFakeHttp(fake, () async {
      await start(tester);

      expect(find.text('No open tabs'), findsOneWidget);
      expect(find.text('No persisted context'), findsOneWidget);
      expect(find.text('Shell'), findsNothing);
    });
  });

  testWidgets('each pane retries independently after a failed load',
      (tester) async {
    var tabsShouldFail = true;
    var contextShouldFail = true;
    fake.handle('GET', '/agents/a1/tabs', (_) async => tabsShouldFail
        ? FakeHttp.json(500, {'detail': 'tabs down'})
        : FakeHttp.json(200, <dynamic>[
            {
              'tab_id': 't1',
              'app_id': 'shell',
              'tab_label': 'Shell',
              'is_persistent': true,
            },
          ]));
    fake.handle('GET', '/agents/a1/context', (_) async => contextShouldFail
        ? FakeHttp.json(500, {'detail': 'context down'})
        : FakeHttp.json(200, {
            'context': 'Recovered context',
            'last_updated': '2026-11-25T10:30:45Z',
          }));

    await withFakeHttp(fake, () async {
      await start(tester);

      // Both panes expose a functional error state with their own Retry.
      expect(find.byType(ErrorWithRetry), findsNWidgets(2));
      expect(find.textContaining('tabs down'), findsOneWidget);
      expect(find.textContaining('context down'), findsOneWidget);

      tabsShouldFail = false;
      contextShouldFail = false;

      // Retrying the tabs pane must not reset or duplicate the context guard.
      await tester.tap(find.text('Retry').first);
      await pumpSettled(tester);
      expect(find.text('Shell'), findsOneWidget);
      expect(find.byType(ErrorWithRetry), findsOneWidget);
      expect(fake.callCount('GET', '/agents/a1/context'), 1);

      await tester.tap(find.text('Retry'));
      await pumpSettled(tester);
      expect(find.text('Recovered context'), findsOneWidget);
      expect(find.byType(ErrorWithRetry), findsNothing);
      expect(fake.callCount('GET', '/agents/a1/tabs'), 2);
      expect(fake.callCount('GET', '/agents/a1/context'), 2);
    });
  });

  testWidgets('switching agent reloads both panes and drops stale results',
      (tester) async {
    final tabsGate = Completer<http.StreamedResponse>();
    final contextGate = Completer<http.StreamedResponse>();
    fake.handle('GET', '/agents/a1/tabs', (_) => tabsGate.future);
    fake.handle('GET', '/agents/a1/context', (_) => contextGate.future);

    await withFakeHttp(fake, () async {
      await start(tester, initialAgentId: 'a1');
      expect(find.byType(LoadingIndicator), findsNWidgets(2));

      // Hand off to the second agent while the first one's requests are slow.
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Bravo (b2)').last);
      await pumpSettled(tester);

      expect(find.text('Calendar'), findsOneWidget);
      expect(find.text('Bravo context'), findsOneWidget);
      expect(find.byType(LoadingIndicator), findsNothing);

      // Late responses for the previously selected agent must not overwrite
      // the freshly loaded panes.
      tabsGate.complete(FakeHttp.json(200, <dynamic>[
        {'tab_id': 't1', 'app_id': 'shell', 'tab_label': 'Shell', 'is_persistent': true},
      ]));
      contextGate.complete(FakeHttp.json(200, {'context': 'Stale Alpha context', 'last_updated': null}));
      await pumpSettled(tester);

      expect(find.text('Calendar'), findsOneWidget);
      expect(find.text('Bravo context'), findsOneWidget);
      expect(find.text('Shell'), findsNothing);
      expect(find.text('Stale Alpha context'), findsNothing);
    });
  });

  testWidgets('shows the empty state when no agents are configured',
      (tester) async {
    await withFakeHttp(fake, () async {
      await start(tester, agents: <AgentRecord>[]);

      expect(find.text('No agents configured'), findsOneWidget);
      expect(find.text('Open Tabs'), findsNothing);
      expect(fake.requests, isEmpty);
    });
  });
}
