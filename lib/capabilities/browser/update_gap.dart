import '../../services/api_service/models.dart';

/// The truthful absence of the capability API's `updating` state.
///
/// The contract calls for a visible `updating` state and a reconcile flow that
/// migrates stored settings against a changed manifest. This backend overwrites
/// registry metadata when a manifest changes, stores no per-installation
/// descriptor revision, and performs no migration or revalidation of settings
/// or tabs. Deriving an `updating` state would invent semantics the backend
/// does not have, so the browser renders this observation instead: it reports
/// only the installations that already carry stored settings (which a manifest
/// change would leave unreconciled) and explains why no update/reconcile
/// control is offered.
///
/// Pure and schema-driven: it reads installation records the Apps tab already
/// holds and never names an app id or echoes a stored value.
class UpdateGap {
  const UpdateGap({required this.installationsWithConfig});

  /// Number of installations with a non-empty stored configuration.
  final int installationsWithConfig;

  bool get hasStoredSettings => installationsWithConfig > 0;

  /// Short label for the browser's one explainable row.
  static const String label = 'Updates are not reconciled';

  /// Full explanation. It states the backend gap instead of rendering a dead
  /// "Update"/"Reconcile" action that cannot succeed.
  static const String explanation =
      'This backend overwrites app metadata when a manifest changes and does '
      'not migrate stored settings, archive tabs, or revalidate enablement. '
      'A capability cannot be reconciled here, so no Update or Reconcile '
      'control is shown.';

  /// State-aware summary derived only from installation records. Counts rows;
  /// never prints stored values. An unknown/empty config is not guessed at.
  String get summary {
    if (installationsWithConfig == 0) {
      return 'No stored settings are in scope for these installations.';
    }
    return installationsWithConfig == 1
        ? '1 installed capability has stored settings a manifest change would '
            'leave unreconciled.'
        : '$installationsWithConfig installed capabilities have stored settings '
            'a manifest change would leave unreconciled.';
  }
}

/// Derive [UpdateGap] from the per-agent installation rows already loaded by
/// the Apps tab. No app-specific identifiers or rules are involved.
UpdateGap inspectUpdateGap(Iterable<AgentAppRecord> installations) => UpdateGap(
      installationsWithConfig: installations
          .where((a) => a.config != null && a.config!.isNotEmpty)
          .length,
    );
