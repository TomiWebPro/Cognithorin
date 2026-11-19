import '../cancel_token.dart';
import 'api_client.dart';
import 'models.dart';

/// Notes CRUD for an agent.
///
/// All routes are authenticated and therefore travel through the encrypted
/// [ApiClient] tier. Bare-id routes (`/notes/{note_id}`) additionally require
/// the owning `agent_id` as a query parameter — the backend scopes access to
/// that owner and returns 404/422 without it (Issues #144/#145).
class NotesService {
  final ApiClient _client;

  NotesService(this._client);

  Future<List<NoteRecord>> getNotes(
    String agentId, {
    CancelToken? cancelToken,
  }) async {
    final data = await _client.get(
      '/agents/$agentId/notes',
      cancelToken: cancelToken,
    );
    final notes = (data['notes'] as List<dynamic>?) ?? const [];
    // The list rows carry no `agent_id` (it is only on the enclosing wrapper),
    // so inject the owner we already know from the path. Without this every
    // NoteRecord.agentId comes back empty for GET /agents/{id}/notes.
    return notes
        .map((e) => NoteRecord.fromJson(
              e as Map<String, dynamic>,
              agentId: agentId,
            ))
        .toList();
  }

  Future<NoteRecord> createNote(
    String agentId, {
    required String title,
    required String content,
    int maxInteractions = 10,
    CancelToken? cancelToken,
  }) async {
    final data = await _client.post(
      '/agents/$agentId/notes',
      body: {
        'title': title,
        'content': content,
        'max_interactions': maxInteractions,
      },
      cancelToken: cancelToken,
    );
    // The create acknowledgement echoes agent_id but omits max_interactions,
    // so carry the requested budget into the typed record instead of letting
    // it silently fall back to the model's default of 10.
    return NoteRecord.fromJson(data, maxInteractions: maxInteractions);
  }

  Future<NoteRecord> getNote(
    String noteId, {
    required String agentId,
    CancelToken? cancelToken,
  }) async {
    final data = await _client.get(
      '/notes/$noteId',
      queryParams: {'agent_id': agentId},
      cancelToken: cancelToken,
    );
    return NoteRecord.fromJson(data);
  }

  /// `PUT /notes/{note_id}` → `{note_id, content, title}`.
  ///
  /// The backend returns a write acknowledgement, not a full [NoteRecord]:
  /// there is no `agent_id` in the payload, so it is parsed into
  /// [NoteUpdateResult] rather than a note with an empty owner id.
  /// [agentId] is mandatory for Issue #144 owner scoping.
  Future<NoteUpdateResult> updateNote(
    String noteId, {
    required String agentId,
    required String content,
    String? title,
    CancelToken? cancelToken,
  }) async {
    final body = <String, dynamic>{'content': content};
    if (title != null) body['title'] = title;
    final data = await _client.put(
      '/notes/$noteId',
      queryParams: {'agent_id': agentId},
      body: body,
      cancelToken: cancelToken,
    );
    return NoteUpdateResult.fromJson(data);
  }

  /// `DELETE /notes/{note_id}` → `{"note_id", "status":"deleted"}`.
  ///
  /// [agentId] is mandatory for Issue #144 owner scoping. Unlike the alarm
  /// cancel route (which has [AlarmCancelResult]), the note delete ack now
  /// parses into the shared [DeleteResult].
  Future<DeleteResult> deleteNote(
    String noteId, {
    required String agentId,
    CancelToken? cancelToken,
  }) async =>
      DeleteResult.fromJson(await _client.delete(
        '/notes/$noteId',
        queryParams: {'agent_id': agentId},
        cancelToken: cancelToken,
      ));

  /// `POST /notes/{note_id}/extend` → `{note_id, max_interactions, status}`.
  ///
  /// The backend returns an acknowledgement (not a full [NoteRecord]), parsed
  /// to [NoteExtendResult]. [agentId] is mandatory for Issue #144 owner scoping.
  Future<NoteExtendResult> extendNote(
    String noteId, {
    required String agentId,
    int maxInteractions = 10,
    CancelToken? cancelToken,
  }) async {
    final data = await _client.post(
      '/notes/$noteId/extend',
      queryParams: {'agent_id': agentId},
      body: {'max_interactions': maxInteractions},
      cancelToken: cancelToken,
    );
    return NoteExtendResult.fromJson(data);
  }
}
