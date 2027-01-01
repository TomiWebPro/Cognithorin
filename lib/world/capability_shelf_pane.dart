import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../reuseable_widgets/empty_state.dart';
import '../services/api_service/models.dart';
import '../theme/theme.dart';

/// The effective state of one catalog capability for the selected agent.
///
/// Only the states the backend can actually back are represented. The richer
/// descriptor lifecycle (`needs_configuration`, `updating`, `quarantined`) and
/// revisions need an API the backend does not expose yet, so they are named as
/// unavailable in [_ShelfLimits] instead of being invented here.
enum CapabilityShelfState {
  enabled('Enabled'),
  disabled('Disabled'),
  available('Available'),
  unavailable('Unavailable'),
  sourceMissing('Source missing');

  const CapabilityShelfState(this.label);
  final String label;
}

/// One row of the shelf: a backend catalog capability (or an installed app whose
/// catalog record vanished) annotated with its state for this agent.
class CapabilityShelfEntry {
  final String appId;
  final String label;
  final CapabilityShelfState state;
  final String version;

  const CapabilityShelfEntry({
    required this.appId,
    required this.label,
    required this.state,
    this.version = '',
  });
}

/// A stable, read-only "Capability Shelf" for the Agent World.
///
/// The installed-capabilities pane answers "what is installed for this agent?";
/// this shelf answers the complementary vision question — "what capabilities
/// exist, and why is each one present, absent or disabled for this agent?".
/// It renders the **whole** catalog from `GET /apps/all` (`AppService.getApps`,
/// `all: true`) annotated with this agent's installation rows from
/// `GET /agents/{agent_id}/apps` (`AppService.getAgentApps`), so an available
/// capability does not silently disappear and a capability whose source
/// vanished is still visible as [CapabilityShelfState.sourceMissing].
///
/// Both snapshots are the same ones the installed-capabilities pane already
/// loads: no endpoint, service or URI is added here, and the shelf never
/// fabricates an installation, an enabled flag or a lifecycle event. State is
/// derived only from backend fields (`is_enabled`, `is_available`, presence in
/// the catalog). When either snapshot is loading or failed the shelf says so
/// plainly and points at the pane that owns the retry, rather than duplicating
/// a second error/retry control for the same call.
///
/// There are no controls: no install, enable, disable, configure or uninstall
/// action, and nothing is pinned. State chips report facts; they are not
/// toggles. No app-specific id or `if (appId == ...)` branch exists here — every
/// entry is resolved from descriptor-shaped fields the same way.
class CapabilityShelfPane extends StatelessWidget {
  final List<AppRecord> catalogApps;
  final bool catalogLoading;
  final String? catalogError;
  final List<AgentAppRecord> installedApps;
  final bool installedLoading;
  final String? installedError;

  const CapabilityShelfPane({
    super.key,
    required this.catalogApps,
    required this.catalogLoading,
    required this.catalogError,
    required this.installedApps,
    required this.installedLoading,
    required this.installedError,
  });

  /// Resolve one capability's state purely from backend facts. Kept static and
  /// free of app ids so tests can pin the full state matrix directly.
  static CapabilityShelfState stateFor({
    required bool installed,
    required bool enabled,
    required bool catalogAvailable,
  }) {
    if (installed) {
      return enabled
          ? CapabilityShelfState.enabled
          : CapabilityShelfState.disabled;
    }
    return catalogAvailable
        ? CapabilityShelfState.available
        : CapabilityShelfState.unavailable;
  }

  /// Compose the shelf from the two snapshots. Catalog apps keep their own
  /// metadata; installed apps with no catalog row are appended as
  /// [CapabilityShelfState.sourceMissing] so nothing silently disappears.
  /// Ordering is a stable sort by app id (the backend exposes no shelf `order`),
  /// giving predictable navigation as capabilities are added or removed.
  static List<CapabilityShelfEntry> buildEntries({
    required List<AppRecord> catalogApps,
    required List<AgentAppRecord> installedApps,
  }) {
    final installedById = <String, AgentAppRecord>{};
    for (final app in installedApps) {
      installedById[app.appId] = app;
    }

    final catalogIds = <String>{};
    final entries = <CapabilityShelfEntry>[];
    for (final app in catalogApps) {
      catalogIds.add(app.appId);
      final installation = installedById[app.appId];
      entries.add(
        CapabilityShelfEntry(
          appId: app.appId,
          label: app.name.trim().isEmpty ? app.appId : app.name,
          state: stateFor(
            installed: installation != null,
            enabled: installation?.isEnabled ?? false,
            catalogAvailable: app.isAvailable,
          ),
          version: app.version,
        ),
      );
    }
    for (final app in installedApps) {
      if (catalogIds.contains(app.appId)) continue;
      entries.add(
        CapabilityShelfEntry(
          appId: app.appId,
          label: app.appId,
          state: CapabilityShelfState.sourceMissing,
        ),
      );
    }

    entries.sort((a, b) {
      final byLower = a.appId.toLowerCase().compareTo(b.appId.toLowerCase());
      return byLower != 0 ? byLower : a.appId.compareTo(b.appId);
    });
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ready = !catalogLoading &&
        catalogError == null &&
        !installedLoading &&
        installedError == null;
    final entries = ready
        ? buildEntries(catalogApps: catalogApps, installedApps: installedApps)
        : <CapabilityShelfEntry>[];

    return Semantics(
      container: true,
      label: tr('Capability shelf pane, read only'),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.dashboard_customize,
                      size: 20, color: theme.colorScheme.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Capability Shelf'),
                            style: theme.textTheme.titleSmall),
                        Text(
                          tr('Every catalog capability and why it is present or absent'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              if (!ready)
                const _SnapshotsUnavailable()
              else if (entries.isEmpty)
                EmptyState(
                  title: tr('No capabilities'),
                  message: tr('The backend catalog has no app entries.'),
                  icon: Icons.apps_outlined,
                )
              else ...[
                _ShelfSummary(entries: entries),
                const SizedBox(height: AppSpacing.xs),
                ...entries.map(_ShelfRow.new),
                const SizedBox(height: AppSpacing.sm),
                const _ShelfLimits(),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A plain, honest notice. The two snapshots are owned and retried by the
/// installed-capabilities pane; duplicating its error/retry controls here would
/// give two buttons for the same call. Missing snapshots are stated, not faked.
class _SnapshotsUnavailable extends StatelessWidget {
  const _SnapshotsUnavailable();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: tr('Capability shelf unavailable: the catalog or installation snapshot is loading or failed. The Installed Capabilities pane shows its status and retry.'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.block_outlined,
              size: 16, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              tr('Capability shelf unavailable — the Installed Capabilities pane shows the snapshot status and retry.'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Counts derived only from the entries composed out of backend rows. It
/// describes exactly the list rendered below, never a locally invented state.
class _ShelfSummary extends StatelessWidget {
  final List<CapabilityShelfEntry> entries;

  const _ShelfSummary({required this.entries});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    int count(CapabilityShelfState state) =>
        entries.where((entry) => entry.state == state).length;

    final chips = <String>[
      tr('Enabled apps: {0}', [count(CapabilityShelfState.enabled)]),
      tr('Disabled apps: {0}', [count(CapabilityShelfState.disabled)]),
      tr('Available apps: {0}', [count(CapabilityShelfState.available)]),
      tr('Unavailable apps: {0}', [count(CapabilityShelfState.unavailable)]),
      tr('Source missing: {0}', [count(CapabilityShelfState.sourceMissing)]),
    ];
    return Semantics(
      container: true,
      label: tr('Capability shelf summary. {0}', [chips.join(', ')]),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        children: chips
            .map((chip) => Chip(
                  label: Text(chip, style: theme.textTheme.labelSmall),
                ))
            .toList(),
      ),
    );
  }
}

/// One read-only shelf row. The state chip is a fact label, not a toggle.
class _ShelfRow extends StatelessWidget {
  final CapabilityShelfEntry entry;

  const _ShelfRow(this.entry);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    IconData icon;
    switch (entry.state) {
      case CapabilityShelfState.enabled:
      case CapabilityShelfState.disabled:
        icon = Icons.extension;
      case CapabilityShelfState.available:
        icon = Icons.extension_outlined;
      case CapabilityShelfState.unavailable:
      case CapabilityShelfState.sourceMissing:
        icon = Icons.block_outlined;
    }
    return Semantics(
      container: true,
      label: tr('Capability {0}, app id {1}, {2}, read only', [entry.label, entry.appId, tr(entry.state.label)]),
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: ExcludeSemantics(
          child: Icon(icon, size: 18, color: theme.colorScheme.primary),
        ),
        title: Text(entry.label, style: theme.textTheme.bodyMedium),
        subtitle: Text(
          entry.version.trim().isEmpty
              ? tr('App: {0}', [entry.appId])
              : tr('App: {0}  ·  Version: {1}', [entry.appId, entry.version]),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        trailing: ExcludeSemantics(
          child: Chip(
            label: Text(tr(entry.state.label), style: theme.textTheme.labelSmall),
          ),
        ),
      ),
    );
  }
}

/// Descriptor states and revisions the vision asks for but the current backend
/// cannot expose. Naming them keeps the shelf honest: an omitted state would
/// make the world look complete when it is not.
class _ShelfLimits extends StatelessWidget {
  const _ShelfLimits();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final notices = <String>[
      tr('Lifecycle states beyond installed/enabled/disabled (needs configuration, updating, quarantined) — unavailable: no backend capability API.'),
      tr('Revisions and world events — unavailable: the backend has no event stream.'),
    ];
    return Semantics(
      container: true,
      label: tr('Capability shelf limits: lifecycle states and revisions unavailable'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Shelf limits'), style: theme.textTheme.labelLarge),
          const SizedBox(height: AppSpacing.xs),
          ...notices.map(
            (text) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.block_outlined,
                      size: 16, color: theme.colorScheme.onSurfaceVariant),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      text,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
