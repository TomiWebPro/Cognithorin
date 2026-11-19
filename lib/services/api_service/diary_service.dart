import '../cancel_token.dart';
import 'api_client.dart';
import 'models.dart';

/// Diary read/append for an agent.
///
/// Both routes are authenticated and therefore travel through the encrypted
/// [ApiClient] tier. The list endpoint wraps its rows in an `entries` array,
/// while the append endpoint returns an acknowledgement (not a [DiaryEntry]),
/// so each response is parsed with its own model.
class DiaryService {
  final ApiClient _client;

  DiaryService(this._client);

  /// `GET /agents/{agent_id}/diary?date=...`
  ///
  /// Returns `{agent_id, entries: [{date, content, created_at, updated_at}]}`.
  /// [date] is an optional `YYYY-MM-DD` filter understood by the backend.
  Future<List<DiaryEntry>> getDiary(
    String agentId, {
    String? date,
    CancelToken? cancelToken,
  }) async {
    final params = <String, String>{};
    if (date != null) params['date'] = date;
    final data = await _client.get(
      '/agents/$agentId/diary',
      queryParams: params,
      cancelToken: cancelToken,
    );
    final entries = (data['entries'] as List<dynamic>?) ?? const [];
    return entries
        .map((e) => DiaryEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// `POST /agents/{agent_id}/diary`
  ///
  /// Body key is `content` (required by the backend, which returns 422 when
  /// empty). The response is an acknowledgement, parsed to [DiaryAppendResult].
  Future<DiaryAppendResult> appendDiary(
    String agentId, {
    required String content,
    CancelToken? cancelToken,
  }) async {
    final data = await _client.post(
      '/agents/$agentId/diary',
      body: {'content': content},
      cancelToken: cancelToken,
    );
    return DiaryAppendResult.fromJson(data);
  }
}
