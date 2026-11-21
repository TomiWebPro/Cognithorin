import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/settings/tabs/agents_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records every callback [AgentsTab] fires. AgentsTab is a pure
/// StatelessWidget — all state lives in the parent — so a hand recorder is
/// all that is needed to lock its behaviour. No network, no shared prefs.
class AgentCallbacks {
  final List<String> calls = <String>[];

  Future<void> delete(String id) async => calls.add('delete:$id');
  void add() => calls.add('add');
  void editCw(AgentRecord a) => calls.add('editCw:${a.agentId}');
  void editPa(AgentRecord a) => calls.add('editPa:${a.agentId}');

  Future<bool> toggle(String id, Map<String, dynamic> fields) async {
    calls.add('toggle:$id:$fields');
    return true;
  }

  void linkModel(AgentRecord a, {required bool backup}) =>
      calls.add('link:${a.agentId}:backup=$backup');

  Future<void> viewContext(AgentRecord a) async =>
      calls.add('context:${a.agentId}');
  Future<void> viewRuntime(AgentRecord a) async =>
      calls.add('runtime:${a.agentId}');
  void viewFleetRuntime() => calls.add('fleetRuntime');
  void viewFleetStats() => calls.add('fleetStats');
  void openSection(String id, String section) =>
      calls.add('section:$id:$section');
}

void main() {
  late AgentCallbacks cb;

  AgentRecord agent({
    String id = 'a1',
    String name = 'Alpha',
    String status = 'active',
    int contextWindow = 4096,
    int maxPastActions = 15,
    String? modelRef = 'gpt-4o',
    bool showNotes = true,
  }) =>
      AgentRecord(
        agentId: id,
        name: name,
        status: status,
        contextWindow: contextWindow,
        maxPastActions: maxPastActions,
        modelRef: modelRef,
        showNotes: showNotes,
      );

  Future<void> pumpAgents(
    WidgetTester tester,
    List<AgentRecord> agents,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AgentsTab(
            agents: agents,
            onDelete: cb.delete,
            onAdd: cb.add,
            onEditContextWindow: cb.editCw,
            onEditPastActions: cb.editPa,
            onToggleField: cb.toggle,
            onLinkModel: cb.linkModel,
            onViewContext: cb.viewContext,
            onViewRuntime: cb.viewRuntime,
            onViewFleetRuntime: cb.viewFleetRuntime,
            onViewFleetStats: cb.viewFleetStats,
            onOpenAgentSection: cb.openSection,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> expandFirst(WidgetTester tester) async {
    await tester.tap(find.byType(ExpansionTile).first);
    await tester.pumpAndSettle();
  }

  /// Reads the value half of an `_agentField` Row (the label text's sibling).
  /// Scoping by the enclosing Row avoids the ActionChip that shares the
  /// "Past Actions" label.
  String fieldValue(WidgetTester tester, String label) {
    final row = find
        .ancestor(of: find.text(label), matching: find.byType(Row))
        .first;
    return tester.widget<Text>(
      find.descendant(of: row, matching: find.byType(Text)).last,
    ).data!;
  }

  /// The regular feature toggles are each in a Row next to their label.
  Finder toggleFinder(String label) {
    final row = find
        .ancestor(of: find.text(label), matching: find.byType(Row))
        .first;
    return find.descendant(of: row, matching: find.byType(Switch));
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  setUp(() => cb = AgentCallbacks());

  group('AgentsTab empty state', () {
    testWidgets('prompts to add an agent and fires onAdd', (tester) async {
      await pumpAgents(tester, <AgentRecord>[]);

      expect(find.text('No agents configured'), findsOneWidget);
      // The FAB lives in the non-empty branch only.
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byType(ExpansionTile), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'Add Agent'));
      await tester.pumpAndSettle();

      expect(cb.calls, ['add']);
    });
  });

  group('AgentsTab summary', () {
    testWidgets('renders id, context window and status-coloured chips',
        (tester) async {
      await pumpAgents(tester, [
        agent(id: 'a1', name: 'Alpha', status: 'active'),
        agent(id: 'b2', name: 'Bravo', status: 'paused', contextWindow: 8192),
        agent(id: 'c3', name: 'Charlie', status: 'idle'),
      ]);

      expect(find.byType(ExpansionTile), findsNWidgets(3));
      expect(find.text('ID: a1  |  CW: 4096'), findsOneWidget);
      expect(find.text('ID: b2  |  CW: 8192'), findsOneWidget);
      expect(find.text('active'), findsOneWidget);
      expect(find.text('paused'), findsOneWidget);
      expect(find.text('idle'), findsOneWidget);

      final icons = tester
          .widgetList<Icon>(find.byWidgetPredicate((w) => w is Icon && w.icon == Icons.person))
          .toList();
      expect(icons.length, 3);
      expect(icons[0].color, Colors.green);
      expect(icons[1].color, Colors.red);
      expect(icons[2].color, Colors.orange);
    });

    // _statusColor is a map lookup with a `?? Colors.grey` fallback. The three
    // known statuses are locked above; an unrecognised one (a status added on
    // the backend before the frontend map is updated) must degrade to grey in
    // all three places the colour is used, never to a transparent/default chip.
    testWidgets('unknown status falls back to grey for icon and chip',
        (tester) async {
      await pumpAgents(tester, [agent(status: 'maintenance')]);

      // Raw status string is shown verbatim for unknowns (no friendly label).
      expect(find.text('maintenance'), findsOneWidget);

      final icon = tester.widget<Icon>(find.byIcon(Icons.person));
      expect(icon.color, Colors.grey);

      final chipText = tester.widget<Text>(find.text('maintenance'));
      expect(chipText.style!.color, Colors.grey);

      final chipBox = tester.widget<DecoratedBox>(
        find
            .ancestor(of: find.text('maintenance'), matching: find.byType(DecoratedBox))
            .first,
      );
      expect(
        (chipBox.decoration as BoxDecoration).color,
        Colors.grey.withValues(alpha: 0.15),
      );
    });
  });

  group('AgentsTab details and toggles', () {
    testWidgets('expanded fields mirror the agent record', (tester) async {
      await pumpAgents(tester, [
        agent(maxPastActions: 7, modelRef: 'gemini', showNotes: false),
      ]);
      await expandFirst(tester);

      expect(fieldValue(tester, 'Context Window'), '4096');
      expect(fieldValue(tester, 'Past Actions'), '7');
      expect(fieldValue(tester, 'Primary Model'), 'gemini');
      expect(fieldValue(tester, 'Backup Model'), '(none)');
      // The backend silently ignores show_context_window/show_notes/show_diary
      // on update, so they render as read-only values, not switches.
      expect(fieldValue(tester, 'Context Window Tab'), 'On');
      expect(fieldValue(tester, 'Notes Tab'), 'Off');
      expect(fieldValue(tester, 'Diary Tab'), 'On');

      expect(tester.widget<Switch>(toggleFinder('Agent Edit PA')).value,
          isFalse);
      expect(
          tester.widget<Switch>(toggleFinder('Time Tab')).value, isTrue);
    });

    // Both model slots use `?? '(none)'` when the record carries no ref. The
    // existing field test only covers a populated primary and an absent backup,
    // so a regression that drops the primary fallback would go unnoticed.
    testWidgets('null model refs show (none) for primary and backup',
        (tester) async {
      await pumpAgents(tester, [agent(modelRef: null)]);
      await expandFirst(tester);

      expect(fieldValue(tester, 'Primary Model'), '(none)');
      expect(fieldValue(tester, 'Backup Model'), '(none)');
    });

    // The old binary pause/resume switch (orange pause icon while active,
    // green play icon while paused) was replaced by a Status dropdown that
    // also reaches the backend's third `idle` state. The dropdown value and
    // its hint are the state-dependent signals now.
    testWidgets('status selector reflects active/paused/idle with matching hint',
        (tester) async {
      await pumpAgents(tester, [agent(status: 'active')]);
      await expandFirst(tester);
      expect(
        tester.widget<DropdownButton<String>>(find.byType(DropdownButton<String>)).value,
        'active',
      );
      expect(find.text('Running normally'), findsOneWidget);

      await pumpAgents(tester, [agent(status: 'paused')]);
      await expandFirst(tester);
      expect(
        tester.widget<DropdownButton<String>>(find.byType(DropdownButton<String>)).value,
        'paused',
      );
      expect(find.text('Stopped — will not run until resumed'), findsOneWidget);

      await pumpAgents(tester, [agent(status: 'idle')]);
      await expandFirst(tester);
      expect(
        tester.widget<DropdownButton<String>>(find.byType(DropdownButton<String>)).value,
        'idle',
      );
      expect(
        find.text('Sleeping — wakes automatically when an alarm fires'),
        findsOneWidget,
      );
    });

    // PUT /agents/{agent_id} only forwards `agent_can_change_max_past_actions`
    // and `show_time` (plus `name`/`status`) — the other tab flags are
    // backend-ignored, so they render read-only and must never send a write.
    // Pin each mapping to the exact API field it must send (or never send).
    testWidgets('backend-ignored flags render read-only and send nothing',
        (tester) async {
      await pumpAgents(tester, [agent(showNotes: false)]);
      await expandFirst(tester);

      expect(fieldValue(tester, 'Context Window Tab'), 'On');
      expect(fieldValue(tester, 'Notes Tab'), 'Off');
      expect(fieldValue(tester, 'Diary Tab'), 'On');
      // Only Agent Edit PA and Time Tab are switches.
      expect(find.byType(Switch), findsNWidgets(2));
      expect(cb.calls, isEmpty);
    });

    testWidgets('the agent-edit toggle sends agent_can_change_max_past_actions',
        (tester) async {
      await pumpAgents(tester, [agent()]);
      await expandFirst(tester);

      await tapVisible(tester, toggleFinder('Agent Edit PA'));

      expect(cb.calls, ['toggle:a1:{agent_can_change_max_past_actions: true}']);
    });

    testWidgets('Time Tab toggle sends show_time', (tester) async {
      await pumpAgents(tester, [agent()]);
      await expandFirst(tester);

      await tapVisible(tester, toggleFinder('Time Tab'));

      expect(cb.calls, ['toggle:a1:{show_time: false}']);
    });

    testWidgets('selecting Paused in the status selector sends status paused',
        (tester) async {
      await pumpAgents(tester, [agent(status: 'active')]);
      await expandFirst(tester);

      await tapVisible(tester, find.byType(DropdownButton<String>));
      await tester.tap(
          find.widgetWithText(DropdownMenuItem<String>, 'Paused'));
      await tester.pumpAndSettle();

      expect(cb.calls, ['toggle:a1:{status: paused}']);
    });

    testWidgets('selecting Active in the status selector sends status active',
        (tester) async {
      await pumpAgents(tester, [agent(status: 'paused')]);
      await expandFirst(tester);

      await tapVisible(tester, find.byType(DropdownButton<String>));
      await tester.tap(
          find.widgetWithText(DropdownMenuItem<String>, 'Active'));
      await tester.pumpAndSettle();

      expect(cb.calls, ['toggle:a1:{status: active}']);
    });
  });

  group('AgentsTab action chips', () {
    testWidgets('each chip fires its dedicated callback with the agent',
        (tester) async {
      await pumpAgents(tester, [agent()]);
      await expandFirst(tester);

      await tapVisible(tester, find.widgetWithText(ActionChip, 'CW'));
      await tapVisible(tester, find.widgetWithText(ActionChip, 'Past Actions'));
      await tapVisible(tester, find.widgetWithText(ActionChip, 'Primary'));
      await tapVisible(tester, find.widgetWithText(ActionChip, 'Backup'));
      await tapVisible(tester, find.widgetWithText(ActionChip, 'Apps'));
      await tapVisible(tester, find.widgetWithText(ActionChip, 'Notes'));
      await tapVisible(tester, find.widgetWithText(ActionChip, 'Alarms'));
      await tapVisible(tester, find.widgetWithText(ActionChip, 'Context'));
      await tapVisible(tester, find.widgetWithText(ActionChip, 'Runtime'));
      await tapVisible(tester, find.widgetWithText(ActionChip, 'Diary'));

      expect(cb.calls, [
        'editCw:a1',
        'editPa:a1',
        'link:a1:backup=false',
        'link:a1:backup=true',
        'section:a1:apps',
        'section:a1:notes',
        'section:a1:alarms',
        'context:a1',
        'runtime:a1',
        'section:a1:diary',
      ]);
    });
  });

  group('AgentsTab delete', () {
    testWidgets('cancelling the confirmation does not delete', (tester) async {
      await pumpAgents(tester, [agent()]);
      await expandFirst(tester);

      await tapVisible(tester, find.widgetWithText(ActionChip, 'Delete'));
      expect(find.text('Delete Agent'), findsOneWidget);
      expect(find.text('Delete "Alpha" (a1)?'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(cb.calls, isEmpty);
    });

    testWidgets('confirming the confirmation deletes the agent id',
        (tester) async {
      await pumpAgents(tester, [agent()]);
      await expandFirst(tester);

      await tapVisible(tester, find.widgetWithText(ActionChip, 'Delete'));
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(cb.calls, ['delete:a1']);
    });
  });
}
