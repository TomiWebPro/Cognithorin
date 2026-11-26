/// Typed, `ApiClient`-backed source for the capability registry.
///
/// The backend is authoritative but currently v1. Only the two endpoints that
/// actually exist are called here:
///
///   * `GET /apps/all`           — the global capability catalog;
///   * `GET /agents/{id}/apps`   — one agent's installations.
///
/// There is no agent-settings endpoint yet, so this service deliberately does
/// not offer one: nothing is fabricated to fill the gap. Non-object rows are
/// skipped defensively because the backend does not validate its manifest
/// column; the raw manifest string is left intact for the adapter to preserve.
library;

import 'api_client.dart';
import 'models.dart';

/// The narrow data source the registry depends on.
///
/// [CapabilityService] implements it against the real API; tests provide a
/// synthetic implementation. Keeping the port here (rather than in the
/// registry) preserves the natural services -> capabilities dependency.
abstract class CapabilitySource {
  Future<List<AppRecord>> loadCatalog();

  Future<List<AgentAppRecord>> loadInstallations(String agentId);
}

class CapabilityService implements CapabilitySource {
  final ApiClient _client;

  CapabilityService(this._client);

  /// A single path segment may contain spaces, `?`, `#`, `%` or non-ASCII
  /// characters. Mirrors `AppService`/`ProviderService` so the backend's
  /// `{agent_id}` route parameter receives the exact id.
  static String _segment(String value) => Uri.encodeComponent(value);

  @override
  Future<List<AppRecord>> loadCatalog() async {
    final list = await _client.getList('/apps/all');
    return list
        .whereType<Map>()
        .map((e) => AppRecord.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  @override
  Future<List<AgentAppRecord>> loadInstallations(String agentId) async {
    final list =
        await _client.getList('/agents/${_segment(agentId)}/apps');
    return list
        .whereType<Map>()
        .map((e) => AgentAppRecord.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }
}
