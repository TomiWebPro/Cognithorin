import 'dart:async';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/settings/tabs/notes_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Tripwires for how [NotesTab] handles the payloads the backend actually
/// ships. The existing `notes_tab_test.dart` fabricates rows with `'id'`, but
/// `GET /agents/{agent_id}/notes` returns `'note_id'` — see UX-REVIEW.md entries
/// "Notes list rows are keyed by note_id" and "Note edit/delete omit the
/// required agent_id query parameter". These tests deliberately lock the
/// CURRENT, wrong behavior so a fix fails loudly and forces the expectations
/// below to be inverted. No socket, storage or preferences are touched.

/// A note shaped like `list_notes` in the backend's notes_router: `note_id`,
/// never `id`. `created_at`/`updated_at` are included for realism but are
/// ignored by the tab.
Map<String, dynamic> backendNote({
  required String noteId,
  String title = 'Idea',
  String content = 'Old content',
}) =>
    {
      'note_id': noteId,
      'title': title,
      'content': content,
      'max_interactions': 10,
      'interaction_count': 2,
      'created_at': '2026-06-08T00:00:00+00:00',
      'updated_at': '2026-06-08T00:00:00+00:00',
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late List<AgentRecord> agents;
  late List<Map<String, dynamic>> notes;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    agents = [AgentRecord(agentId: 'a1', name: 'Alpha')];
    notes = <Map<String, dynamic>>[];
    fake.handle(
      'GET',
      '/agents/a1/notes',
      (_) async => FakeHttp.json(200, {'notes': notes}),
    );
  });

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.labelText == label,
      );
  Finder noteRow(String title) => find.widgetWithText(ListTile, title);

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

  group('backend note rows expose note_id, but the tab reads id', () {
    /// TRIPWIRE: the row carries `note_id: 'n1'` and no `id`, so
    /// `'/notes/${note['id']}'` interpolates to `/notes/null`. Once the tab
    /// reads `note_id`, flip the assertion to `PUT /notes/n1`.
    testWidgets('editing a backend-shaped note PUTs to /notes/null',
        (tester) async {
      notes = [backendNote(noteId: 'n1')];
      final putGate = Completer<http.StreamedResponse>();
      fake.handle('PUT', '/notes/null', (_) => putGate.future);

      await pumpNotes(tester);
      await withFakeHttp(fake, () async {
        await tester.tap(
          find.descendant(of: noteRow('Idea'), matching: find.byIcon(Icons.edit)),
        );
        await pumpSettled(tester);
        await tester.enterText(fieldByLabel('Content'), 'New content');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await pumpSettled(tester);
      });

      expect(fake.callCount('PUT', '/notes/null'), 1,
          reason: 'note_id is ignored; the null id leaks into the URL');
      expect(fake.callCount('PUT', '/notes/n1'), 0);

      // Resolve the gated PUT under the fake zone so the reload continuation
      // stays hermetic and no future is left pending at disposal.
      await withFakeHttp(fake, () async {
        putGate.complete(FakeHttp.json(200, <String, dynamic>{}));
        await pumpSettled(tester);
      });
    });

    /// TRIPWIRE: `onPressed: () => _deleteNote(note['id'] as String)` casts a
    /// null to String before `_deleteNote` runs, so the tap throws and no
    /// DELETE is issued. Once the tab reads `note_id`, expect a clean
    /// `DELETE /notes/n1` and `tester.takeException()` to be null.
    testWidgets('deleting a backend-shaped note throws before issuing a DELETE',
        (tester) async {
      notes = [backendNote(noteId: 'n1', title: 'To delete')];

      await pumpNotes(tester);
      await withFakeHttp(fake, () async {
        await tester.tap(
          find.descendant(
            of: noteRow('To delete'),
            matching: find.byIcon(Icons.delete),
          ),
        );
        await pumpSettled(tester);
      });

      expect(tester.takeException(), isA<TypeError>());
      expect(fake.requests.where((r) => r.method == 'DELETE'), isEmpty);
      expect(noteRow('To delete'), findsOneWidget);
    });
  });

  group('note edit/delete omit the required agent_id query parameter', () {
    /// Uses the legacy `id` fixture so this isolates the missing query param
    /// from the note_id bug above. The backend's PUT /notes/{note_id} declares
    /// a bare `agent_id: str` query parameter (Issue #144), so the current URL
    /// is a 422. TRIPWIRE: once the tab appends `?agent_id=a1`, expect
    /// `url.queryParameters['agent_id'] == 'a1'`.
    testWidgets('editing a note PUTs without an agent_id query parameter',
        (tester) async {
      notes = [
        {
          'id': 'n1',
          'title': 'Idea',
          'content': 'Old content',
          'max_interactions': 10,
          'interaction_count': 0,
        }
      ];
      fake.jsonPut('/notes/n1', <String, dynamic>{});

      await pumpNotes(tester);
      await withFakeHttp(fake, () async {
        await tester.tap(
          find.descendant(of: noteRow('Idea'), matching: find.byIcon(Icons.edit)),
        );
        await pumpSettled(tester);
        await tester.enterText(fieldByLabel('Content'), 'New content');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await pumpSettled(tester);
      });

      final put = fake.requests.lastWhere((r) => r.method == 'PUT');
      expect(put.url.path, '/notes/n1');
      expect(put.url.queryParameters['agent_id'], isNull,
          reason: 'backend requires ?agent_id=<owner> for bare-id note routes');
    });

    testWidgets('deleting a note sends DELETE without an agent_id query parameter',
        (tester) async {
      notes = [
        {
          'id': 'n1',
          'title': 'To delete',
          'content': 'x',
          'max_interactions': 10,
          'interaction_count': 0,
        }
      ];
      fake.jsonDelete('/notes/n1');

      await pumpNotes(tester);
      await withFakeHttp(fake, () async {
        await tester.tap(
          find.descendant(
            of: noteRow('To delete'),
            matching: find.byIcon(Icons.delete),
          ),
        );
        await pumpSettled(tester);
      });

      final del = fake.requests.lastWhere((r) => r.method == 'DELETE');
      expect(del.url.path, '/notes/n1');
      expect(del.url.queryParameters['agent_id'], isNull,
          reason: 'backend requires ?agent_id=<owner> for bare-id note routes');
    });
  });
}
