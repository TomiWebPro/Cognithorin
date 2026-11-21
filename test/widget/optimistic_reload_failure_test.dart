/// Locks the observable contract of the *fire-and-forget reload* that follows a
/// successful note/alarm mutation in `NotesTab` and `AlarmsTab`.
///
/// After a POST/PUT/DELETE succeeds, both tabs call `_loadNotes()` /
/// `_loadAlarms()` without awaiting it, and that loader swallows its own error.
/// The happy path (reload succeeds, optimistic row is replaced by the server
/// row) and the failed-*write* rollback are already covered elsewhere — but the
/// case where the WRITE succeeds and the confirming RELOAD fails had no
/// assertion. In that case the optimistic state is left on screen indefinitely
/// (a dimmed `__temp_*` row for create, or an edited/deleted in-memory value)
/// with no snackbar or other error indication, because the reload error is
/// swallowed. No network or platform channel is touched: every request goes
/// through the in-memory [FakeHttp].
///
/// These tests lock the CURRENT contract so a future fix (surfacing the reload
/// error / rolling back the optimistic state) is directly verifiable. The
/// missing feedback is filed as an app bug in UX-REVIEW.md.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/settings/tabs/alarms_tab.dart';
import 'package:cognithor_frontend/settings/tabs/notes_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late List<AgentRecord> agents;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    agents = [AgentRecord(agentId: 'a1', name: 'Alpha')];
  });

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.labelText == label,
      );

  Finder dimmedRow(String text) => find.ancestor(
        of: find.widgetWithText(ListTile, text),
        matching: find.byWidgetPredicate(
          (w) => w is Opacity && w.opacity < 1.0,
        ),
      );

  /// The initial load returns [rows]; every later GET (the post-mutation
  /// reload) returns a 500. Registering the route this way keeps the failure
  /// scoped to the reload without any real delay or external state.
  void notesReloadFails(List<Map<String, dynamic>> rows) {
    var calls = 0;
    fake.handle('GET', '/agents/a1/notes', (_) async {
      calls++;
      return calls == 1
          ? FakeHttp.json(200, {'notes': rows})
          : FakeHttp.json(500, {'detail': 'reload down'});
    });
  }

  void alarmsReloadFails(List<Map<String, dynamic>> rows) {
    var calls = 0;
    fake.handle('GET', '/agents/a1/alarms', (_) async {
      calls++;
      return calls == 1
          ? FakeHttp.json(200, {'alarms': rows})
          : FakeHttp.json(500, {'detail': 'reload down'});
    });
  }

  Future<void> pumpNotes(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotesTab(apiClient: apiClient, agents: agents),
          ),
        ),
      );
      await pumpSettled(tester);
    });
  }

  Future<void> pumpAlarms(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AlarmsTab(apiClient: apiClient, agents: agents),
          ),
        ),
      );
      await pumpSettled(tester);
    });
  }

  group('NotesTab reload failure after a successful mutation', () {
    testWidgets('create POST succeeds but reload fails: the dimmed temp row '
        'persists with no error', (tester) async {
      notesReloadFails(<Map<String, dynamic>>[]);
      fake.jsonPost('/agents/a1/notes', {'id': 'real-1'});

      await pumpNotes(tester);
      expect(find.text('No notes'), findsOneWidget);

      await withFakeHttp(fake, () async {
        await tester.tap(find.byType(FloatingActionButton));
        await pumpSettled(tester);
        await tester.enterText(fieldByLabel('Title'), 'Idea');
        await tester.enterText(fieldByLabel('Content'), 'Remember this');
        await tester.tap(find.widgetWithText(FilledButton, 'Create'));
        await pumpSettled(tester);
      });

      // The write landed and the confirming reload ran (and failed).
      expect(fake.callCount('POST', '/agents/a1/notes'), 1);
      expect(fake.callCount('GET', '/agents/a1/notes'), 2);

      // The optimistic temp row is never replaced by a server row, so it stays
      // visible, still dimmed, and the swallowed reload failure shows no snackbar.
      expect(find.widgetWithText(ListTile, 'Idea'), findsOneWidget);
      expect(dimmedRow('Idea'), findsOneWidget);
      expect(find.text('No notes'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('edit PUT succeeds but reload fails: the optimistic content '
        'persists with no error', (tester) async {
      final note = <String, dynamic>{
        'id': 'n1',
        'title': 'Idea',
        'content': 'Old content',
        'max_interactions': 10,
        'interaction_count': 0,
      };
      notesReloadFails([note]);
      fake.jsonPut('/notes/n1', <String, dynamic>{});

      await pumpNotes(tester);
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'Idea'),
          matching: find.text('Old content'),
        ),
        findsOneWidget,
      );

      await withFakeHttp(fake, () async {
        await tester.tap(find.byIcon(Icons.edit));
        await pumpSettled(tester);
        await tester.enterText(fieldByLabel('Content'), 'New content');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await pumpSettled(tester);
      });

      expect(fake.callCount('PUT', '/notes/n1'), 1);
      expect(fake.callCount('GET', '/agents/a1/notes'), 2);

      // The in-memory edit survived the failed reload; no rollback, no feedback.
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'Idea'),
          matching: find.text('New content'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'Idea'),
          matching: find.text('Old content'),
        ),
        findsNothing,
      );
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('delete DELETE succeeds but reload fails: the row stays '
        'removed with no error', (tester) async {
      notesReloadFails([
        {
          'id': 'n1',
          'title': 'Idea',
          'content': 'To delete',
          'max_interactions': 10,
          'interaction_count': 0,
        },
      ]);
      fake.jsonDelete('/notes/n1');

      await pumpNotes(tester);
      expect(find.widgetWithText(ListTile, 'Idea'), findsOneWidget);

      await withFakeHttp(fake, () async {
        await tester.tap(find.byIcon(Icons.delete));
        await pumpSettled(tester);
      });

      expect(fake.callCount('DELETE', '/notes/n1'), 1);
      expect(fake.callCount('GET', '/agents/a1/notes'), 2);

      // The optimistic removal persists and the failed reload is silent.
      expect(find.widgetWithText(ListTile, 'Idea'), findsNothing);
      expect(find.text('No notes'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('AlarmsTab reload failure after a successful mutation', () {
    testWidgets('create POST succeeds but reload fails: the dimmed temp row '
        'persists with no error', (tester) async {
      alarmsReloadFails(<Map<String, dynamic>>[]);
      fake.jsonPost('/agents/a1/alarms', {'id': 'real-1'});

      await pumpAlarms(tester);
      expect(find.text('No alarms'), findsOneWidget);

      await withFakeHttp(fake, () async {
        await tester.tap(find.byType(FloatingActionButton));
        await pumpSettled(tester);
        // Far-future: the merged form rejects past agent-times against the
        // agent clock, and the old fixed 2026 date has aged into the past.
        await tester.enterText(fieldByLabel('Time'), '2126-06-09T11:00:00Z');
        await tester.enterText(fieldByLabel('Message'), 'Wake up');
        await tester.tap(find.widgetWithText(FilledButton, 'Create'));
        await pumpSettled(tester);
      });

      expect(fake.callCount('POST', '/agents/a1/alarms'), 1);
      expect(fake.callCount('GET', '/agents/a1/alarms'), 2);

      expect(find.widgetWithText(ListTile, 'Wake up'), findsOneWidget);
      expect(dimmedRow('Wake up'), findsOneWidget);
      expect(find.text('No alarms'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('cancel DELETE succeeds but reload fails: the row stays '
        'removed with no error', (tester) async {
      alarmsReloadFails([
        {
          'id': 'x1',
          'message': 'Standup',
          'alarm_time': '2026-06-09T10:00:00+00:00',
          'time_type': 'real',
          'triggered': false,
        },
      ]);
      fake.jsonDelete('/alarms/x1');

      await pumpAlarms(tester);
      expect(find.widgetWithText(ListTile, 'Standup'), findsOneWidget);

      await withFakeHttp(fake, () async {
        await tester.tap(find.byIcon(Icons.cancel));
        await pumpSettled(tester);
      });

      expect(fake.callCount('DELETE', '/alarms/x1'), 1);
      expect(fake.callCount('GET', '/agents/a1/alarms'), 2);

      expect(find.widgetWithText(ListTile, 'Standup'), findsNothing);
      expect(find.text('No alarms'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
