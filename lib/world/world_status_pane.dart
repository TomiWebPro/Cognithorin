import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../reuseable_widgets/empty_state.dart';
import '../reuseable_widgets/error_with_retry.dart';
import '../reuseable_widgets/loading_indicator.dart';
import '../services/api_service/models.dart';
import '../theme/theme.dart';

/// A read-only "World Status" pane for the Agent World.
///
/// It renders the backend's own aggregate snapshot from
/// `GET /agents/{agent_id}/runtime` (parsed into [AgentRuntime] by the typed
/// [RuntimeService]), including the core agent configuration embedded in that
/// snapshot (backup model, memory/time visibility and the past-action budget).
/// Those fields are shown as backend facts — visibility describes what the
/// agent sees in its rebuilt context, not a limit on this observer.
/// Runtime snapshots show configured agent state. The separate Run Activity
/// pane displays current runs and events reported by the backend.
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
      label: tr('World status pane, read only'),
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
                        Text(tr('World Status'), style: theme.textTheme.titleSmall),
                        Text(
                          tr('Backend snapshot'),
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
                LoadingIndicator.small(label: tr('Loading world status…'))
              else if (error != null)
                ErrorWithRetry(message: error!, onRetry: onRetry)
              else if (value == null)
                EmptyState(
                  title: tr('No world status'),
                  message: tr('The backend has not reported a runtime snapshot.'),
                  icon: Icons.dashboard_outlined,
                )
              else ...[
                _SnapshotRow(
                  label: tr('Status'),
                  value: value.agent.status.trim().isEmpty
                      ? tr('not set')
                      : tr(value.agent.status),
                ),
                _SnapshotRow(
                  label: tr('Model'),
                  value: (value.agent.modelRef ?? '').trim().isEmpty
                      ? tr('Not configured')
                      : value.agent.modelRef!,
                ),
                _SnapshotRow(
                  label: tr('Active run'),
                  value: tr('See Run activity for the latest run'),
                ),
                const SizedBox(height: AppSpacing.sm),
                _CountsRow(runtime: value),
                const SizedBox(height: AppSpacing.sm),
                // Core agent fields from the same backend snapshot: the
                // vision's model/memory-visibility sections, plus the budget
                // that caps the past-action excerpts in MemoryPane.
                _AgentConfiguration(runtime: value),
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
    final apps = tr('{0} of {1} enabled', [runtime.enabledAppsCount, runtime.installedAppsCount]);
    final chips = <String>[
      tr('Notes: {0}', [runtime.notesCount]),
      tr('Diary: {0}', [runtime.diaryCount]),
      tr('Alarms: {0}', [runtime.alarmsCount]),
      tr('Apps: {0}', [apps]),
      tr('Context window: {0}', [runtime.contextWindow]),
    ];
    return Semantics(
      container: true,
      label: tr('World snapshot counts. {0}', [chips.join(', ')]),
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

/// Core agent configuration rendered straight from the backend's own
/// `vars(agent)` object inside the runtime snapshot — no settings form, no
/// client-side default and no second fetch. The vision lists identity, model,
/// context window, memory visibility and status as always-present core
/// sections; the counts row already carries status and the context window, so
/// this adds only the fields the snapshot supplies that were not shown yet.
///
/// Crucially, the visibility flags describe what the *agent* receives in its
/// rebuilt context. A hidden flag does not hide the tier from this owner-facing
/// observer; that distinction is stated in place so a reader cannot mistake a
/// visibility choice for a missing backend surface.
class _AgentConfiguration extends StatelessWidget {
  final AgentRuntime runtime;

  const _AgentConfiguration({required this.runtime});

  static String _visibility(bool shown) => shown ? tr('shown') : tr('hidden');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final agent = runtime.agent;
    final backup = agent.backupModelRef?.trim() ?? '';
    final visibility = <String>[
      tr('Notes: {0}', [_visibility(agent.showNotes)]),
      tr('Diary: {0}', [_visibility(agent.showDiary)]),
      tr('Time: {0}', [_visibility(agent.showTime)]),
      tr('Context window: {0}', [_visibility(agent.showContextWindow)]),
    ].join('  ·  ');
    final budget = agent.agentCanChangeMaxPastActions
        ? tr('Up to {0} excerpts; agent can change the limit', [
            agent.maxPastActions,
          ])
        : tr('Up to {0} excerpts; agent cannot change the limit', [
            agent.maxPastActions,
          ]);
    return Semantics(
      container: true,
      label: tr('Agent configuration from backend snapshot, read only'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Agent configuration'), style: theme.textTheme.labelLarge),
          const SizedBox(height: AppSpacing.xs),
          Text(
            tr('Visibility is what the agent sees in its rebuilt context, not what this read-only observer may show.'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          _SnapshotRow(
            label: tr('Backup model'),
            value: backup.isEmpty ? tr('Not configured') : backup,
          ),
          _SnapshotRow(label: tr('Visible to agent'), value: visibility),
          _SnapshotRow(label: tr('Past-action budget'), value: budget),
        ],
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
      tr('Live model tokens — unavailable: run events report inference phases.'),
      tr('Run history across restarts — unavailable: event replay is in memory.'),
      tr('Approvals / confirmations — unavailable: no backend approval API.'),
      // The backend has no per-tab interface/content route: GET /tabs is an
      // informational hint and GET /agents/{id}/tabs returns metadata only.
      // The Open Tabs pane lists that metadata; the interface a tab renders
      // cannot be observed, so name it instead of leaving a silent gap.
      tr('Per-tab interface / tab content — unavailable: no backend interface API (Open Tabs lists metadata only).'),
      // App-contributed and tool-observation panes from the vision have no
      // backend route at all: no /surfaces, /messages, /tasks or tool-history
      // endpoint exists, and the catalog exposes no per-app surface descriptor.
      // Name them explicitly rather than letting them vanish from the world.
      tr('Communication / mailbox surfaces from enabled capabilities — unavailable: no backend surface API.'),
      tr('App-contributed tasks and progress — unavailable: no backend surface API.'),
      tr('Tool-call detail (parameters, results, errors, retries) — unavailable: run events report tool completion only.'),
      tr('Reminders and scheduled work beyond alarms — unavailable: no backend schedule API.'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Unavailable panes'), style: theme.textTheme.labelLarge),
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
