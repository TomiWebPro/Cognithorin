import 'package:http/http.dart' as http;

import 'api_client.dart';

/// Typed record for the backend agent-run endpoints
/// (`POST /agents/{id}/runs`, `GET .../runs/{run_id}`,
/// `POST .../runs/{run_id}/cancel`).
///
/// `as_dict()` emits the fixed run fields plus the flat turn-loop summary
/// (`turn_count`, `final_response`, `turns`, `usage`, ...), so unknown summary
/// keys are preserved verbatim instead of dropped.
class AgentRunRecord {
  final String runId;
  final String agentId;
  final String goal;
  final String status;
  final bool cancelRequested;
  final String? error;
  final String? createdAt;
  final String? updatedAt;

  /// Turn-loop summary keys merged flat by the backend (everything except
  /// the shared `status` key).
  final Map<String, dynamic> summary;

  const AgentRunRecord({
    required this.runId,
    required this.agentId,
    required this.goal,
    required this.status,
    this.cancelRequested = false,
    this.error,
    this.createdAt,
    this.updatedAt,
    this.summary = const {},
  });

  bool get isTerminal => status != 'running' && status != 'queued';

  factory AgentRunRecord.fromJson(Map<String, dynamic> json) {
    const fixed = {
      'run_id',
      'agent_id',
      'goal',
      'status',
      'cancel_requested',
      'error',
      'created_at',
      'updated_at',
    };
    final summary = <String, dynamic>{};
    json.forEach((k, v) {
      if (!fixed.contains(k)) summary[k] = v;
    });
    return AgentRunRecord(
      runId: json['run_id'] as String? ?? '',
      agentId: json['agent_id'] as String? ?? '',
      goal: json['goal'] as String? ?? '',
      status: json['status'] as String? ?? '',
      cancelRequested: json['cancel_requested'] as bool? ?? false,
      error: json['error'] as String?,
      createdAt: json['created_at'] as String?,
      updatedAt: json['updated_at'] as String?,
      summary: summary,
    );
  }
}

/// Starts bounded runs and reads backend activity for Agent World.
class RunService {
  final ApiClient _client;

  RunService(this._client);

  /// `POST /agents/{agent_id}/runs` with `{goal, system_prompt?, temperature?,
  /// max_tokens?, max_turns?, timeout_seconds?}` → accepted run record.
  Future<AgentRunRecord> startRun(
    String agentId, {
    required String goal,
    String? systemPrompt,
    double? temperature,
    int? maxTokens,
    int? maxTurns,
    double? timeoutSeconds,
  }) async {
    final body = <String, dynamic>{'goal': goal};
    if (systemPrompt != null) body['system_prompt'] = systemPrompt;
    if (temperature != null) body['temperature'] = temperature;
    if (maxTokens != null) body['max_tokens'] = maxTokens;
    if (maxTurns != null) body['max_turns'] = maxTurns;
    if (timeoutSeconds != null) body['timeout_seconds'] = timeoutSeconds;
    final data = await _client.post(
      '/agents/${Uri.encodeComponent(agentId)}/runs',
      body: body,
      queryParams: {'background': 'true'},
    );
    return AgentRunRecord.fromJson(data);
  }

  Future<AgentRunRecord?> latestRun(String agentId) async {
    final result = await _client.get(
      '/agents/${Uri.encodeComponent(agentId)}/runs',
    );
    final run = result['run'];
    return run is Map<String, dynamic> ? AgentRunRecord.fromJson(run) : null;
  }

  /// Replays the events of a run after [afterSeq]. With [follow] the stream
  /// stays open for new ones, otherwise it ends after the known ones.
  Stream<Map<String, dynamic>> events(
    String agentId,
    String runId, {
    required int afterSeq,
    required http.Client client,
    bool follow = true,
  }) => _client.eventStream(
    '/agents/${Uri.encodeComponent(agentId)}/runs/${Uri.encodeComponent(runId)}/events',
    afterSeq: afterSeq,
    client: client,
    follow: follow,
  );

  /// `GET /agents/{agent_id}/runs/{run_id}`.
  Future<AgentRunRecord> getRun(String agentId, String runId) async {
    final data = await _client.get(
      '/agents/${Uri.encodeComponent(agentId)}/runs/${Uri.encodeComponent(runId)}',
    );
    return AgentRunRecord.fromJson(data);
  }

  /// `POST /agents/{agent_id}/runs/{run_id}/cancel`.
  Future<AgentRunRecord> cancelRun(String agentId, String runId) async {
    final data = await _client.post(
      '/agents/${Uri.encodeComponent(agentId)}/runs/${Uri.encodeComponent(runId)}/cancel',
    );
    return AgentRunRecord.fromJson(data);
  }
}
