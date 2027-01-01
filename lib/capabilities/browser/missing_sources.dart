import '../../l10n/l10n.dart';
import '../../services/api_service/models.dart';
import 'capability_lifecycle.dart';

/// One agent's installation whose `app_id` no longer appears in the global
/// capability catalog.
///
/// The backend keeps installations when an app is unregistered (the registry
/// delete only removes the catalog row), so these rows are real, observable
/// capability state. Without a dedicated view they were silently omitted from
/// the Apps tab: no catalog card renders them, the user could not see why an
/// agent still had a dead capability, and the only cleanup action was hidden.
/// Surfacing them is "no silent capability loss", not a new backend semantic.
class MissingSourceInstallation {
  const MissingSourceInstallation({
    required this.agentId,
    required this.installation,
    required this.lifecycle,
  });

  final String agentId;
  final AgentAppRecord installation;
  final CapabilityLifecycle lifecycle;

  /// Presence of a stored config is readable; its values are not. With no
  /// manifest there is no schema to interpret them, and secrets must never be
  /// echoed, so the UI reports only whether something is stored.
  bool get hasStoredConfig =>
      installation.config != null && installation.config!.isNotEmpty;

  static String get configNotice =>
      tr('Stored settings are retained but cannot be inspected without the source.');
}

/// Find installations whose app id is absent from [catalog].
///
/// Pure and schema-driven: it compares ids only, so no app-specific knowledge
/// is involved. A catalog row with `is_available: false` is NOT missing — it is
/// rendered by the normal lifecycle resolver — so it is excluded here. Only
/// installations with no catalog record at all produce an entry.
List<MissingSourceInstallation> findMissingSourceInstallations(
  Iterable<AppRecord> catalog,
  Map<String, List<AgentAppRecord>> agentApps,
) {
  final knownIds = catalog.map((app) => app.appId).toSet();
  final found = <MissingSourceInstallation>[];
  agentApps.forEach((agentId, installations) {
    for (final installation in installations) {
      if (knownIds.contains(installation.appId)) continue;
      found.add(MissingSourceInstallation(
        agentId: agentId,
        installation: installation,
        lifecycle: CapabilityLifecycle.sourceMissing(installation),
      ));
    }
  });
  return found;
}
