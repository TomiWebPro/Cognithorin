import 'package:flutter/material.dart';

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
/// Past actions are deliberately *not* repeated here: the backend only embeds
/// them as 200-character excerpts in the runtime snapshot, which the world
/// status pane already shows honestly. Duplicating those excerpts would make
/// the same truncated row look like two independent memory records.
///
/// There are no controls: no create/edit/delete note, no diary append and no
/// persistence toggle. Every read travels through the typed service layer
/// backed by `ApiClient`; this widget never builds a URI, header or body.
class MemoryPane extends StatelessWidget {
  final List<NoteRecord> notes;
  final bool notesLoading;
  final String? notesError;
  final VoidCallback onRetryNotes;

  final List<DiaryEntry> diary;
  final bool diaryLoading;
  final String? diaryError;
  final VoidCallback onRetryDiary;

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
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: 'Memory pane, read only',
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
                        Text('Memory', style: theme.textTheme.titleSmall),
                        Text(
                          'Notes and diary — past actions are summarized in World Status',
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
                label: 'Persisted notes',
                loading: notesLoading,
                loadingLabel: 'Loading notes…',
                error: notesError,
                onRetry: onRetryNotes,
                isEmpty: notes.isEmpty,
                emptyTitle: 'No notes',
                emptyMessage: 'The agent has no persisted notes.',
                emptyIcon: Icons.sticky_note_2_outlined,
                rows: notes.map(_NoteRow.new).toList(growable: false),
              ),
              const SizedBox(height: AppSpacing.md),
              _MemorySection(
                label: 'Diary',
                loading: diaryLoading,
                loadingLabel: 'Loading diary…',
                error: diaryError,
                onRetry: onRetryDiary,
                isEmpty: diary.isEmpty,
                emptyTitle: 'No diary entries',
                emptyMessage: 'The agent has not written a diary entry yet.',
                emptyIcon: Icons.menu_book_outlined,
                rows: diary.map(_DiaryRow.new).toList(growable: false),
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
    final title = note.title.trim().isEmpty ? 'Untitled note' : note.title;
    return Semantics(
      container: true,
      label: 'Note $title, ${note.content}, '
          '${note.interactionCount} of ${note.maxInteractions} interactions, read only',
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: ExcludeSemantics(
          child: Icon(Icons.sticky_note_2_outlined,
              size: 18, color: theme.colorScheme.primary),
        ),
        title: Text(title, style: theme.textTheme.bodyMedium),
        subtitle: Text(
          '${note.content}  ·  '
          '${note.interactionCount}/${note.maxInteractions} interactions'
          '${note.updatedAt == null ? '' : '  ·  ${AppTimeFormat.serverTime(note.updatedAt)}'}',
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
    final date = entry.date.trim().isEmpty ? 'Undated' : entry.date;
    return Semantics(
      container: true,
      label: 'Diary entry for $date, ${entry.content}, read only',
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
