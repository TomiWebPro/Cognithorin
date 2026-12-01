import 'api_client.dart';
import 'models.dart';

class RuntimeService {
  final ApiClient _client;

  RuntimeService(this._client);

  /// The backend includes authoritative alarms in both runtime routes.
  Future<List<AgentRuntime>> getAllRuntimes() async {
    final list = await _client.getList('/agents/runtime');
    return list
        .map((e) => AgentRuntime.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<AgentRuntime> getAgentRuntime(String agentId) async =>
      AgentRuntime.fromJson(await _client.get('/agents/$agentId/runtime'));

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
