import 'dart:async';
import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/settings/tabs/notes_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// NotesTab talks only to [ApiClient] (top-level `http.*` functions), so the
/// in-memory [FakeHttp] transport is enough to keep every CRUD path hermetic:
/// no socket, secure storage or shared preferences is touched. The patterns
/// here mirror the alarms/apps tab suites: a mutable backing store lets a
/// create/edit/delete change what the following reload returns.

String requestBody(FakeHttp fake) => (fake.requests.last as http.Request).body;

Map<String, dynamic> noteJson({
  required String id,
  required String title,
  required String content,
  int maxInteractions = 10,
  int interactionCount = 0,
}) =>
    {
      'id': id,
      'title': title,
      'content': content,
      'max_interactions': maxInteractions,
      'interaction_count': interactionCount,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late List<AgentRecord> agents;
  late List<Map<String, dynamic>> notes;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    agents = [
      AgentRecord(agentId: 'a1', name: 'Alpha'),
      AgentRecord(agentId: 'b2', name: 'Bravo'),
    ];
    notes = <Map<String, dynamic>>[];
    fake.handle(
      'GET',
      '/agents/a1/notes',
      (_) async => FakeHttp.json(200, {'notes': notes}),
    );
    fake.jsonGet('/agents/b2/notes', {
      'notes': [noteJson(id: 'b9', title: 'Bravo Note', content: 'From Bravo')],
    });
  });

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.labelText == label,
      );

  /// Scope title assertions to the note row: a dismissed dialog's EditableText
  /// lingers during its animation and would otherwise double-match the title.
  Finder noteRow(String title) => find.widgetWithText(ListTile, title);

  Future<void> pumpNotes(
    WidgetTester tester, {
    List<AgentRecord>? withAgents,
  }) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotesTab(
              apiClient: apiClient,
              agents: withAgents ?? agents,
            ),
          ),
        ),
      );
      await pumpSettled(tester);
    });
  }

  Future<void> openCreateDialog(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.tap(find.byType(FloatingActionButton));
      await pumpSettled(tester);
    });
    expect(find.text('Create Note'), findsOneWidget);
  }

  group('NotesTab loading and empty states', () {
    testWidgets('renders each note with a snippet and interaction counters',
        (tester) async {
      notes = [
        noteJson(
          id: 'n1',
          title: 'Idea',
          content: 'Remember the milk',
          interactionCount: 2,
          maxInteractions: 10,
        ),
      ];

      await pumpNotes(tester);

      expect(fake.callCount('GET', '/agents/a1/notes'), 1);
      expect(noteRow('Idea'), findsOneWidget);
      expect(find.text('Remember the milk'), findsOneWidget);
      expect(find.text('Interactions: 2/10'), findsNothing); // only in edit dialog
      expect(find.text('No notes'), findsNothing);
      expect(find.byIcon(Icons.edit), findsOneWidget);
      expect(find.byIcon(Icons.delete), findsOneWidget);
    });

    testWidgets('clamps a long content snippet to 80 chars with ellipsis',
        (tester) async {
      final long = 'x' * 90;
      notes = [noteJson(id: 'n1', title: 'Long', content: long)];

      await pumpNotes(tester);

      expect(
        find.textContaining('${'x' * 80}...'),
        findsOneWidget,
      );
    });

    testWidgets('shows the empty state when the agent has no notes',
        (tester) async {
      await pumpNotes(tester);

      expect(find.text('No notes'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });

    testWidgets('performs no request and shows a message without agents',
        (tester) async {
      await pumpNotes(tester, withAgents: <AgentRecord>[]);

      expect(find.text('No agents available'), findsOneWidget);
      expect(fake.requests, isEmpty);
      expect(find.byType(FloatingActionButton), findsNothing);
    });

    testWidgets('switching agents reloads that agent\'s notes', (tester) async {
      await pumpNotes(tester);
      expect(find.text('No notes'), findsOneWidget);

      await withFakeHttp(fake, () async {
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await pumpSettled(tester);
        await tester.tap(find.text('Bravo (b2)').last);
        await pumpSettled(tester);
      });

      expect(fake.callCount('GET', '/agents/b2/notes'), 1);
      expect(noteRow('Bravo Note'), findsOneWidget);
    });

    /// Mirrors the DiaryTab cancellation contract: switching agents cancels
    /// the first GET through its CancelToken, so a late response for the old
    /// agent must never replace the rows just loaded for the new one. Without
    /// the cancelToken wired into the GET the stale row would win here.
    testWidgets('a stale first-agent response cannot overwrite the switched-to agent',
        (tester) async {
      final firstGate = Completer<http.StreamedResponse>();
      fake.handle('GET', '/agents/a1/notes', (_) => firstGate.future);
      notes = [noteJson(id: 'a1', title: 'Alpha Note', content: 'From Alpha')];

      await withFakeHttp(fake, () async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: NotesTab(apiClient: apiClient, agents: agents),
            ),
          ),
        );
        await tester.pump();
      });

      // The first agent's request is still in flight: the spinner is shown.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await withFakeHttp(fake, () async {
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await pumpSettled(tester);
        await tester.tap(find.text('Bravo (b2)').last);
        await pumpSettled(tester);
      });

      expect(fake.callCount('GET', '/agents/b2/notes'), 1);
      expect(noteRow('Bravo Note'), findsOneWidget);
      expect(noteRow('Alpha Note'), findsNothing);

      // The stale response lands late; the cancelled completer has already
      // discarded it, so Bravo's rows stay on screen.
      await withFakeHttp(fake, () async {
        firstGate.complete(FakeHttp.json(200, {
          'notes': [noteJson(id: 'stale', title: 'STALE Note', content: 'Stale')],
        }));
        await pumpSettled(tester);
      });

      expect(noteRow('STALE Note'), findsNothing);
      expect(noteRow('Bravo Note'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('NotesTab create', () {
    testWidgets('optimistically inserts a temp note, then reloads after POST',
        (tester) async {
      final postGate = Completer<http.StreamedResponse>();
      fake.handle('POST', '/agents/a1/notes', (_) => postGate.future);

      await pumpNotes(tester);
      await openCreateDialog(tester);
      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Title'), 'Idea');
        await tester.enterText(fieldByLabel('Content'), 'Remember this');
        await tester.enterText(fieldByLabel('Max Interactions'), '7');
        await pumpSettled(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Create'));
        await pumpSettled(tester);
      });

      expect(fake.callCount('POST', '/agents/a1/notes'), 1);
      expect(jsonDecode(requestBody(fake)), {
        'title': 'Idea',
        'content': 'Remember this',
        'max_interactions': 7,
      });
      // POST is still pending: the optimistic temp row is visible and dimmed.
      expect(noteRow('Idea'), findsOneWidget);
      expect(
        find.ancestor(
          of: noteRow('Idea'),
          matching: find.byWidgetPredicate(
            (w) => w is Opacity && w.opacity < 1.0,
          ),
        ),
        findsOneWidget,
      );

      // The server confirms; the reload replaces the temp row with the real one.
      notes = [noteJson(id: 'real-1', title: 'Idea', content: 'Remember this')];
      await withFakeHttp(fake, () async {
        postGate.complete(FakeHttp.json(200, {'id': 'real-1'}));
        await pumpSettled(tester);
      });

      expect(fake.callCount('GET', '/agents/a1/notes'), 2);
      expect(noteRow('Idea'), findsOneWidget);
      expect(
        find.ancestor(
          of: noteRow('Idea'),
          matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity < 1.0),
        ),
        findsNothing,
      );
    });

    /// The "Max Interactions" field is a plain TextField (the numeric
    /// keyboardType is advisory only), so arbitrary text reaches
    /// `int.tryParse(...) ?? 10` in both the optimistic row and the POST body.
    /// A non-numeric value therefore silently persists as 10 — the same value
    /// used by both fallbacks — with no validation feedback. Lock that wire
    /// contract: the backend receives 10, not the typed text, and the dimmed
    /// optimistic row reports 0/10 when opened.
    testWidgets('a non-numeric Max Interactions silently becomes 10 in the '
        'optimistic row and POST body', (tester) async {
      final postGate = Completer<http.StreamedResponse>();
      fake.handle('POST', '/agents/a1/notes', (_) => postGate.future);

      await pumpNotes(tester);
      await openCreateDialog(tester);
      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Title'), 'Idea');
        await tester.enterText(fieldByLabel('Content'), 'Remember this');
        await tester.enterText(fieldByLabel('Max Interactions'), 'abc');
        await pumpSettled(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Create'));
        await pumpSettled(tester);
      });

      expect(fake.callCount('POST', '/agents/a1/notes'), 1);
      expect(jsonDecode(requestBody(fake)), {
        'title': 'Idea',
        'content': 'Remember this',
        'max_interactions': 10,
      });

      // The dimmed optimistic temp note carries the same coerced default; open
      // its view dialog to read the interaction counter.
      expect(
        find.ancestor(
          of: noteRow('Idea'),
          matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity < 1.0),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byIcon(Icons.edit));
      await pumpSettled(tester);
      expect(find.text('Interactions: 0/10'), findsOneWidget);

      // Close the view dialog and resolve the gated POST so no timer or future
      // is left pending when the tree is disposed.
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await pumpSettled(tester);
      notes = [noteJson(id: 'real-1', title: 'Idea', content: 'Remember this', maxInteractions: 10)];
      await withFakeHttp(fake, () async {
        postGate.complete(FakeHttp.json(200, {'id': 'real-1'}));
        await pumpSettled(tester);
      });
    });

    testWidgets('rolls back the temp note and shows an error when POST fails',
        (tester) async {
      fake.jsonPost('/agents/a1/notes', {'detail': 'boom'}, statusCode: 500);

      await pumpNotes(tester);
      await openCreateDialog(tester);
      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Title'), 'Idea');
        await tester.enterText(fieldByLabel('Content'), 'Remember this');
        await pumpSettled(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Create'));
        await pumpSettled(tester);
      });

      expect(fake.callCount('POST', '/agents/a1/notes'), 1);
      expect(noteRow('Idea'), findsNothing);
      expect(find.text('No notes'), findsOneWidget);
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
    });
  });

  /// The dialogs' Cancel action is a pure `Navigator.pop` — it must not insert
  /// an optimistic row, issue a write, or show feedback. The happy paths and
  /// failed-write rollbacks above are locked, but the negative dismiss path had
  /// no assertion: an accidental write or mutation on dismiss went unnoticed.
  group('NotesTab dialog cancel is a no-op', () {
    testWidgets('cancelling Create Note inserts nothing and POSTs nothing',
        (tester) async {
      notes = [noteJson(id: 'n1', title: 'Existing', content: 'Keep me')];

      await pumpNotes(tester);
      await openCreateDialog(tester);
      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Title'), 'Idea');
        await tester.enterText(fieldByLabel('Content'), 'Remember this');
        await tester.enterText(fieldByLabel('Max Interactions'), '7');
        await pumpSettled(tester);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        // Let the dialog route finish popping; pumpSettled's few frames leave
        // its title Text still mounted during the reverse transition.
        await tester.pumpAndSettle();
      });

      expect(find.text('Create Note'), findsNothing);
      expect(fake.callCount('POST', '/agents/a1/notes'), 0);
      expect(noteRow('Idea'), findsNothing);
      // The pre-existing row is untouched: no optimistic insert and no reload.
      expect(noteRow('Existing'), findsOneWidget);
      expect(fake.callCount('GET', '/agents/a1/notes'), 1);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('cancelling the edit dialog PUTs nothing and keeps old content',
        (tester) async {
      notes = [noteJson(id: 'n1', title: 'Idea', content: 'Old content')];

      await pumpNotes(tester);
      await withFakeHttp(fake, () async {
        await tester.tap(find.byIcon(Icons.edit));
        await pumpSettled(tester);
        await tester.enterText(fieldByLabel('Content'), 'New content');
        await pumpSettled(tester);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await pumpSettled(tester);
      });

      expect(fake.callCount('PUT', '/notes/n1'), 0);
      // Scope to the ListTile: the dismissed dialog's EditableText may still
      // be animating out and would otherwise double-match the string.
      expect(
        find.descendant(of: noteRow('Idea'), matching: find.text('Old content')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: noteRow('Idea'), matching: find.text('New content')),
        findsNothing,
      );
      expect(fake.callCount('GET', '/agents/a1/notes'), 1);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  group('NotesTab edit', () {
    setUp(() {
      notes = [
        noteJson(id: 'n1', title: 'Idea', content: 'Old content', interactionCount: 2),
      ];
    });

    testWidgets('PUTs edited content to the note endpoint and reloads',
        (tester) async {
      final putGate = Completer<http.StreamedResponse>();
      fake.handle('PUT', '/notes/n1', (_) => putGate.future);

      await pumpNotes(tester);
      await withFakeHttp(fake, () async {
        await tester.tap(find.byIcon(Icons.edit));
        await pumpSettled(tester);
        expect(find.text('Interactions: 2/10'), findsOneWidget);

        await tester.enterText(fieldByLabel('Content'), 'New content');
        await pumpSettled(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await pumpSettled(tester);
      });

      expect(fake.callCount('PUT', '/notes/n1'), 1);
      expect(jsonDecode(requestBody(fake)), {'content': 'New content'});

      // The POST/PUT continuation that triggers the reload runs in the zone
      // active when the gate completes, so complete it under [withFakeHttp].
      notes = [noteJson(id: 'n1', title: 'Idea', content: 'New content')];
      await withFakeHttp(fake, () async {
        putGate.complete(FakeHttp.json(200, <String, dynamic>{}));
        await pumpSettled(tester);
      });

      expect(fake.callCount('GET', '/agents/a1/notes'), 2);
      expect(
        find.descendant(of: noteRow('Idea'), matching: find.text('New content')),
        findsOneWidget,
      );
    });

    testWidgets('restores the old content and shows an error when PUT fails',
        (tester) async {
      final putGate = Completer<http.StreamedResponse>();
      fake.handle('PUT', '/notes/n1', (_) => putGate.future);

      await pumpNotes(tester);
      await withFakeHttp(fake, () async {
        await tester.tap(find.byIcon(Icons.edit));
        await pumpSettled(tester);
        await tester.enterText(fieldByLabel('Content'), 'New content');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await pumpSettled(tester);
      });

      expect(fake.callCount('PUT', '/notes/n1'), 1);
      await withFakeHttp(fake, () async {
        putGate.complete(FakeHttp.json(500, {'detail': 'boom'}));
        await pumpSettled(tester);
      });

      expect(find.textContaining('ApiException(500)'), findsOneWidget);
      expect(
        find.descendant(of: noteRow('Idea'), matching: find.text('Old content')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: noteRow('Idea'), matching: find.text('New content')),
        findsNothing,
      );
    });
  });

  group('NotesTab delete', () {
    setUp(() {
      notes = [noteJson(id: 'n1', title: 'Idea', content: 'To delete')];
    });

    testWidgets('optimistically removes a note and confirms via DELETE',
        (tester) async {
      final deleteGate = Completer<http.StreamedResponse>();
      fake.handle('DELETE', '/notes/n1', (_) => deleteGate.future);

      await pumpNotes(tester);
      expect(noteRow('Idea'), findsOneWidget);

      await withFakeHttp(fake, () async {
        await tester.tap(find.byIcon(Icons.delete));
        await pumpSettled(tester);
      });

      // Optimistic removal is observable while the DELETE is in flight.
      expect(fake.callCount('DELETE', '/notes/n1'), 1);
      expect(noteRow('Idea'), findsNothing);

      notes = <Map<String, dynamic>>[];
      await withFakeHttp(fake, () async {
        deleteGate.complete(FakeHttp.json(200, <String, dynamic>{}));
        await pumpSettled(tester);
      });

      expect(find.text('No notes'), findsOneWidget);
    });

    testWidgets('restores the note and shows an error when DELETE fails',
        (tester) async {
      fake.jsonDelete('/notes/n1', statusCode: 500);

      await pumpNotes(tester);
      await withFakeHttp(fake, () async {
        await tester.tap(find.byIcon(Icons.delete));
        await pumpSettled(tester);
      });

      expect(fake.callCount('DELETE', '/notes/n1'), 1);
      expect(noteRow('Idea'), findsOneWidget);
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
    });
  });
}
