import 'capability_lifecycle.dart';

/// A truthful, read-only observation about whether an installation's settings
/// are currently in effect.
///
/// The capability plugin API asks each field to declare when it applies
/// (`immediate`, `next_turn`, `restart`, `enable`). This backend reports none of
/// that: the only thing it exposes that bears on applicability is the
/// installation's `is_enabled` flag. Deriving a per-field apply verdict would
/// invent semantics, so the browser states only what is observable — a stored
/// configuration for a disabled installation is editable but not in effect —
/// and records the missing per-field metadata as a gap.
///
/// Reuses [CapabilityLifecycle] as the single source of truth so the Configure
/// dialog cannot disagree with the state badge on the same row, including
/// whether enabling is even possible. No app id or per-app rule is involved.
class SettingsApplyState {
  const SettingsApplyState({
    required this.inactive,
    required this.reason,
    this.canEnable = false,
    this.unavailableWhileEnabled = false,
  });

  /// The default for a pre-install configuration dialog: nothing is stored for
  /// an installation yet, so there is no inactive state to explain.
  static const SettingsApplyState active =
      SettingsApplyState(inactive: false, reason: '');

  /// True when the installation exists but is not enabled, so its stored
  /// settings are kept and editable but do not apply to the agent's world.
  final bool inactive;

  /// The lifecycle's own explanation, reused so a disabled control or an
  /// inactive setting always has the same, truthful reason.
  final String reason;

  /// Whether the lifecycle actually offers enable. The notice must never tell
  /// the user to enable a capability the browser has already withheld that
  /// action for.
  final bool canEnable;

  /// True when the installation still carries `is_enabled = true` although the
  /// lifecycle reports the capability as unavailable and it cannot run. Such a
  /// row is returned by the backend's enabled list, so keying the notice only
  /// off `is_enabled` would present its settings as active when they are not.
  /// This is a truthful read of two backend facts (the registry flag and the
  /// stored flag), not a new lifecycle state.
  final bool unavailableWhileEnabled;

  /// Short label for a capability that can still be enabled.
  static const String inactiveNotice =
      'Installed but disabled — these settings are stored and editable, but '
      'do not apply while the capability is disabled. Enable it to put them '
      'into effect.';

  /// Short label for an inactive capability that cannot be enabled here. The
  /// explanation names the real cause instead of suggesting a dead action.
  static const String cannotEnableNotice =
      'Installed but disabled — these settings are stored and editable, but '
      'do not apply. This capability cannot be enabled in its current state, '
      'so they will not take effect.';

  /// Short label for a capability the backend still flags as enabled although
  /// it is unavailable. It appears in the enabled list but cannot execute, so
  /// its settings must not be presented as active. No enable action is
  /// suggested — the lifecycle withholds one in this state.
  static const String unavailableNotice =
      'Enabled but unavailable — these settings are stored and editable, but '
      'do not apply: this capability cannot run in its current state.';

  /// The backend gap, kept out of the short label so a narrow dialog stays
  /// readable and carried in a tooltip instead.
  static const String applyTimingGap =
      'This backend does not declare per-field apply timing (immediate, next '
      'turn, restart); it only reports whether the capability is enabled.';

  /// The label to render, matching what the lifecycle really allows.
  String get notice => unavailableWhileEnabled
      ? unavailableNotice
      : canEnable
          ? inactiveNotice
          : cannotEnableNotice;
}

/// Derive [SettingsApplyState] from the lifecycle the browser already resolved
/// for this (app, agent) pair. Pure and schema-driven: no stored value is read
/// or echoed, and no capability is special-cased.
SettingsApplyState inspectSettingsApplyState(CapabilityLifecycle lifecycle) {
  // An unavailable capability can still carry a stale enabled flag. It shows up
  // in the backend's enabled list and its Configure button is still offered, so
  // say plainly that the settings are kept but do not apply. This reads only
  // lifecycle facts already derived from the registry flag and stored flag; no
  // app id or invented backend state is involved.
  final unavailableWhileEnabled = lifecycle.installed &&
      lifecycle.enabled &&
      lifecycle.state == CapabilityLifecycleState.unavailable;
  final inactive =
      lifecycle.installed && (!lifecycle.enabled || unavailableWhileEnabled);
  return SettingsApplyState(
    inactive: inactive,
    unavailableWhileEnabled: unavailableWhileEnabled,
    reason: inactive ? lifecycle.reason : '',
    canEnable: inactive ? lifecycle.canEnable : false,
  );
}
