import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/loading_indicator.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/world/memory_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The memory pane is purely presentational: it receives typed [NoteRecord]
/// and [DiaryEntry] models from the services, so these tests need no HTTP at
/// all. They pin the read-only contract and the independent tier states; the
/// end-to-end wiring through `ApiClient` is covered in
/// `test/widget/agent_world_screen_test.dart`.
void main() {
  Future<void> pumpPane(
    WidgetTester tester, {
    List<NoteRecord> notes = const <NoteRecord>[],
    List<DiaryEntry> diary = const <DiaryEntry>[],
    bool notesLoading = false,
    bool diaryLoading = false,
    String? notesError,
    String? diaryError,
    int notesRetries = 0,
    int diaryRetries = 0,
    void Function()? onRetryNotes,
    void Function()? onRetryDiary,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MemoryPane(
              notes: notes,
              notesLoading: notesLoading,
              notesError: notesError,
              onRetryNotes: onRetryNotes ?? () => notesRetries++,
              diary: diary,
              diaryLoading: diaryLoading,
              diaryError: diaryError,
              onRetryDiary: onRetryDiary ?? () => diaryRetries++,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('renders typed notes and diary rows without any controls',
      (tester) async {
    await pumpPane(
      tester,
      notes: <NoteRecord>[
        NoteRecord(
          noteId: 'n1',
          agentId: 'a1',
          title: 'Deploy checklist',
          content: 'Verify staging before release',
          interactionCount: 2,
          maxInteractions: 10,
          updatedAt: '2026-11-25T10:30:45Z',
        ),
      ],
      diary: <DiaryEntry>[
        DiaryEntry(
          date: '2026-11-25',
          content: 'Deployed to staging',
          createdAt: '2026-11-25T09:00:00Z',
        ),
      ],
    );

    expect(find.text('Memory'), findsOneWidget);
    expect(find.text('Persisted notes'), findsOneWidget);
    expect(find.text('Deploy checklist'), findsOneWidget);
    expect(find.textContaining('Verify staging before release'), findsOneWidget);
    expect(find.textContaining('2/10 interactions'), findsOneWidget);
    expect(find.text('Diary'), findsOneWidget);
    expect(find.text('2026-11-25'), findsOneWidget);
    expect(find.text('Deployed to staging'), findsOneWidget);

    // Backend data is announced with its tier and an explicit read-only marker.
    expect(
      find.bySemanticsLabel(RegExp('Note Deploy checklist.*read only')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('Diary entry for 2026-11-25.*read only')),
      findsOneWidget,
    );

    // A pane the user can only observe: no create/edit/delete affordances.
    expect(find.byType(IconButton), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(Switch), findsNothing);
  });

  testWidgets('shows an explicit empty state for each empty tier',
      (tester) async {
    await pumpPane(tester);

    expect(find.text('No notes'), findsOneWidget);
    expect(find.text('The agent has no persisted notes.'), findsOneWidget);
    expect(find.text('No diary entries'), findsOneWidget);
    expect(find.text('The agent has not written a diary entry yet.'),
        findsOneWidget);
    expect(find.byType(ErrorWithRetry), findsNothing);
    expect(find.byType(LoadingIndicator), findsNothing);
  });

  testWidgets('a failing tier is retried without hiding the healthy tier',
      (tester) async {
    var notesRetries = 0;
    var diaryRetries = 0;
    await pumpPane(
      tester,
      notesError: 'notes endpoint down',
      diary: <DiaryEntry>[
        DiaryEntry(date: '2026-11-26', content: 'Standup done'),
      ],
      onRetryNotes: () => notesRetries++,
      onRetryDiary: () => diaryRetries++,
    );

    expect(find.byType(ErrorWithRetry), findsOneWidget);
    expect(find.textContaining('notes endpoint down'), findsOneWidget);
    expect(find.text('Standup done'), findsOneWidget);

    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await tester.pump();

    expect(notesRetries, 1);
    expect(diaryRetries, 0);
  });

  testWidgets('both tiers announce their own loading state', (tester) async {
    await pumpPane(
      tester,
      notesLoading: true,
      diaryLoading: true,
    );

    expect(find.byType(LoadingIndicator), findsNWidgets(2));
    expect(
      find.bySemanticsLabel(RegExp('Loading notes')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('Loading diary')),
      findsOneWidget,
    );
    expect(find.text('No notes'), findsNothing);
    expect(find.text('No diary entries'), findsNothing);
  });
}
