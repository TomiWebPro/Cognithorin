import '../cancel_token.dart';
import 'api_client.dart';
import 'models.dart';

/// CRUD service for agent alarms.
///
/// All routes are authenticated and therefore travel through the encrypted
/// [ApiClient] tier. The bare-id cancel route (`/alarms/{alarm_id}`) requires
/// the owning `agent_id` as a query parameter — the backend scopes the
/// operation to that owner and returns 404/422 without it (Issue #145).
/// [cancelAlarm] always supplies it so one agent can never clear another
/// agent's alarms.
class AlarmService {
  final ApiClient _client;

  AlarmService(this._client);

  /// `GET /agents/{agent_id}/alarms` → `{agent_id, alarms: [...]}`.
  Future<List<AlarmRecord>> getAlarms(
    String agentId, {
    CancelToken? cancelToken,
  }) async {
    final data = await _client.get(
      '/agents/$agentId/alarms',
      cancelToken: cancelToken,
    );
    final alarms = (data['alarms'] as List<dynamic>?) ?? const [];
    return alarms
        .map((e) => AlarmRecord.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// `POST /agents/{agent_id}/alarms`.
  ///
  /// Body keys match the backend contract: `time` (required),
  /// `message`, and `time_type` (`agent` or `real`).
  Future<AlarmCreateResult> createAlarm(
    String agentId, {
    required String time,
    String message = '',
    String timeType = 'agent',
    CancelToken? cancelToken,
  }) async {
    final data = await _client.post(
      '/agents/$agentId/alarms',
      body: {
        'time': time,
        'message': message,
        'time_type': timeType,
      },
      cancelToken: cancelToken,
    );
    return AlarmCreateResult.fromJson(data);
  }

  /// `DELETE /alarms/{alarm_id}?agent_id=...`.
  ///
  /// [agentId] is mandatory: backend Issue #145 owner-scopes the cancellation
  /// and rejects the request without it.
  Future<AlarmCancelResult> cancelAlarm(
    String alarmId, {
    required String agentId,
    CancelToken? cancelToken,
  }) async {
    final data = await _client.delete(
      '/alarms/$alarmId',
      queryParams: {'agent_id': agentId},
      cancelToken: cancelToken,
    );
    return AlarmCancelResult.fromJson(data);
  }
}
