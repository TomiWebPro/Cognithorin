import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../reuseable_widgets/empty_state.dart';
import '../reuseable_widgets/error_with_retry.dart';
import '../reuseable_widgets/loading_indicator.dart';
import '../services/api_service/models.dart';
import '../theme/theme.dart';

/// A read-only "Memory" pane for the Agent World.
///
/// It renders the two memory tiers the backend exposes with owner-scoped read
/// endpoints: notes (`GET /agents/{agent_id}/notes`, parsed into [NoteRecord]
/// by `NotesService`) and diary entries (`GET /agents/{agent_id}/diary`, parsed
/// into [DiaryEntry] by `DiaryService`). Both are backend state — this pane
/// never synthesises a memory entry or invents a value the services did not
/// return.
///
/// Past actions are the third memory tier. The backend only embeds them as
/// 200-character excerpts in the runtime snapshot (`AgentRuntime.recentActions`,
/// from `GET /agents/{agent_id}/runtime` via `RuntimeService`), so this pane
/// shows those excerpts with their truncation stated in place. It is *not* a
/// replayable event history: the world status pane keeps the explicit notice
/// that the backend has no event stream. The screen loads that snapshot once
/// and passes it here, so the same backend rows are not rendered twice.
///
/// There are no create/edit/delete, diary append, persistence or run controls:
/// even Retry only re-reads a failed snapshot through the caller's typed
/// service. Every read travels through the typed service layer backed by
/// `ApiClient`; this widget never builds a URI, header or body.
class MemoryPane extends StatelessWidget {
  final List<NoteRecord> notes;
  final bool notesLoading;
  final String? notesError;
  final VoidCallback onRetryNotes;

  final List<DiaryEntry> diary;
  final bool diaryLoading;
  final String? diaryError;
  final VoidCallback onRetryDiary;

  /// Backend-truncated past-action excerpts from the runtime snapshot the
  /// screen already loads for World Status. They share its loading/error state
  /// and retry; no second fetch or invented history is involved.
  final List<RecentAction> pastActions;
  final bool pastActionsLoading;
  final String? pastActionsError;
  final VoidCallback onRetryPastActions;

  const MemoryPane({
    super.key,
    required this.notes,
    required this.notesLoading,
    required this.notesError,
    required this.onRetryNotes,
    required this.diary,
    required this.diaryLoading,
    required this.diaryError,
    required this.onRetryDiary,
    required this.pastActions,
    required this.pastActionsLoading,
    required this.pastActionsError,
    required this.onRetryPastActions,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: tr('Memory pane, read only'),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.psychology_outlined,
                      size: 20, color: theme.colorScheme.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Memory'), style: theme.textTheme.titleSmall),
                        Text(
                          tr('Notes, diary and past actions — backend excerpts only'),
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
              _MemorySection(
                label: tr('Persisted notes'),
                loading: notesLoading,
                loadingLabel: tr('Loading notes…'),
                error: notesError,
                onRetry: onRetryNotes,
                isEmpty: notes.isEmpty,
                emptyTitle: tr('No notes'),
                emptyMessage: tr('The agent has no persisted notes.'),
                emptyIcon: Icons.sticky_note_2_outlined,
                rows: notes.map(_NoteRow.new).toList(growable: false),
              ),
              const SizedBox(height: AppSpacing.md),
              _MemorySection(
                label: tr('Diary'),
                loading: diaryLoading,
                loadingLabel: tr('Loading diary…'),
                error: diaryError,
                onRetry: onRetryDiary,
                isEmpty: diary.isEmpty,
                emptyTitle: tr('No diary entries'),
                emptyMessage: tr('The agent has not written a diary entry yet.'),
                emptyIcon: Icons.menu_book_outlined,
                rows: diary.map(_DiaryRow.new).toList(growable: false),
              ),
              const SizedBox(height: AppSpacing.md),
              _MemorySection(
                label: tr('Past actions'),
                loading: pastActionsLoading,
                loadingLabel: tr('Loading past actions…'),
                error: pastActionsError,
                onRetry: onRetryPastActions,
                isEmpty: pastActions.isEmpty,
                emptyTitle: tr('No past actions'),
                emptyMessage: tr('The backend has not reported any past actions.'),
                emptyIcon: Icons.history_outlined,
                rows: pastActions.map(_PastActionRow.new).toList(growable: false),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shared loading/error/empty/data switch for one memory tier.
class _MemorySection extends StatelessWidget {
  final String label;
  final bool loading;
  final String loadingLabel;
  final String? error;
  final VoidCallback onRetry;
  final bool isEmpty;
  final String emptyTitle;
  final String emptyMessage;
  final IconData emptyIcon;
  final List<Widget> rows;

  const _MemorySection({
    required this.label,
    required this.loading,
    required this.loadingLabel,
    required this.error,
    required this.onRetry,
    required this.isEmpty,
    required this.emptyTitle,
    required this.emptyMessage,
    required this.emptyIcon,
    required this.rows,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: theme.textTheme.labelLarge),
        const SizedBox(height: AppSpacing.xs),
        if (loading)
          LoadingIndicator.small(label: loadingLabel)
        else if (error != null)
          ErrorWithRetry(message: error!, onRetry: onRetry)
        else if (isEmpty)
          EmptyState(
            title: emptyTitle,
            message: emptyMessage,
            icon: emptyIcon,
          )
        else
          ...rows,
      ],
    );
  }
}

/// Read-only note row: title, content and the interaction budget the backend
/// reported. No edit, delete or extend control is offered.
class _NoteRow extends StatelessWidget {
  final NoteRecord note;

  const _NoteRow(this.note);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = note.title.trim().isEmpty ? tr('Untitled note') : note.title;
    return Semantics(
      container: true,
      label: tr('Note {0}, {1}, {2} of {3} interactions, read only', [title, note.content, note.interactionCount, note.maxInteractions]),
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: ExcludeSemantics(
          child: Icon(Icons.sticky_note_2_outlined,
              size: 18, color: theme.colorScheme.primary),
        ),
        title: Text(title, style: theme.textTheme.bodyMedium),
        subtitle: Text(
          tr('{0}  ·  {1}/{2} interactions{3}', [note.content, note.interactionCount, note.maxInteractions, note.updatedAt == null ? '' : '  ·  ${AppTimeFormat.serverTime(note.updatedAt)}']),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// Read-only diary row keyed by its backend `date` field.
class _DiaryRow extends StatelessWidget {
  final DiaryEntry entry;

  const _DiaryRow(this.entry);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = entry.date.trim().isEmpty ? tr('Undated') : entry.date;
    return Semantics(
      container: true,
      label: tr('Diary entry for {0}, {1}, read only', [date, entry.content]),
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: ExcludeSemantics(
          child: Icon(Icons.menu_book_outlined,
              size: 18, color: theme.colorScheme.primary),
        ),
        title: Text(date, style: theme.textTheme.bodyMedium),
        subtitle: Text(
          entry.content,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// One backend-truncated past-action excerpt from the runtime snapshot.
///
/// The backend caps [RecentAction.content] at 200 characters and exposes no
/// replayable history route, so the row names that limit instead of presenting
/// the excerpt as a complete action log. No details/replay control is offered.
class _PastActionRow extends StatelessWidget {
  final RecentAction action;

  const _PastActionRow(this.action);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = action.summary.trim().isEmpty
        ? (action.role.trim().isEmpty ? tr('Action') : tr(action.role))
        : action.summary;
    return Semantics(
      container: true,
      label: tr('Past action, role {0}, {1}, {2}, backend-truncated excerpt, read only', [tr(action.role), summary, action.content]),
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: ExcludeSemantics(
          child: Icon(Icons.history_outlined,
              size: 18, color: theme.colorScheme.primary),
        ),
        title: Text(summary, style: theme.textTheme.bodyMedium),
        subtitle: Text(
          tr('{0}{1}  ·  truncated by backend{2}', [tr(action.role), action.createdAt == null ? '' : '  ·  ${AppTimeFormat.serverTime(action.createdAt)}', action.content.trim().isEmpty ? '' : '\n${action.content}']),
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
