import 'package:flutter/material.dart';

import '../reuseable_widgets/empty_state.dart';
import '../reuseable_widgets/error_with_retry.dart';
import '../reuseable_widgets/loading_indicator.dart';
import '../services/api_service/models.dart';
import '../theme/theme.dart';

/// A read-only "World Status" pane for the Agent World.
///
/// It renders the backend's own aggregate snapshot from
/// `GET /agents/{agent_id}/runtime` (parsed into [AgentRuntime] by the typed
/// [RuntimeService]). The backend has **no** run/event stream, no per-tab
/// interface API and no approval API, so this pane never invents an active run,
/// inference deltas or confirmation gates: where that data would appear, it
/// shows an explicit unavailable notice instead (vision: "never hide agent
/// state" — an absent capability is itself visible state).
///
/// There are no controls here: no run/execute button, no tab open/close and no
/// settings edit. Every read travels through the typed service layer backed by
/// `ApiClient`; this widget never builds a URI, header or request body.
class WorldStatusPane extends StatelessWidget {
  final AgentRuntime? runtime;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;

  const WorldStatusPane({
    super.key,
    required this.runtime,
    required this.loading,
    required this.error,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final value = runtime;
    return Semantics(
      container: true,
      label: 'World status pane, read only',
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.dashboard_outlined,
                      size: 20, color: theme.colorScheme.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('World Status', style: theme.textTheme.titleSmall),
                        Text(
                          'Backend snapshot — no live run stream',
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
              if (loading)
                const LoadingIndicator.small(label: 'Loading world status…')
              else if (error != null)
                ErrorWithRetry(message: error!, onRetry: onRetry)
              else if (value == null)
                const EmptyState(
                  title: 'No world status',
                  message: 'The backend has not reported a runtime snapshot.',
                  icon: Icons.dashboard_outlined,
                )
              else ...[
                _SnapshotRow(
                  label: 'Status',
                  value: value.agent.status.trim().isEmpty
                      ? 'not set'
                      : value.agent.status,
                ),
                _SnapshotRow(
                  label: 'Model',
                  value: (value.agent.modelRef ?? '').trim().isEmpty
                      ? 'Not configured'
                      : value.agent.modelRef!,
                ),
                const _SnapshotRow(
                  label: 'Active run',
                  value: 'None reported — no live run stream available',
                ),
                const SizedBox(height: AppSpacing.sm),
                _CountsRow(runtime: value),
                const SizedBox(height: AppSpacing.sm),
                _RecentActions(actions: value.recentActions),
                const SizedBox(height: AppSpacing.sm),
                const _UnavailablePanes(),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SnapshotRow extends StatelessWidget {
  final String label;
  final String value;

  const _SnapshotRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: '$label: $value',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 108,
              child: Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(
              child: Text(value, style: theme.textTheme.bodyMedium),
            ),
          ],
        ),
      ),
    );
  }
}

class _CountsRow extends StatelessWidget {
  final AgentRuntime runtime;

  const _CountsRow({required this.runtime});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // "enabled of installed" is derived from two backend fields in one
    // snapshot; it is not a locally invented capability state.
    final apps = '${runtime.enabledAppsCount} of ${runtime.installedAppsCount} enabled';
    final chips = <String>[
      'Notes: ${runtime.notesCount}',
      'Diary: ${runtime.diaryCount}',
      'Alarms: ${runtime.alarmsCount}',
      'Apps: $apps',
      'Context window: ${runtime.contextWindow}',
    ];
    return Semantics(
      container: true,
      label: 'World snapshot counts. ${chips.join(', ')}',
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

/// Past actions the backend chose to embed in the runtime snapshot. The
/// backend truncates each summary to 200 characters; we surface that honestly
/// rather than presenting the excerpt as a complete action log.
class _RecentActions extends StatelessWidget {
  final List<RecentAction> actions;

  const _RecentActions({required this.actions});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Recent actions', style: theme.textTheme.labelLarge),
        const SizedBox(height: AppSpacing.xs),
        if (actions.isEmpty)
          Text(
            'No recent actions recorded.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else ...[
          ...actions.take(3).map((action) => Semantics(
                container: true,
                label: 'Recent action, role ${action.role}, ${action.summary}, '
                    'backend-truncated snapshot',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: ExcludeSemantics(
                    child: Icon(Icons.history,
                        size: 18, color: theme.colorScheme.primary),
                  ),
                  title: Text(action.summary.isEmpty
                      ? action.role
                      : action.summary),
                  subtitle: Text(
                    '${action.role}${action.createdAt == null ? '' : '  ·  ${AppTimeFormat.serverTime(action.createdAt)}'}'
                    '  ·  truncated by backend',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )),
          Text(
            'Excerpts only — the backend does not expose a replayable event history.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

/// Panes the vision asks for that the current backend genuinely cannot back.
/// Rendering an explicit unavailable state is required: hiding them would make
/// the world look complete when it is not.
class _UnavailablePanes extends StatelessWidget {
  const _UnavailablePanes();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final notices = <String>[
      'Live inference lane — unavailable: the backend has no event stream.',
      'Replayable event history — unavailable: the backend has no event stream.',
      'Approvals / confirmations — unavailable: no backend approval API.',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Unavailable panes', style: theme.textTheme.labelLarge),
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
    );
  }
}
