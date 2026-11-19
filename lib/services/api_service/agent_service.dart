import 'api_client.dart';
import 'models.dart';

class AgentService {
  final ApiClient _client;

  AgentService(this._client);

  Future<List<AgentRecord>> getAgents() async {
    final list = await _client.getList('/agents');
    return list
        .map((e) => AgentRecord.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<AgentRecord> getAgent(String agentId) async {
    final data = await _client.get('/agents/$agentId');
    return AgentRecord.fromJson(data);
  }

  Future<AgentRecord> createAgent(Map<String, dynamic> body) async {
    final data = await _client.post('/agents', body: body);
    return AgentRecord.fromJson(data);
  }

  /// Typed variant of [createAgent] for `POST /agents`.
  ///
  /// [AgentMutation.toCreateJson] emits exactly the writable keys the backend
  /// reads, keeping the snake_case names and letting the backend apply its
  /// defaults for any omitted field. The raw [createAgent] stays for callers
  /// that already build a body map.
  Future<AgentRecord> createAgentTyped(AgentMutation mutation) =>
      createAgent(mutation.toCreateJson());

  Future<AgentRecord> updateAgent(
      String agentId, Map<String, dynamic> body) async {
    final data = await _client.put('/agents/$agentId', body: body);
    return AgentRecord.fromJson(data);
  }

  /// Typed variant of [updateAgent] for `PUT /agents/{agent_id}`.
  ///
  /// [AgentMutation.toUpdateJson] emits only the supplied fields, so a caller
  /// can pause/resume (`status`) or tweak one setting without accidentally
  /// clearing the others. The raw [updateAgent] stays for map-based callers.
  Future<AgentRecord> updateAgentTyped(
          String agentId, AgentMutation mutation) =>
      updateAgent(agentId, mutation.toUpdateJson());

  /// `DELETE /agents/{agent_id}` → `{"deleted": true}`.
  Future<DeleteResult> deleteAgent(String agentId) async =>
      DeleteResult.fromJson(await _client.delete('/agents/$agentId'));
}
