/// Hermetic regression coverage for the *load* edges of the settings list tabs.
///
/// The per-tab CRUD suites already cover happy-path rendering and create/edit/
/// delete rollbacks, but three real load behaviours had no assertions:
///   * a failed initial GET must settle out of the spinner (it is swallowed by
///     the tab and rendered as the normal empty state),
///   * a 200 response whose list key is missing/null must fall back to empty
///     rather than throwing while parsing,
///   * switching agents after a failed load retries the new agent and renders
///     its data.
/// All HTTP stays in-memory via [FakeHttp]; no socket, platform channel or
/// secure storage is touched. This deliberately locks the *observable* current
/// behaviour (a load error looks identical to "no data" — see UX-REVIEW.md).
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/settings/tabs/alarms_tab.dart';
import 'package:cognithor_frontend/settings/tabs/diary_tab.dart';
import 'package:cognithor_frontend/settings/tabs/notes_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

Map<String, dynamic> alarmJson(String id, String message) => {
      'id': id,
      'message': message,
      'alarm_time': '2026-06-09T10:00:00+00:00',
      'time_type': 'agent',
      'triggered': false,
    };

Map<String, dynamic> noteJson(String id, String title) => {
      'id': id,
      'title': title,
      'content': 'body',
      'max_interactions': 10,
      'interaction_count': 0,
    };

Map<String, dynamic> diaryJson(String date, String content) => {
      'date': date,
      'content': content,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late List<AgentRecord> agents;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    agents = [
      AgentRecord(agentId: 'a1', name: 'Alpha'),
      AgentRecord(agentId: 'b2', name: 'Bravo'),
    ];
  });

  Future<void> pumpTab(WidgetTester tester, Widget tab) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: tab)));
      await pumpSettled(tester);
    });
  }

  Future<void> switchAgent(WidgetTester tester, String label) async {
    await withFakeHttp(fake, () async {
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await pumpSettled(tester);
      await tester.tap(find.text(label).last);
      await pumpSettled(tester);
    });
  }

  group('AlarmsTab load edges', () {
    testWidgets('a failed initial GET settles to the empty state, not a spinner',
        (tester) async {
      fake.jsonGet('/agents/a1/alarms', {'detail': 'boom'}, statusCode: 500);

      await pumpTab(tester, AlarmsTab(apiClient: apiClient, agents: agents));

      expect(fake.callCount('GET', '/agents/a1/alarms'), 1);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('No alarms'), findsOneWidget);
      // The tab stays usable: the add action is still offered after a failure.
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });

    testWidgets('a 200 response without an alarms list falls back to empty',
        (tester) async {
      fake.jsonGet('/agents/a1/alarms', <String, dynamic>{});

      await pumpTab(tester, AlarmsTab(apiClient: apiClient, agents: agents));

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('No alarms'), findsOneWidget);
    });

    testWidgets('switching agents after a failed load retries the new agent',
        (tester) async {
      fake.jsonGet('/agents/a1/alarms', {'detail': 'boom'}, statusCode: 500);
      fake.jsonGet('/agents/b2/alarms', {
        'alarms': [alarmJson('b9', 'Bravo Alarm')],
      });

      await pumpTab(tester, AlarmsTab(apiClient: apiClient, agents: agents));
      expect(find.text('No alarms'), findsOneWidget);

      await switchAgent(tester, 'Bravo (b2)');

      expect(fake.callCount('GET', '/agents/b2/alarms'), 1);
      expect(find.text('Bravo Alarm'), findsOneWidget);
      expect(find.text('No alarms'), findsNothing);
    });
  });

  group('NotesTab load edges', () {
    testWidgets('a failed initial GET settles to the empty state, not a spinner',
        (tester) async {
      fake.jsonGet('/agents/a1/notes', {'detail': 'boom'}, statusCode: 500);

      await pumpTab(tester, NotesTab(apiClient: apiClient, agents: agents));

      expect(fake.callCount('GET', '/agents/a1/notes'), 1);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('No notes'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });

    testWidgets('a 200 response without a notes list falls back to empty',
        (tester) async {
      fake.jsonGet('/agents/a1/notes', <String, dynamic>{});

      await pumpTab(tester, NotesTab(apiClient: apiClient, agents: agents));

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('No notes'), findsOneWidget);
    });

    testWidgets('switching agents after a failed load retries the new agent',
        (tester) async {
      fake.jsonGet('/agents/a1/notes', {'detail': 'boom'}, statusCode: 500);
      fake.jsonGet('/agents/b2/notes', {
        'notes': [noteJson('n9', 'Bravo Note')],
      });

      await pumpTab(tester, NotesTab(apiClient: apiClient, agents: agents));
      expect(find.text('No notes'), findsOneWidget);

      await switchAgent(tester, 'Bravo (b2)');

      expect(fake.callCount('GET', '/agents/b2/notes'), 1);
      expect(find.text('Bravo Note'), findsOneWidget);
      expect(find.text('No notes'), findsNothing);
    });
  });

  group('DiaryTab load edges', () {
    testWidgets('a 200 response without an entries list falls back to empty',
        (tester) async {
      fake.jsonGet('/agents/a1/diary', <String, dynamic>{});

      await pumpTab(tester, DiaryTab(apiClient: apiClient, agents: agents));

      expect(fake.callCount('GET', '/agents/a1/diary'), 1);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('No diary entries'), findsOneWidget);
    });

    // Mirrors the "switching agents after a failed load" case that the
    // AlarmsTab and NotesTab groups above already lock. DiaryTab swallows its
    // load error into the empty state, but choosing another agent must still
    // re-issue the GET for that agent and render its rows — the only discoverable
    // recovery path when the initial request failed.
    testWidgets('switching agents after a failed load retries the new agent',
        (tester) async {
      fake.jsonGet('/agents/a1/diary', {'detail': 'boom'}, statusCode: 500);
      fake.jsonGet('/agents/b2/diary', {
        'entries': [diaryJson('2026-06-09', 'Bravo Diary')],
      });

      await pumpTab(tester, DiaryTab(apiClient: apiClient, agents: agents));
      expect(fake.callCount('GET', '/agents/a1/diary'), 1);
      expect(find.text('No diary entries'), findsOneWidget);

      await switchAgent(tester, 'Bravo (b2)');

      expect(fake.callCount('GET', '/agents/b2/diary'), 1);
      expect(find.text('Bravo Diary'), findsOneWidget);
      expect(find.text('No diary entries'), findsNothing);
    });
  });
}
