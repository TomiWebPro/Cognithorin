import 'alarm_service.dart';
import 'api_client.dart';
import 'models.dart';

class RuntimeService {
  final ApiClient _client;
  late final AlarmService _alarmService = AlarmService(_client);

  RuntimeService(this._client);

  /// Fetch the batched per-agent runtime summaries.
  ///
  /// Both backend runtime routes try to read the alarm service from
  /// `app.state.alarm_service`, but it is registered under `alarm_svc`, so the
  /// `alarms`/`alarms_count` fields they emit are always empty/zero. Backfill
  /// them from the working owner-scoped `GET /agents/{agent_id}/alarms` route
  /// so the dashboard's alarm chip is accurate. Alarms are fetched concurrently
  /// and a failure for one agent degrades to the parsed (empty) runtime rather
  /// than taking down the whole dashboard.
  Future<List<AgentRuntime>> getAllRuntimes() async {
    final list = await _client.getList('/agents/runtime');
    final runtimes = list
        .map((e) => AgentRuntime.fromJson(e as Map<String, dynamic>))
        .toList();
    return Future.wait(runtimes.map(_withAlarms));
  }

  Future<AgentRuntime> getAgentRuntime(String agentId) async {
    final data = await _client.get('/agents/$agentId/runtime');
    return _withAlarms(AgentRuntime.fromJson(data));
  }

  /// Replace the (always-empty) runtime alarm list with the authoritative one.
  Future<AgentRuntime> _withAlarms(AgentRuntime runtime) async {
    try {
      final alarms = await _alarmService.getAlarms(runtime.agent.agentId);
      return runtime.copyWith(alarms: alarms, alarmsCount: alarms.length);
    } catch (_) {
      // A per-agent alarm lookup failing must not discard an otherwise valid
      // runtime summary (e.g. an agent deleted mid-refresh -> 404).
      return runtime;
    }
  }

  Future<Map<String, dynamic>> getAgentContext(String agentId) async {
    final data = await _client.get('/agents/$agentId/context');
    return {
      'context': data['context'] as String? ?? '',
      'last_updated': data['last_updated'] as String?,
    };
  }

  /// Typed variant of [getAgentContext]: parses `{context, last_updated}` into
  /// an [AgentContext].
  ///
  /// [getAgentContext] stays raw for callers that read individual keys (e.g.
  /// the dashboard context dialog); this method gives the endpoint a correctly
  /// parsed model like the typed stats and provider-test variants.
  Future<AgentContext> getAgentContextTyped(String agentId) async =>
      AgentContext.fromJson(await getAgentContext(agentId));
}
