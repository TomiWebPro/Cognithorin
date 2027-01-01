import '../../l10n/l10n.dart';
import 'capability_lifecycle.dart';

/// The truthful lifecycle consequence of the registry-level `is_available`
/// flag toggled in the app edit form.
///
/// That flag is not cosmetic: clearing it moves every installation of the
/// capability into [CapabilityLifecycleState.unavailable] for every agent.
/// The browser keeps those installations and their settings inspectable and
/// withholds enable (see [CapabilityLifecycle]). This backend also does not
/// archive open tabs when a capability stops running, so the shared caveat is
/// reused verbatim — the editor must never give a different account of the
/// state than the lifecycle badge the user sees in the browser.
///
/// Schema-driven: the consequence is the same for every capability, so no app
/// id or per-app rule is involved.
class AvailabilityImpact {
  const AvailabilityImpact({required this.available});

  /// The switch's current value.
  final bool available;

  /// What clearing the flag does. Shown while the flag is on so the consequence
  /// is visible before the user acts — a capability must not silently vanish
  /// from every agent's world.
  static String get withdrawNotice => tr(
    'Turning this off makes the capability unavailable for every agent. Installations, their settings and history remain inspectable, but the capability cannot be enabled and stored settings stop applying.',
  );

  /// What restoring the flag does. Enable stays a separate, explicit action in
  /// the browser; restoring availability never silently enables an app.
  static String get restoreNotice => tr(
    'Turning this on makes the capability installable again. Installations recorded while it was unavailable remain; enabling is still a separate action.',
  );

  /// The backend gap, kept in a tooltip so the short notice stays readable in
  /// a narrow edit form.
  static String get backendGap => CapabilityLifecycle.disabledTabsNotice;

  /// The notice matching the switch's current value.
  String get notice => available ? withdrawNotice : restoreNotice;
}
