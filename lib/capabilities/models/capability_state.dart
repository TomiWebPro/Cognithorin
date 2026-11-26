/// Effective lifecycle state, installation, revision and snapshot models.
///
/// These are pure data holders. Derivation lives in `CapabilityAdapter` and the
/// network-loading/caching behaviour lives in `CapabilityRegistry`; keeping them
/// separate means state can be verified with synthetic fixtures alone.
library;

import 'capability_descriptor.dart';

/// Distinct lifecycle states from `CAPABILITY_PLUGIN_API.md`.
///
/// `enabled` and `disabled` are not terminal; uninstall returns a capability to
/// [available] for the agent. A state the host does not understand is kept as a
/// dedicated value rather than being coerced into `available`.
enum CapabilityState {
  available,
  installedDisabled,
  needsConfiguration,
  enabled,
  unavailable,
  updating,
  quarantined,
  error,
  unknown;

  /// Stable wire spelling used in descriptors/events.
  String get wireName {
    switch (this) {
      case CapabilityState.available:
        return 'available';
      case CapabilityState.installedDisabled:
        return 'installed_disabled';
      case CapabilityState.needsConfiguration:
        return 'needs_configuration';
      case CapabilityState.enabled:
        return 'enabled';
      case CapabilityState.unavailable:
        return 'unavailable';
      case CapabilityState.updating:
        return 'updating';
      case CapabilityState.quarantined:
        return 'quarantined';
      case CapabilityState.error:
        return 'error';
      case CapabilityState.unknown:
        return 'unknown';
    }
  }

  static CapabilityState fromWire(String raw) {
    switch (raw) {
      case 'available':
        return CapabilityState.available;
      case 'installed_disabled':
      case 'disabled':
        return CapabilityState.installedDisabled;
      case 'needs_configuration':
        return CapabilityState.needsConfiguration;
      case 'enabled':
        return CapabilityState.enabled;
      case 'unavailable':
        return CapabilityState.unavailable;
      case 'updating':
        return CapabilityState.updating;
      case 'quarantined':
        return CapabilityState.quarantined;
      case 'error':
        return CapabilityState.error;
      default:
        return CapabilityState.unknown;
    }
  }
}

/// Revision vector for a cached capability view.
///
/// v1 backends expose no revision fields, so [config], [world] and
/// [agentSettings] default to `0` meaning "unknown", never a fabricated value.
/// [descriptorFingerprint] is a stable local digest of the raw manifest.
class CapabilityRevision {
  final int config;
  final int world;
  final int agentSettings;
  final String descriptorFingerprint;

  const CapabilityRevision({
    this.config = 0,
    this.world = 0,
    this.agentSettings = 0,
    this.descriptorFingerprint = '',
  });

  CapabilityRevision copyWith({
    int? config,
    int? world,
    int? agentSettings,
    String? descriptorFingerprint,
  }) =>
      CapabilityRevision(
        config: config ?? this.config,
        world: world ?? this.world,
        agentSettings: agentSettings ?? this.agentSettings,
        descriptorFingerprint:
            descriptorFingerprint ?? this.descriptorFingerprint,
      );
}

/// One agent's installation of a capability, built from `AgentAppRecord`.
class CapabilityInstallation {
  final String appId;
  final String agentId;
  final bool isEnabled;
  final Map<String, dynamic> config;
  final String? rawConfigString;

  /// `null` when the v1 backend did not report one. Never defaulted to a
  /// fabricated number.
  final int? configRevision;
  final String? installedAt;
  final String? updatedAt;

  /// Secret field keys observed as present (non-empty) in the backend config.
  /// Only keys are kept — never values — so a renderer can show "set / not set"
  /// without the capability layer carrying a plaintext credential.
  ///
  /// Derived locally from the config the v1 backend actually returned, not a
  /// fabricated backend `is_set`: a v2 backend that withholds secret values
  /// must supply its own resolved signal before this is used as authority.
  final Set<String> setSecretKeys;

  /// Whether [setSecretKeys] is a trustworthy answer for the descriptor's
  /// declared secrets. `true` only after `CapabilityAdapter.redactSecrets`
  /// derived the set/unset signal from config the backend actually echoed;
  /// `false` when no schema could identify secrets (config withheld) or no
  /// redaction has run.
  ///
  /// A required secret is judged missing only when this is true. A backend
  /// that withholds values without supplying an `is_set` signal must never be
  /// guessed as unset — absence of evidence is not evidence of absence.
  final bool secretsResolved;

  const CapabilityInstallation({
    required this.appId,
    required this.agentId,
    this.isEnabled = false,
    this.config = const {},
    this.rawConfigString,
    this.configRevision,
    this.installedAt,
    this.updatedAt,
    this.setSecretKeys = const <String>{},
    this.secretsResolved = false,
  });
}

/// A descriptor paired with its per-agent effective state.
class CapabilityEntry {
  final CapabilityDescriptor descriptor;
  final CapabilityInstallation? installation;
  final CapabilityState state;

  /// Human-readable explanation of *why* the state applies, shown by the
  /// renderer so an inactive capability never silently disappears.
  final String reason;

  const CapabilityEntry({
    required this.descriptor,
    this.installation,
    this.state = CapabilityState.available,
    this.reason = '',
  });
}

/// A revision-aware, cached view of one agent's capability set.
class CapabilitySnapshot {
  final String agentId;
  final List<CapabilityEntry> entries;
  final CapabilityRevision revision;
  final DateTime fetchedAt;

  const CapabilitySnapshot({
    this.agentId = '',
    this.entries = const [],
    this.revision = const CapabilityRevision(),
    required this.fetchedAt,
  });

  CapabilityEntry? find(String appId) {
    for (final entry in entries) {
      if (entry.descriptor.plugin.id == appId) return entry;
    }
    return null;
  }
}
