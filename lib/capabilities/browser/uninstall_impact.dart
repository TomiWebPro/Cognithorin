import '../../l10n/l10n.dart';
import '../../services/api_service/models.dart';

/// The truthful, backend-observable impact of uninstalling one installation.
///
/// The capability API asks for a retention choice (keep or close tabs, delete
/// or export configuration). The backend today exposes no such choice: the
/// uninstall route accepts no retention parameter and removes the installation
/// (and its stored config) outright. This model reports only what can be read
/// now — open tabs belonging to the app and whether a config is stored — so the
/// UI can explain the impact instead of inventing options the backend lacks.
class UninstallImpact {
  const UninstallImpact({
    required this.tabCount,
    required this.hasConfiguration,
    required this.tabsRead,
  });

  /// Number of open tabs whose `app_id` matches the uninstalled app.
  final int tabCount;

  /// Whether the installation carries a stored config object.
  final bool hasConfiguration;

  /// False when the tab list could not be read. The summary then avoids
  /// claiming a definite count — an unknown count is not zero.
  final bool tabsRead;

  bool get hasOpenTabs => tabsRead && tabCount > 0;

  /// One honest sentence describing what is known before uninstalling.
  String get summary {
    final tabs = !tabsRead
        ? tr('Open tabs could not be checked')
        : tabCount == 0
            ? tr('No open tabs for this app')
            : tabCount == 1
                ? tr('1 open tab for this app')
                : tr('{0} open tabs for this app', [tabCount]);
    final config = hasConfiguration
        ? tr('the stored configuration will be removed')
        : tr('no configuration is stored for this installation');
    return '$tabs; $config.';
  }

  /// The backend offers no retention choice; say so rather than rendering a
  /// "keep tabs" or "export config" button that could never succeed.
  static String get retentionNotice =>
      tr('This backend offers no retention choice: open tabs and configuration cannot be kept or exported through uninstall. History remains.');
}

/// Derive [UninstallImpact] from the installation and the agent's typed tab
/// list. [tabs] being null means `GET /agents/{id}/tabs` failed, so the UI must
/// report an unknown count rather than a misleading zero.
UninstallImpact describeUninstallImpact(
  String appId,
  AgentAppRecord installation, {
  Iterable<TabRecord>? tabs,
}) {
  final count = tabs == null
      ? 0
      : tabs.where((tab) => tab.appId == appId).length;
  return UninstallImpact(
    tabCount: count,
    hasConfiguration:
        installation.config != null && installation.config!.isNotEmpty,
    tabsRead: tabs != null,
  );
}
