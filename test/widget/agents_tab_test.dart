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

  Future<void> toggle(String id, Map<String, dynamic> fields) async =>
      calls.add('toggle:$id:$fields');

  void linkModel(AgentRecord a, {required bool backup}) =>
      calls.add('link:${a.agentId}:backup=$backup');

  Future<void> viewDiary(AgentRecord a) async => calls.add('diary:${a.agentId}');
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
            onViewDiary: cb.viewDiary,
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

  /// Only the pause/resume switch sets [Switch.activeTrackColor], so this
  /// distinguishes it from the five feature toggles.
  Finder pauseToggleFinder() => find.byWidgetPredicate(
        (w) => w is Switch && w.activeTrackColor != null,
      );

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

      expect(tester.widget<Switch>(toggleFinder('Notes Tab')).value, isFalse);
      expect(tester.widget<Switch>(toggleFinder('CW Tab')).value, isTrue);
      expect(tester.widget<Switch>(toggleFinder('Diary Tab')).value, isTrue);
      expect(tester.widget<Switch>(toggleFinder('Time Tab')).value, isTrue);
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

    // The pause/resume switch's leading icon is colour-coded by desired state:
    // orange pause icon while active, green play icon while paused. The
    // activeTrackColor/activeThumbColor are constant, so they cannot tell the
    // two states apart — the icon colour is the only state-dependent signal.
    testWidgets('pause/resume icon is orange when active and green when paused',
        (tester) async {
      await pumpAgents(tester, [agent(status: 'active')]);
      await expandFirst(tester);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.pause_rounded)).color,
        Colors.orange,
      );

      await pumpAgents(tester, [agent(status: 'paused')]);
      await expandFirst(tester);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.play_arrow_rounded)).color,
        Colors.green,
      );
    });

    testWidgets('a feature toggle sends the matching API field', (tester) async {
      await pumpAgents(tester, [agent()]);
      await expandFirst(tester);

      await tapVisible(tester, toggleFinder('Notes Tab'));

      expect(cb.calls, ['toggle:a1:{show_notes: false}']);
    });

    testWidgets('the agent-edit toggle sends agent_can_change_max_past_actions',
        (tester) async {
      await pumpAgents(tester, [agent()]);
      await expandFirst(tester);

      await tapVisible(tester, toggleFinder('Agent Edit PA'));

      expect(cb.calls, ['toggle:a1:{agent_can_change_max_past_actions: true}']);
    });

    // The remaining three feature toggles (CW / Diary / Time) share the same
    // generic _buildToggle helper, so their *field-name* mapping was executed
    // but never asserted — swapping two keys in onToggleField would have gone
    // undetected. Pin each one to the exact API field it must send.
    testWidgets('CW Tab toggle sends show_context_window', (tester) async {
      await pumpAgents(tester, [agent()]);
      await expandFirst(tester);

      await tapVisible(tester, toggleFinder('CW Tab'));

      expect(cb.calls, ['toggle:a1:{show_context_window: false}']);
    });

    testWidgets('Diary Tab toggle sends show_diary', (tester) async {
      await pumpAgents(tester, [agent()]);
      await expandFirst(tester);

      await tapVisible(tester, toggleFinder('Diary Tab'));

      expect(cb.calls, ['toggle:a1:{show_diary: false}']);
    });

    testWidgets('Time Tab toggle sends show_time', (tester) async {
      await pumpAgents(tester, [agent()]);
      await expandFirst(tester);

      await tapVisible(tester, toggleFinder('Time Tab'));

      expect(cb.calls, ['toggle:a1:{show_time: false}']);
    });

    testWidgets('pausing an active agent sends status paused', (tester) async {
      await pumpAgents(tester, [agent(status: 'active')]);
      await expandFirst(tester);

      expect(find.text('Pause Agent'), findsOneWidget);
      expect(tester.widget<Switch>(pauseToggleFinder()).value, isTrue);

      await tapVisible(tester, pauseToggleFinder());

      expect(cb.calls, ['toggle:a1:{status: paused}']);
    });

    testWidgets('resuming a paused agent sends status active', (tester) async {
      await pumpAgents(tester, [agent(status: 'paused')]);
      await expandFirst(tester);

      expect(find.text('Resume Agent'), findsOneWidget);
      expect(tester.widget<Switch>(pauseToggleFinder()).value, isFalse);

      await tapVisible(tester, pauseToggleFinder());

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
      await tapVisible(tester, find.widgetWithText(ActionChip, 'Diary'));

      expect(cb.calls, [
        'editCw:a1',
        'editPa:a1',
        'link:a1:backup=false',
        'link:a1:backup=true',
        'diary:a1',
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
