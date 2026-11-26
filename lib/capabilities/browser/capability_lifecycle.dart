import '../../services/api_service/models.dart';

/// The essential lifecycle states the current backend can report honestly.
///
/// The capability API also calls for `needs_configuration`, `updating` and an
/// uninstall-with-retention flow, but the backend today auto-enables on
/// install, has no config validation or revisions, and does not archive tabs on
/// disable. Deriving those states here would invent backend semantics, so they
/// are deliberately absent and recorded as gaps instead.
enum CapabilityLifecycleState {
  /// In the catalog, not installed for this agent.
  available,

  /// Installed but explicitly disabled; absent from the agent's context.
  installedDisabled,

  /// Installed and enabled; part of the agent's live world.
  enabled,

  /// Registry flag is false. An existing installation/history is retained but
  /// the capability must not be enabled.
  unavailable,
}

/// A read-only, per-agent view of one capability's lifecycle.
///
/// Every field is derived from data the backend already returns: the registry's
/// `is_available` flag, the presence of an installation, and `is_enabled`. No
/// app-specific identifiers or rules are involved — adding a capability needs
/// no change here.
class CapabilityLifecycle {
  const CapabilityLifecycle({
    required this.state,
    required this.label,
    required this.reason,
    required this.installed,
    required this.enabled,
    required this.available,
    required this.canInstall,
    required this.canEnable,
    required this.canDisable,
    required this.canConfigure,
    required this.canUninstall,
    required this.settingsInspectable,
  });

  final CapabilityLifecycleState state;

  /// Short, stable label shown in the lifecycle badge.
  final String label;

  /// Human-readable explanation of the state. When an action is withheld this
  /// explains why, so a disabled control is never a mystery to the user.
  final String reason;

  final bool installed;
  final bool enabled;
  final bool available;

  final bool canInstall;
  final bool canEnable;
  final bool canDisable;
  final bool canConfigure;
  final bool canUninstall;
  final bool settingsInspectable;

  /// The enable/disable switch is one control; either side may still be legal.
  bool get canToggle => canEnable || canDisable;

  /// Truth about this backend's disable semantics. The capability API asks for
  /// open tabs to be archived and excluded from the rebuilt context on disable,
  /// but the current backend only removes the app's tool surface: existing tabs
  /// stay in context. Saying the disabled app is simply "absent from the
  /// context" would hide that gap, so the [CapabilityLifecycleState.installedDisabled]
  /// explanation carries this honest caveat instead.
  static const String disabledTabsNotice =
      'This backend does not archive open tabs on disable, so existing tabs '
      'can remain in the agent\'s rebuilt context.';

  /// A capability whose registry record has disappeared (for example after an
  /// app was unregistered while its installations remained). This is the same
  /// [CapabilityLifecycleState.unavailable] state as a registry row flagged
  /// unavailable, with a reason that names the real cause.
  ///
  /// Everything here is derived from data the backend already returns — the
  /// installation row and the registry's lack of a matching record. No app id
  /// or other capability-specific rule is involved.
  factory CapabilityLifecycle.sourceMissing(AgentAppRecord installation) {
    final enabled = installation.isEnabled;
    return CapabilityLifecycle(
      state: CapabilityLifecycleState.unavailable,
      label: 'Unavailable',
      reason: 'Capability source is missing from the registry. Its installation '
          'and history remain, but it cannot be enabled or configured. Stored '
          'settings cannot be inspected without the source.',
      installed: true,
      enabled: enabled,
      available: false,
      canInstall: false,
      // No source exists to execute, so enable would create a dead world.
      canEnable: false,
      // A corrective disable still works: the backend's disable route only
      // needs the installation id. Clearing a stale enabled flag is honest.
      canDisable: enabled,
      // There is no manifest to render fields from; Configure would be a dead
      // action, so it is withheld and explained instead.
      canConfigure: false,
      // Uninstall only needs the installation id and remains the user's way
      // to clean up a capability that can no longer run.
      canUninstall: true,
      settingsInspectable: false,
    );
  }
}

/// Resolve [app] and its optional [installation] into a truthful lifecycle.
CapabilityLifecycle resolveCapabilityLifecycle(
  AppRecord app,
  AgentAppRecord? installation,
) {
  final installed = installation != null;
  final enabled = installed && installation.isEnabled;
  final available = app.isAvailable;

  if (!available) {
    return CapabilityLifecycle(
      state: CapabilityLifecycleState.unavailable,
      label: 'Unavailable',
      reason: installed
          ? "App is unavailable in the registry. Its installation and history "
                "remain, but it cannot be enabled."
          : "App is unavailable in the registry and cannot be installed.",
      installed: installed,
      enabled: enabled,
      available: false,
      canInstall: false,
      // The backend's /enable route does not check availability, so offering
      // enable here would create an enabled-but-unavailable world. Disabling
      // an already-enabled row stays legal as a corrective action.
      canEnable: false,
      canDisable: enabled,
      // Settings and history remain inspectable even while unavailable.
      canConfigure: installed,
      canUninstall: installed,
      settingsInspectable: installed,
    );
  }

  if (!installed) {
    return const CapabilityLifecycle(
      state: CapabilityLifecycleState.available,
      label: 'Available',
      reason: "In the catalog, not installed for this agent.",
      installed: false,
      enabled: false,
      available: true,
      canInstall: true,
      canEnable: false,
      canDisable: false,
      canConfigure: false,
      canUninstall: false,
      settingsInspectable: false,
    );
  }

  if (enabled) {
    return const CapabilityLifecycle(
      state: CapabilityLifecycleState.enabled,
      label: 'Enabled',
      reason: "Part of this agent's live world; settings apply.",
      installed: true,
      enabled: true,
      available: true,
      canInstall: false,
      canEnable: false,
      canDisable: true,
      canConfigure: true,
      canUninstall: true,
      settingsInspectable: true,
    );
  }

  return const CapabilityLifecycle(
    state: CapabilityLifecycleState.installedDisabled,
    label: 'Installed, disabled',
    reason: 'Installed but disabled — its tool surface is inactive. '
        '${CapabilityLifecycle.disabledTabsNotice} Settings stay inspectable.',
    installed: true,
    enabled: false,
    available: true,
    canInstall: false,
    canEnable: true,
    canDisable: false,
    canConfigure: true,
    canUninstall: true,
    settingsInspectable: true,
  );
}
