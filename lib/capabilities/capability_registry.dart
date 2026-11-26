/// The host's single, revision-aware view of one agent's capabilities.
///
/// The registry loads the authoritative v1 endpoints through [CapabilitySource]
/// (`GET /apps/all` and `GET /agents/{id}/apps`), adapts every row with
/// [CapabilityAdapter], derives effective lifecycle states, and caches a
/// [CapabilitySnapshot] per agent. It is descriptor-driven: no app id appears
/// in this file and no backend state is invented.
///
/// v1 exposes no revision fields and no capability event stream. Snapshot
/// revision integers therefore stay at their documented "unknown" zero and the
/// string fingerprint is a *local* digest of the manifest/config data actually
/// observed. Cache invalidation is explicit ([invalidate]/[invalidateAll]) for
/// callers that learn of a change; no events are fabricated here.
library;

import '../../services/api_service/capability_service.dart';
import '../../services/api_service/models.dart';
import 'models/capability_adapter.dart';
import 'models/capability_descriptor.dart';
import 'models/capability_state.dart';

class CapabilityRegistry {
  final CapabilitySource _source;
  final Map<String, CapabilitySnapshot> _snapshots =
      <String, CapabilitySnapshot>{};

  /// Loads already in progress, keyed by agent id. The shared registry is the
  /// single capability view for every UI area; two areas asking for the same
  /// agent before the first load finishes must join one authoritative fetch
  /// instead of issuing two and briefly observing two different snapshots.
  final Map<String, Future<CapabilitySnapshot>> _inFlight =
      <String, Future<CapabilitySnapshot>>{};

  CapabilityRegistry(this._source);

  /// Whether a snapshot for [agentId] is currently cached.
  bool isCached(String agentId) => _snapshots.containsKey(agentId);

  /// Agent ids with a cached snapshot. Unmodifiable so callers cannot mutate
  /// the registry's cache through this view.
  Set<String> get cachedAgentIds => Set<String>.unmodifiable(_snapshots.keys);

  /// The cached snapshot for [agentId], or `null` when it has not been loaded.
  /// Never performs network I/O.
  CapabilitySnapshot? snapshot(String agentId) => _snapshots[agentId];

  /// Fetch the authoritative catalog and installations and rebuild the
  /// snapshot for [agentId]. If the observed data produces the same revision
  /// as the cached snapshot, the cached instance is returned unchanged so its
  /// identity and `fetchedAt` stay stable.
  Future<CapabilitySnapshot> load(String agentId) async {
    final catalogFuture = _source.loadCatalog();
    final installsFuture = _source.loadInstallations(agentId);
    final catalog = await catalogFuture;
    final installs = await installsFuture;
    return _publish(agentId, catalog, installs);
  }

  /// Convenience accessor: return the cached snapshot or load it on first use.
  /// Pass [refresh] to force an authoritative refetch.
  ///
  /// Concurrent callers for the same agent join a single in-flight [load], so
  /// the shared registry remains one capability view and the backend is not
  /// fetched twice. A failed load clears its in-flight marker, letting a later
  /// caller retry instead of re-joining a failed future forever.
  Future<CapabilitySnapshot> getSnapshot(String agentId,
      {bool refresh = false}) {
    if (!refresh) {
      final cached = _snapshots[agentId];
      if (cached != null) return Future<CapabilitySnapshot>.value(cached);
    }
    final pending = _inFlight[agentId];
    if (pending != null) return pending;

    final future = load(agentId);
    _inFlight[agentId] = future;
    future.whenComplete(() {
      // Only clear our own marker: never remove a newer load someone else
      // started after this one settled.
      if (identical(_inFlight[agentId], future)) {
        _inFlight.remove(agentId);
      }
    }).ignore();
    return future;
  }

  /// Drop the cached snapshot for one agent. The next [load]/[getSnapshot]
  /// fetches authoritative data again.
  void invalidate(String agentId) => _snapshots.remove(agentId);

  /// Drop all cached snapshots.
  void invalidateAll() => _snapshots.clear();

  /// One entry from the cached snapshot, if present.
  CapabilityEntry? entry(String agentId, String appId) =>
      _snapshots[agentId]?.find(appId);

  /// Cached entries already in [state]. Useful to render a single state pane
  /// without re-deriving logic in a screen.
  List<CapabilityEntry> entriesOfState(String agentId, CapabilityState state) =>
      _snapshots[agentId]?.entries.where((e) => e.state == state).toList() ??
      <CapabilityEntry>[];

  CapabilitySnapshot _publish(
    String agentId,
    List<AppRecord> catalog,
    List<AgentAppRecord> installs,
  ) {
    final descriptors = _descriptors(catalog);
    final installations = _installations(agentId, installs);
    final revision = _revision(descriptors, installations);

    final cached = _snapshots[agentId];
    if (cached != null &&
        cached.agentId == agentId &&
        cached.revision.descriptorFingerprint ==
            revision.descriptorFingerprint) {
      return cached;
    }

    final snapshot = CapabilitySnapshot(
      agentId: agentId,
      entries: List<CapabilityEntry>.unmodifiable(
          _entries(descriptors, installations)),
      revision: revision,
      fetchedAt: DateTime.now(),
    );
    _snapshots[agentId] = snapshot;
    return snapshot;
  }

  /// Catalog rows keyed by plugin id. The first occurrence wins so a malformed
  /// catalog with duplicate ids cannot produce two entries for one capability.
  Map<String, CapabilityDescriptor> _descriptors(List<AppRecord> catalog) {
    final out = <String, CapabilityDescriptor>{};
    for (final record in catalog) {
      final descriptor = CapabilityAdapter.adaptAppRecord(record);
      final id = descriptor.plugin.id.isNotEmpty
          ? descriptor.plugin.id
          : record.appId;
      out.putIfAbsent(id, () => descriptor);
    }
    return out;
  }

  /// Installations keyed by app id, adapted defensively from `AgentAppRecord`.
  ///
  /// The route (`GET /agents/{agentId}/apps`) scopes the read to [agentId], but
  /// the v1 backend does not validate its rows and echoes each row's own
  /// `agent_id`. A row that names a *different, non-empty* agent is another
  /// owner's installation: publishing it would leak that owner's config — and
  /// any credential a descriptor cannot name — into this agent's world. Drop
  /// it instead. A row with no `agent_id` is kept, because the route itself
  /// already scoped the read and some hosts omit the column; dropping those
  /// would silently hide legitimate installations.
  Map<String, CapabilityInstallation> _installations(
    String agentId,
    List<AgentAppRecord> installs,
  ) {
    final out = <String, CapabilityInstallation>{};
    for (final record in installs) {
      final installation = CapabilityAdapter.adaptAgentAppRecord(record);
      if (installation.agentId.isNotEmpty && installation.agentId != agentId) {
        continue;
      }
      out.putIfAbsent(installation.appId, () => installation);
    }
    return out;
  }

  /// Combine descriptors and installations into one entry per capability.
  /// An installation whose source vanished from the catalog is still surfaced
  /// as `unavailable` — "no silent capability loss" — with its config intact.
  List<CapabilityEntry> _entries(
    Map<String, CapabilityDescriptor> descriptors,
    Map<String, CapabilityInstallation> installations,
  ) {
    final out = <CapabilityEntry>[];

    for (final id in descriptors.keys.toList()..sort()) {
      final descriptor = descriptors[id]!;
      final installation = installations[id];
      // Published entries must never carry a secret value. The v1 backend
      // echoes the whole config JSON, so strip descriptor-declared secrets
      // while leaving the raw installation intact for revision detection.
      // When the manifest is malformed or absent, the adapter rebuilt the
      // descriptor from AppRecord columns alone: there is no manifest schema to
      // tell a credential from an ordinary setting, so withhold the whole
      // config rather than publish a value the host cannot even name as secret.
      // A readable manifest that simply declares no fields keeps its config —
      // that is a legitimate zero-setting capability, not a lost source.
      final unreadableManifest =
          CapabilityAdapter.decodeObject(descriptor.rawManifestSource).isEmpty;
      final safeInstallation = installation == null
          ? null
          : unreadableManifest
              ? CapabilityAdapter.withholdConfig(installation)
              : CapabilityAdapter.redactSecrets(installation, descriptor);
      final derived = CapabilityAdapter.deriveState(
        descriptor: descriptor,
        installation: safeInstallation,
      );
      out.add(CapabilityEntry(
        descriptor: descriptor,
        installation: safeInstallation,
        state: derived.state,
        reason: unreadableManifest && installation != null
            ? '${derived.reason} Stored settings are withheld because the '
                'manifest could not be read to identify secret fields.'
            : derived.reason,
      ));
    }

    for (final id in installations.keys.toList()..sort()) {
      if (descriptors.containsKey(id)) continue;
      final installation = installations[id]!;
      final descriptor = CapabilityDescriptor(
        schemaVersion: 1,
        isAvailable: false,
        plugin: PluginIdentity(id: id, name: id),
      );
      out.add(CapabilityEntry(
        descriptor: descriptor,
        // No source means no descriptor to identify which stored keys are
        // secrets. The v1 backend echoes the whole config JSON, so publish
        // the installation without its config rather than leak a credential
        // the host cannot name. The raw installation still feeds _revision.
        installation: CapabilityAdapter.withholdConfig(installation),
        state: CapabilityState.unavailable,
        reason: 'Installed capability "$id" is not present in the catalog. '
            'Its installation and history are preserved, but it cannot be '
            'enabled and its stored settings cannot be inspected without the '
            'source.',
      ));
    }

    return out;
  }

  /// Local change-detection digest over exactly the data observed from the
  /// backend. The integer revisions remain zero because v1 does not send them;
  /// a later host can populate them without changing the snapshot shape.
  CapabilityRevision _revision(
    Map<String, CapabilityDescriptor> descriptors,
    Map<String, CapabilityInstallation> installations,
  ) {
    final parts = <String>[];
    for (final id in descriptors.keys.toList()..sort()) {
      final descriptor = descriptors[id]!;
      final installation = installations[id];
      parts.add([
        id,
        // Prefer the effective fingerprint so authoritative top-level record
        // changes (e.g. a global disable) invalidate the cache too. Descriptors
        // built directly without one fall back to the raw manifest digest.
        descriptor.effectiveFingerprint.isNotEmpty
            ? descriptor.effectiveFingerprint
            : descriptor.rawManifestFingerprint,
        installation?.isEnabled.toString() ?? 'uninstalled',
        installation?.rawConfigString ?? '',
        installation?.configRevision?.toString() ?? '',
      ].join('|'));
    }
    for (final id in installations.keys.toList()..sort()) {
      if (descriptors.containsKey(id)) continue;
      final installation = installations[id]!;
      parts.add([
        id,
        'missing-source',
        installation.isEnabled.toString(),
        installation.rawConfigString ?? '',
        installation.configRevision?.toString() ?? '',
      ].join('|'));
    }
    return CapabilityRevision(
      descriptorFingerprint:
          parts.isEmpty ? '' : CapabilityAdapter.fingerprint(parts.join('\n')),
    );
  }
}

/// The single, process-wide entry point for UI areas that consume capabilities.
///
/// Handing out one registry prevents two screens from keeping two competing
/// caches of the same authoritative backend state. Installing a source
/// ([configure]) always replaces the registry, so a session or owner change
/// cannot leave a previous user's snapshot cached. A source is never invented:
/// [registry] throws until a caller supplies one.
class CapabilityRegistryProvider {
  CapabilityRegistryProvider._();

  static final CapabilityRegistryProvider instance =
      CapabilityRegistryProvider._();

  CapabilitySource? _source;
  CapabilityRegistry? _registry;

  /// Whether a source has been installed. Does not create a registry or do I/O.
  bool get isConfigured => _source != null;

  /// Install or replace the authoritative source (for example after login or
  /// a session change). Every cached snapshot is discarded with the old
  /// registry; no backend state is fabricated to fill the gap.
  void configure(CapabilitySource source) {
    _source = source;
    _registry = null;
  }

  /// The shared registry. Throws a [StateError] before [configure] so a caller
  /// cannot accidentally work against a source it never supplied.
  CapabilityRegistry get registry {
    final source = _source;
    if (source == null) {
      throw StateError(
        'CapabilityRegistryProvider.configure(source) must be called before '
        'the shared registry is accessed.',
      );
    }
    return _registry ??= CapabilityRegistry(source);
  }

  /// Whether a snapshot for [agentId] is cached in the shared registry.
  /// Never performs network I/O or creates a registry.
  bool isCached(String agentId) => _registry?.isCached(agentId) ?? false;

  /// Drop all cached snapshots while keeping the configured source.
  void invalidateAll() => _registry?.invalidateAll();

  /// Forget the source and every cached snapshot (for example on logout).
  void clear() {
    _source = null;
    _registry = null;
  }
}
