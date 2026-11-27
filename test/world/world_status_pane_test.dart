import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/loading_indicator.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/world/world_status_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The status pane is presentational: [RuntimeService] supplies one typed
/// `GET /agents/{id}/runtime` snapshot, so these tests need no HTTP. They pin
/// the run-honesty contract — real backend values are rendered verbatim and
/// every world pane the backend cannot back is named instead of fabricated.
/// End-to-end wiring through `ApiClient` lives in
/// `test/widget/agent_world_screen_test.dart`.
void main() {
  Future<void> pumpPane(
    WidgetTester tester, {
    AgentRuntime? runtime,
    bool loading = false,
    String? error,
    void Function()? onRetry,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorldStatusPane(
              runtime: runtime,
              loading: loading,
              error: error,
              onRetry: onRetry ?? () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  AgentRuntime snapshot() => AgentRuntime(
        agent: AgentRecord(
          agentId: 'a1',
          name: 'Alpha',
          status: 'active',
          modelRef: 'gpt-4o',
          backupModelRef: 'gpt-4o-mini',
          showNotes: true,
          showDiary: false,
          showTime: true,
          showContextWindow: false,
          maxPastActions: 12,
          agentCanChangeMaxPastActions: true,
        ),
        notesCount: 2,
        diaryCount: 3,
        alarmsCount: 1,
        installedAppsCount: 4,
        enabledAppsCount: 3,
        contextWindow: 4096,
      );

  testWidgets('renders the backend snapshot verbatim without inventing a run',
      (tester) async {
    await pumpPane(tester, runtime: snapshot());

    expect(find.text('World Status'), findsOneWidget);
    expect(
      find.bySemanticsLabel('World status pane, read only'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('Status: active')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Model: gpt-4o')), findsOneWidget);

    // Counts come from the snapshot's own fields, not from guessing a live
    // world. "3 of 4 enabled" is derived from two fields in that one snapshot.
    expect(
      find.bySemanticsLabel(RegExp(
          r'World snapshot counts\. Notes: 2, Diary: 3, Alarms: 1, '
          r'Apps: 3 of 4 enabled, Context window: 4096')),
      findsOneWidget,
    );

    // There is no run stream, so the pane must not claim one. No inference
    // tokens, tool events or control affordances are painted.
    expect(
      find.bySemanticsLabel(
          RegExp('Active run: None reported — no live run stream available')),
      findsOneWidget,
    );
    expect(find.textContaining('Running'), findsNothing);
    expect(find.textContaining('tokens/s'), findsNothing);
    expect(find.byType(IconButton), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(ErrorWithRetry), findsNothing);
  });

  testWidgets('renders the backend core agent configuration read only',
      (tester) async {
    await pumpPane(tester, runtime: snapshot());

    expect(find.text('Agent configuration'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
          RegExp('Agent configuration from backend snapshot, read only')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('Backup model: gpt-4o-mini')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('Visible to agent: Notes: shown  ·  '
          'Diary: hidden  ·  Time: shown  ·  Context window: hidden')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('Past-action budget: Up to 12 excerpts; '
          'agent can change the limit')),
      findsOneWidget,
    );
    expect(
      find.text('Visibility is what the agent sees in its rebuilt context, '
          'not what this read-only observer may show.'),
      findsOneWidget,
    );

    // Every value came from the snapshot: no form, toggle or control is added
    // by this section, and the owner-facing memory pane is not suppressed just
    // because a tier is hidden from the agent.
    expect(find.byType(IconButton), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
  });

  testWidgets('reports unset backup and defaults as backend values',
      (tester) async {
    await pumpPane(
      tester,
      runtime: AgentRuntime(
        agent: AgentRecord(agentId: 'a1', name: 'Alpha', status: 'active'),
      ),
    );

    expect(
      find.bySemanticsLabel(RegExp('Backup model: Not configured')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('Visible to agent: Notes: shown  ·  '
          'Diary: shown  ·  Time: shown  ·  Context window: shown')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('Past-action budget: Up to 15 excerpts; '
          'agent cannot change the limit')),
      findsOneWidget,
    );
  });

  testWidgets('names every vision pane the backend cannot back', (tester) async {
    await pumpPane(tester, runtime: snapshot());

    expect(find.text('Unavailable panes'), findsOneWidget);
    final notices = <String>[
      'Live inference lane — unavailable: the backend has no event stream.',
      'Replayable event history — unavailable: the backend has no event stream.',
      'Approvals / confirmations — unavailable: no backend approval API.',
      'Per-tab interface / tab content — unavailable: no backend interface '
          'API (Open Tabs lists metadata only).',
      'Communication / mailbox surfaces from enabled capabilities — '
          'unavailable: no backend surface API.',
      'App-contributed tasks and progress — unavailable: no backend surface API.',
      'Tool-call detail (parameters, results, errors, retries) — unavailable: '
          'no backend tool-history or event API.',
      'Reminders and scheduled work beyond alarms — unavailable: no backend '
          'schedule API.',
    ];
    for (final notice in notices) {
      expect(find.text(notice), findsOneWidget, reason: notice);
    }

    // Naming a missing pane is not the same as filling it with placeholder
    // data: no fake messages, tasks, tool calls or approvals appear.
    expect(find.textContaining('Approved'), findsNothing);
    expect(find.textContaining('Retries: '), findsNothing);
    expect(find.textContaining('Inbox'), findsNothing);
  });

  testWidgets('empty status and model values are reported as unset',
      (tester) async {
    await pumpPane(
      tester,
      runtime: AgentRuntime(
        agent: AgentRecord(agentId: 'a1', name: 'Alpha', status: ''),
      ),
    );

    expect(find.bySemanticsLabel(RegExp('Status: not set')), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Model: Not configured')),
      findsOneWidget,
    );
  });

  testWidgets('loading, failure and absence each have an honest state',
      (tester) async {
    await pumpPane(tester, loading: true);
    expect(find.byType(LoadingIndicator), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Loading world status')),
      findsOneWidget,
    );
    expect(find.text('World Status'), findsOneWidget);
    expect(find.byType(ErrorWithRetry), findsNothing);

    var retries = 0;
    await pumpPane(
      tester,
      error: 'runtime endpoint down',
      onRetry: () => retries++,
    );
    expect(find.byType(ErrorWithRetry), findsOneWidget);
    expect(find.textContaining('runtime endpoint down'), findsOneWidget);
    expect(find.text('Unavailable panes'), findsNothing);

    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(retries, 1);

    await pumpPane(tester);
    expect(find.text('No world status'), findsOneWidget);
    expect(find.text('The backend has not reported a runtime snapshot.'),
        findsOneWidget);
    expect(find.text('Unavailable panes'), findsNothing);
  });
}
