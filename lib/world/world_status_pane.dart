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
/// state" — an absent capability is itself visible state). The same rule covers
/// app-contributed surfaces (mailbox, tasks), tool-call detail and reminders,
/// for which the backend exposes no route at all.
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
                // Past-action excerpts live in the Memory pane as its third
                // tier, so the same backend rows are never shown twice. The
                // missing replayable history is still named below.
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
      // The backend has no per-tab interface/content route: GET /tabs is an
      // informational hint and GET /agents/{id}/tabs returns metadata only.
      // The Open Tabs pane lists that metadata; the interface a tab renders
      // cannot be observed, so name it instead of leaving a silent gap.
      'Per-tab interface / tab content — unavailable: no backend interface '
      'API (Open Tabs lists metadata only).',
      // App-contributed and tool-observation panes from the vision have no
      // backend route at all: no /surfaces, /messages, /tasks or tool-history
      // endpoint exists, and the catalog exposes no per-app surface descriptor.
      // Name them explicitly rather than letting them vanish from the world.
      'Communication / mailbox surfaces from enabled capabilities — '
      'unavailable: no backend surface API.',
      'App-contributed tasks and progress — unavailable: no backend surface API.',
      'Tool-call detail (parameters, results, errors, retries) — unavailable: '
      'no backend tool-history or event API.',
      'Reminders and scheduled work beyond alarms — unavailable: no backend '
      'schedule API.',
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
