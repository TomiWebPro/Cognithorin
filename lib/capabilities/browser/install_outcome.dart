import '../../l10n/l10n.dart';
import '../../services/api_service/models.dart';

/// The truthful lifecycle effect of one install, read from the installation the
/// backend returned.
///
/// The capability API says install creates a disabled installation and enable is
/// a separate, explicit action. This backend instead inserts `is_enabled = 1`,
/// so a freshly installed capability is immediately part of the agent's live
/// world — without validation and without the user asking for it. That is a
/// backend gap the browser must report, not paper over with a message that
/// implies install leaves the capability disabled.
///
/// Nothing is derived beyond the response's `is_enabled`: if a backend were
/// fixed to honour install-not-enable, this observation goes quiet on its own.
/// No app id or per-app rule is involved.
class InstallOutcome {
  const InstallOutcome({required this.autoEnabled});

  /// True when the install response reports the capability as already enabled.
  final bool autoEnabled;

  /// Full, honest explanation, kept out of the short success line so a narrow
  /// snackbar stays readable and the backend gap is stated once, plainly.
  static String get autoEnableNotice => tr(
    "This backend enables a capability as part of install, so it is already part of this agent's live world. Normally install records intent only and leaves a capability disabled until it is enabled explicitly.",
  );

  /// The notice to render, or null when the install behaved as the capability
  /// API describes (no auto-enable gap to explain).
  String? get notice => autoEnabled ? autoEnableNotice : null;

  /// Read the outcome from the installation POST /agents/{id}/apps returned.
  factory InstallOutcome.fromRecord(AgentAppRecord record) =>
      InstallOutcome(autoEnabled: record.isEnabled);
}
