/// Typed, `ApiClient`-backed source for the capability registry.
///
/// The backend is authoritative but currently v1. Only the two endpoints that
/// actually exist are called here:
///
///   * `GET /apps/all`           — the global capability catalog;
///   * `GET /agents/{id}/apps`   — one agent's installations.
///
/// There is no agent-settings endpoint yet, so this service deliberately does
/// not offer one: nothing is fabricated to fill the gap. Rows the backend
/// returned with an unreadable shape are skipped defensively because it does
/// not validate its list rows or manifest column; the raw manifest string is
/// left intact for the adapter to preserve. One bad row can never hide the
/// valid capabilities behind it.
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

  /// Parse one list row into a typed record, skipping rows the unvalidated
  /// backend cannot express. The v1 routes return raw JSON with no schema
  /// validation: a row can be a scalar, or a map whose identity/flags are the
  /// wrong type. The record factories use strict casts, so one such row would
  /// throw out of the whole load and hide every valid capability behind it.
  /// Skipping an unreadable row matches the existing non-object handling and
  /// invents no backend state — a value that cannot be read as a typed record
  /// is not silently coerced into one either.
  static List<T> _parseRows<T>(
    List<dynamic> rows,
    T Function(Map<String, dynamic> json) parse,
  ) {
    final out = <T>[];
    for (final row in rows) {
      if (row is! Map) continue;
      try {
        out.add(parse(Map<String, dynamic>.from(row)));
      } catch (_) {
        // Unreadable row: not a capability this host can safely render.
      }
    }
    return out;
  }

  @override
  Future<List<AppRecord>> loadCatalog() async {
    final list = await _client.getList('/apps/all');
    return _parseRows<AppRecord>(list, AppRecord.fromJson);
  }

  @override
  Future<List<AgentAppRecord>> loadInstallations(String agentId) async {
    final list =
        await _client.getList('/agents/${_segment(agentId)}/apps');
    return _parseRows<AgentAppRecord>(list, AgentAppRecord.fromJson);
  }
}
