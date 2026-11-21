import 'dart:async';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/settings/tabs/diary_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// DiaryTab is read-only: it fetches `/agents/{id}/diary` through [ApiClient]
/// and renders [DiaryEntry] rows. The in-memory [FakeHttp] transport keeps the
/// date-filter, agent-switch and cancellation paths fully deterministic.

Map<String, dynamic> diaryJson({
  required String date,
  required String content,
  String? updatedAt,
}) =>
    {
      'date': date,
      'content': content,
      'updated_at': updatedAt,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late List<AgentRecord> agents;
  late List<Map<String, dynamic>> entries;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    agents = [
      AgentRecord(agentId: 'a1', name: 'Alpha'),
      AgentRecord(agentId: 'b2', name: 'Bravo'),
    ];
    entries = <Map<String, dynamic>>[];
    fake.handle(
      'GET',
      '/agents/a1/diary',
      (_) async => FakeHttp.json(200, {'entries': entries}),
    );
    fake.jsonGet('/agents/b2/diary', {
      'entries': [diaryJson(date: '2026-06-09', content: 'Bravo diary')],
    });
  });

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.labelText == label,
      );

  Future<void> pumpDiary(
    WidgetTester tester, {
    List<AgentRecord>? withAgents,
  }) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DiaryTab(
              apiClient: apiClient,
              agents: withAgents ?? agents,
            ),
          ),
        ),
      );
      await pumpSettled(tester);
    });
  }

  Future<void> switchToBravo(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await pumpSettled(tester);
      await tester.tap(find.text('Bravo (b2)').last);
      await pumpSettled(tester);
    });
  }

  group('DiaryTab loading and empty states', () {
    testWidgets('renders each entry with its date, content and update time',
        (tester) async {
      entries = [
        diaryJson(
          date: '2026-06-09',
          content: 'Did stuff',
          updatedAt: '2026-06-09T12:00:00Z',
        ),
      ];

      await pumpDiary(tester);

      expect(fake.callCount('GET', '/agents/a1/diary'), 1);
      expect(find.text('2026-06-09'), findsOneWidget);
      expect(find.text('Did stuff'), findsOneWidget);
      // The merged tab formats backend timestamps ("Updated: <date>  <hh:mm>")
      // instead of echoing the raw ISO string.
      expect(find.text('Updated: 2026-06-09  12:00'), findsOneWidget);
      expect(find.text('No diary entries'), findsNothing);
    });

    testWidgets('omits the update time when the entry has none', (tester) async {
      entries = [diaryJson(date: '2026-06-09', content: 'Fresh')];

      await pumpDiary(tester);

      expect(find.text('Fresh'), findsOneWidget);
      // Only the date label remains in the header row — no ISO update time.
      expect(find.text('2026-06-09'), findsOneWidget);
      expect(find.textContaining('2026-06-09T'), findsNothing);
    });

    testWidgets('shows the empty state when the agent has no entries',
        (tester) async {
      await pumpDiary(tester);

      expect(find.text('No diary entries'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('performs no request and shows a message without agents',
        (tester) async {
      await pumpDiary(tester, withAgents: <AgentRecord>[]);

      expect(find.text('No agents available'), findsOneWidget);
      expect(fake.requests, isEmpty);
    });

    testWidgets('switching agents reloads that agent\'s diary', (tester) async {
      await pumpDiary(tester);
      expect(find.text('No diary entries'), findsOneWidget);

      await switchToBravo(tester);

      expect(fake.callCount('GET', '/agents/b2/diary'), 1);
      expect(find.text('Bravo diary'), findsOneWidget);
    });
  });

  group('DiaryTab date filter', () {
    testWidgets('Filter adds a date query param and Clear removes it',
        (tester) async {
      await pumpDiary(tester);
      expect(fake.callCount('GET', '/agents/a1/diary'), 1);

      await withFakeHttp(fake, () async {
        await tester.enterText(
          fieldByLabel('Date filter (YYYY-MM-DD)'),
          '2026-06-01',
        );
        await pumpSettled(tester);

        // Filtering triggers a setState, which rebuilds the row and reveals
        // the Clear button (the controller alone does not rebuild the parent).
        await tester.tap(find.widgetWithText(FilledButton, 'Filter'));
        await pumpSettled(tester);
        expect(find.widgetWithText(TextButton, 'Clear'), findsOneWidget);
      });

      expect(fake.callCount('GET', '/agents/a1/diary'), 2);
      expect(
        fake.requests.last.url.queryParameters['date'],
        '2026-06-01',
      );

      await withFakeHttp(fake, () async {
        await tester.tap(find.widgetWithText(TextButton, 'Clear'));
        await pumpSettled(tester);
      });

      expect(fake.callCount('GET', '/agents/a1/diary'), 3);
      expect(fake.requests.last.url.queryParameters['date'], isNull);
      expect(find.widgetWithText(TextButton, 'Clear'), findsNothing);
    });

    // The filter is stored in a controller that survives rebuilds, so switching
    // agents keeps the active date and applies it to the new agent's request.
    // Lock that cross-agent carry-over: the field stays populated and the b2
    // fetch carries the same `date` query param rather than silently clearing it.
    testWidgets('an active date filter is carried into the agent-switch fetch',
        (tester) async {
      await pumpDiary(tester);

      await withFakeHttp(fake, () async {
        await tester.enterText(
          fieldByLabel('Date filter (YYYY-MM-DD)'),
          '2026-06-01',
        );
        await pumpSettled(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Filter'));
        await pumpSettled(tester);
      });

      expect(fake.callCount('GET', '/agents/a1/diary'), 2);
      expect(
        fake.requests.last.url.queryParameters['date'],
        '2026-06-01',
      );

      await switchToBravo(tester);

      expect(fake.callCount('GET', '/agents/b2/diary'), 1);
      expect(
        fake.requests.last.url.queryParameters['date'],
        '2026-06-01',
      );
      expect(find.text('Bravo diary'), findsOneWidget);
      // The filter field is still populated for the newly selected agent.
      expect(
        tester
            .widget<TextField>(fieldByLabel('Date filter (YYYY-MM-DD)'))
            .controller!
            .text,
        '2026-06-01',
      );
    });
  });

  group('DiaryTab error and stale-response handling', () {
    testWidgets('a failed load leaves the empty state, not a spinner',
        (tester) async {
      fake.jsonGet('/agents/a1/diary', {'detail': 'boom'}, statusCode: 500);

      await pumpDiary(tester);

      expect(fake.callCount('GET', '/agents/a1/diary'), 1);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('No diary entries'), findsOneWidget);
    });

    // The tab has no dedicated Retry button, so the Filter button is the only
    // in-tab way to recover from a failed initial load. Lock that pressing it
    // re-issues the GET and replaces the empty state with the recovered rows.
    testWidgets('the Filter button retries a failed load and recovers',
        (tester) async {
      var attempts = 0;
      fake.handle('GET', '/agents/a1/diary', (_) async {
        attempts++;
        return attempts == 1
            ? FakeHttp.json(500, {'detail': 'boom'})
            : FakeHttp.json(200, {
                'entries': [diaryJson(date: '2026-06-09', content: 'Recovered')],
              });
      });

      await pumpDiary(tester);
      expect(attempts, 1);
      expect(find.text('No diary entries'), findsOneWidget);

      await withFakeHttp(fake, () async {
        await tester.tap(find.widgetWithText(FilledButton, 'Filter'));
        await pumpSettled(tester);
      });

      expect(attempts, 2);
      expect(find.text('No diary entries'), findsNothing);
      expect(find.text('Recovered'), findsOneWidget);
    });

    testWidgets('a cancelled request cannot overwrite the newer agent',
        (tester) async {
      final firstGate = Completer<http.StreamedResponse>();
      fake.handle('GET', '/agents/a1/diary', (_) => firstGate.future);

      await withFakeHttp(fake, () async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DiaryTab(apiClient: apiClient, agents: agents),
            ),
          ),
        );
        await tester.pump();
      });

      // The first agent's request is still in flight: the spinner is shown.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await switchToBravo(tester);
      expect(find.text('Bravo diary'), findsOneWidget);

      // The stale first response lands late; it must be ignored so the newer
      // agent's rows stay on screen (CancelToken guard in _loadEntries).
      await withFakeHttp(fake, () async {
        firstGate.complete(FakeHttp.json(200, {
          'entries': [diaryJson(date: 'STALE', content: 'Stale entry')],
        }));
        await pumpSettled(tester);
      });

      expect(find.text('Stale entry'), findsNothing);
      expect(find.text('Bravo diary'), findsOneWidget);
    });
  });
}
