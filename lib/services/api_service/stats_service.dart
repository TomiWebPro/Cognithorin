import 'api_client.dart';
import 'models.dart';

/// Statistics service for the authenticated `/stats/*` endpoints.
///
/// The raw [getTokenUsage]/[getTiming]/… methods mirror the backend envelopes
/// and stay available for callers that need the unmodified maps. Alongside them
/// the `*ByPeriod`/`*PerAgent` methods parse the exact same payloads into the
/// typed models in `models.dart`, so every stats response has a correctly
/// parsed service method (including the `idle` breakdown and the per-agent
/// `_name` special key, which the raw maps leave for callers to handle).
class StatsService {
  final ApiClient _client;
  StatsService(this._client);

  Future<Map<String, dynamic>> getTokenUsage({
    List<String>? periods,
    String? agentId,
  }) async {
    final params = <String, String>{};
    if (periods != null && periods.isNotEmpty) {
      params['periods'] = periods.join(',');
    }
    if (agentId != null) {
      params['agent_id'] = agentId;
    }
    final data = await _client.get('/stats/tokens', queryParams: params);
    return data;
  }

  Future<Map<String, dynamic>> getTokenUsageByAgent({
    List<String>? periods,
  }) async {
    final params = <String, String>{};
    if (periods != null && periods.isNotEmpty) {
      params['periods'] = periods.join(',');
    }
    final data = await _client.get('/stats/tokens/by-agent', queryParams: params);
    return data;
  }

  Future<Map<String, dynamic>> getTiming({
    List<String>? periods,
    String? agentId,
  }) async {
    final params = <String, String>{};
    if (periods != null && periods.isNotEmpty) {
      params['periods'] = periods.join(',');
    }
    if (agentId != null) {
      params['agent_id'] = agentId;
    }
    final data = await _client.get('/stats/timing', queryParams: params);
    return data;
  }

  Future<Map<String, dynamic>> getTimingByAgent({
    List<String>? periods,
  }) async {
    final params = <String, String>{};
    if (periods != null && periods.isNotEmpty) {
      params['periods'] = periods.join(',');
    }
    final data = await _client.get('/stats/timing/by-agent', queryParams: params);
    return data;
  }

  /// `GET /stats/tokens` → `{period: PeriodTokenUsage}`.
  Future<Map<String, PeriodTokenUsage>> getTokenUsageByPeriod({
    List<String>? periods,
    String? agentId,
  }) async {
    final data = await getTokenUsage(periods: periods, agentId: agentId);
    final rows = (data['periods'] as Map<String, dynamic>?) ?? const {};
    return rows.map(
      (k, v) => MapEntry(
        k,
        PeriodTokenUsage.fromJson(v as Map<String, dynamic>),
      ),
    );
  }

  /// `GET /stats/tokens/by-agent` → `{agent_id: AgentTokenSummary}`.
  Future<Map<String, AgentTokenSummary>> getTokenUsagePerAgent({
    List<String>? periods,
  }) async {
    final data = await getTokenUsageByAgent(periods: periods);
    final rows = (data['agents'] as Map<String, dynamic>?) ?? const {};
    return rows.map(
      (k, v) => MapEntry(
        k,
        AgentTokenSummary.fromJson(k, v as Map<String, dynamic>),
      ),
    );
  }

  /// `GET /stats/timing` → period breakdowns plus the `idle` breakdown.
  Future<TimingSnapshot> getTimingByPeriod({
    List<String>? periods,
    String? agentId,
  }) async {
    final data = await getTiming(periods: periods, agentId: agentId);
    return TimingSnapshot.fromJson(data);
  }

  /// `GET /stats/timing/by-agent` → `{agent_id: AgentTimingSummary}`.
  Future<Map<String, AgentTimingSummary>> getTimingPerAgent({
    List<String>? periods,
  }) async {
    final data = await getTimingByAgent(periods: periods);
    final rows = (data['agents'] as Map<String, dynamic>?) ?? const {};
    return rows.map(
      (k, v) => MapEntry(
        k,
        AgentTimingSummary.fromJson(k, v as Map<String, dynamic>),
      ),
    );
  }
}
