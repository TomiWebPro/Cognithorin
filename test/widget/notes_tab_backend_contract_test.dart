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
/// required agent_id query parameter".
///
/// The merged tab (build/fe-settings + build/fe-api, issue #144) reads
/// `note_id` (falling back to a stale `id`) and scopes every note write with
/// `?agent_id=<owner>`. These tests lock that fixed contract. No socket,
/// storage or preferences are touched.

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

  group('backend note rows expose note_id, and the tab reads it', () {
    /// The row carries `note_id: 'n1'` and no `id`; the fixed tab resolves the
    /// id from `note_id` (falling back to a stale `id`) so the PUT targets
    /// `/notes/n1` scoped with `?agent_id=a1` — never `/notes/null`.
    testWidgets('editing a backend-shaped note PUTs to /notes/n1',
        (tester) async {
      notes = [backendNote(noteId: 'n1')];
      final putGate = Completer<http.StreamedResponse>();
      fake.handle('PUT', '/notes/n1', (_) => putGate.future);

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

      expect(fake.callCount('PUT', '/notes/n1'), 1,
          reason: 'the note id is read from note_id');
      expect(fake.callCount('PUT', '/notes/null'), 0);
      final put = fake.requests.lastWhere((r) => r.method == 'PUT');
      expect(put.url.queryParameters['agent_id'], 'a1');

      // Resolve the gated PUT under the fake zone so the reload continuation
      // stays hermetic and no future is left pending at disposal.
      await withFakeHttp(fake, () async {
        putGate.complete(FakeHttp.json(200, <String, dynamic>{}));
        await pumpSettled(tester);
      });
    });

    /// The fixed tab resolves the id from `note_id`, so deleting issues a
    /// clean owner-scoped `DELETE /notes/n1?agent_id=a1` with no throw.
    testWidgets('deleting a backend-shaped note issues an owner-scoped DELETE',
        (tester) async {
      notes = [backendNote(noteId: 'n1', title: 'To delete')];
      // The tab reloads after a delete; mirror the backend by dropping the
      // row from the fixture so the reload reflects the deletion.
      fake.handle('DELETE', '/notes/n1', (_) async {
        notes.removeWhere((n) => (n['note_id'] ?? n['id']) == 'n1');
        return FakeHttp.json(200, <String, dynamic>{});
      });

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

      expect(tester.takeException(), isNull);
      final dels =
          fake.requests.where((r) => r.method == 'DELETE').toList();
      expect(dels, hasLength(1));
      expect(dels.single.url.path, '/notes/n1');
      expect(dels.single.url.queryParameters['agent_id'], 'a1');
      expect(noteRow('To delete'), findsNothing);
    });
  });

  group('note edit/delete carry the required agent_id query parameter', () {
    /// Uses the legacy `id` fixture to show the stale-`id` fallback is still
    /// owner-scoped. The backend's PUT /notes/{note_id} declares a bare
    /// `agent_id: str` query parameter (Issue #144), so the tab appends
    /// `?agent_id=a1`.
    testWidgets('editing a note PUTs with an agent_id query parameter',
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
      expect(put.url.queryParameters['agent_id'], 'a1',
          reason: 'backend requires ?agent_id=<owner> for bare-id note routes');
    });

    testWidgets('deleting a note sends DELETE with an agent_id query parameter',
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
      expect(del.url.queryParameters['agent_id'], 'a1',
          reason: 'backend requires ?agent_id=<owner> for bare-id note routes');
    });
  });
}
