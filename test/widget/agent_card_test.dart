import 'package:cognithor_frontend/dashboard/agent_card.dart';
import 'package:cognithor_frontend/reuseable_widgets/status_indicator.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AgentRuntime runtimeFor({
  String status = 'active',
  String name = 'Alpha',
  String agentId = 'a1',
  String? modelRef = 'provider::model',
  int notes = 3,
  int diary = 2,
  int alarms = 1,
  int installedApps = 4,
  int enabledApps = 2,
  int contextWindow = 8192,
}) {
  return AgentRuntime(
    agent: AgentRecord(
      agentId: agentId,
      name: name,
      status: status,
      modelRef: modelRef,
      contextWindow: contextWindow,
    ),
    notesCount: notes,
    diaryCount: diary,
    alarmsCount: alarms,
    installedAppsCount: installedApps,
    enabledAppsCount: enabledApps,
  );
}

void main() {
  String? toggledId;
  String? toggledStatus;
  var taps = 0;
  var contextViews = 0;

  Future<void> pumpCard(
    WidgetTester tester, {
    required AgentRuntime runtime,
    bool withContextAction = true,
  }) async {
    toggledId = null;
    toggledStatus = null;
    taps = 0;
    contextViews = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AgentCard(
            runtime: runtime,
            onStatusChange: (id, status) {
              toggledId = id;
              toggledStatus = status;
            },
            onTap: () => taps++,
            onViewContext: withContextAction ? () => contextViews++ : null,
          ),
        ),
      ),
    );
  }

  group('AgentCard rendering', () {
    testWidgets('shows identity, counters and context window', (tester) async {
      await pumpCard(
        tester,
        runtime: runtimeFor(
          notes: 3,
          diary: 2,
          alarms: 1,
          installedApps: 4,
          enabledApps: 2,
          contextWindow: 8192,
        ),
      );

      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('ID: a1'), findsOneWidget);
      expect(find.text('provider — model'), findsOneWidget);
      expect(find.text('3'), findsOneWidget); // notes
      expect(find.text('2'), findsOneWidget); // diary
      expect(find.text('1'), findsOneWidget); // alarms
      expect(find.text('2/4'), findsOneWidget); // enabled/installed apps
      expect(find.text('CW: 8192'), findsOneWidget);
    });

    testWidgets('omits the model line when no model is linked',
        (tester) async {
      await pumpCard(tester, runtime: runtimeFor(modelRef: null));

      expect(find.text('provider — model'), findsNothing);
      expect(find.text('Alpha'), findsOneWidget);
    });

    testWidgets('maps known statuses to human labels and shows raw unknowns',
        (tester) async {
      await pumpCard(tester, runtime: runtimeFor(status: 'active'));
      expect(find.text('Active'), findsOneWidget);

      await pumpCard(tester, runtime: runtimeFor(status: 'paused'));
      expect(find.text('Paused'), findsOneWidget);

      await pumpCard(tester, runtime: runtimeFor(status: 'idle'));
      expect(find.text('Idle'), findsOneWidget);

      await pumpCard(tester, runtime: runtimeFor(status: 'maintenance'));
      expect(find.text('maintenance'), findsOneWidget);
    });

    testWidgets('status chip is themed, labelled and never colour-only',
        (tester) async {
      // Each backend status maps to a semantic tone; the dot and the label are
      // drawn in that tone's guaranteed-contrast on*Container role (not a
      // hardcoded Colors.green/red/orange/grey), and one Semantics node speaks
      // the status so screen readers are not left with a bare coloured dot.
      final cases = <(String, String, StatusTone)>[
        ('active', 'Active', StatusTone.success),
        ('paused', 'Paused', StatusTone.danger),
        ('idle', 'Idle', StatusTone.warning),
        ('maintenance', 'maintenance', StatusTone.neutral),
      ];

      for (final (status, label, tone) in cases) {
        await pumpCard(tester, runtime: runtimeFor(status: status));

        final colors = Theme.of(tester.element(find.byType(AgentCard))).colorScheme;
        final expected = tone.style(colors).foreground;

        final chip = tester.widget<StatusChip>(find.byType(StatusChip));
        expect(chip.tone, tone, reason: 'tone for $status');
        expect(chip.showDot, isTrue);

        // The circular decoration is the StatusChip dot; it and the label
        // share the same on*Container foreground, guaranteeing contrast on
        // the *Container fill in both light and dark schemes.
        final dot = tester.widget<DecoratedBox>(
          find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).shape == BoxShape.circle,
          ),
        );
        expect((dot.decoration as BoxDecoration).color, expected,
            reason: 'dot colour for $status');
        expect(tester.widget<Text>(find.text(label)).style!.color, expected,
            reason: 'label colour for $status');

        // Status is announced, not just coloured — the whole point of #26/#32.
        expect(find.bySemanticsLabel('Status: $label'), findsOneWidget,
            reason: 'semantics for $status');
      }
    });

    testWidgets('warns when no apps are installed', (tester) async {
      await pumpCard(tester, runtime: runtimeFor(installedApps: 0));
      expect(
        find.text('No apps installed — agent cannot execute commands'),
        findsOneWidget,
      );

      await pumpCard(tester, runtime: runtimeFor(installedApps: 1));
      expect(
        find.text('No apps installed — agent cannot execute commands'),
        findsNothing,
      );
    });
  });

  group('AgentCard actions', () {
    testWidgets('status menu reports the selected status', (tester) async {
      await pumpCard(tester, runtime: runtimeFor(status: 'active'));
      expect(find.byTooltip('Change status (Active)'), findsOneWidget);
      await tester.tap(find.byTooltip('Change status (Active)'));
      await tester.pumpAndSettle();
      await tester
          .tap(find.widgetWithText(PopupMenuItem<String>, 'Paused'));
      await tester.pump();
      expect(toggledId, 'a1');
      expect(toggledStatus, 'paused');

      await pumpCard(tester, runtime: runtimeFor(status: 'paused'));
      expect(find.byTooltip('Change status (Paused)'), findsOneWidget);
      await tester.tap(find.byTooltip('Change status (Paused)'));
      await tester.pumpAndSettle();
      await tester
          .tap(find.widgetWithText(PopupMenuItem<String>, 'Active'));
      await tester.pump();
      expect(toggledId, 'a1');
      expect(toggledStatus, 'active');
    });

    testWidgets('context action is present only when supplied', (tester) async {
      await pumpCard(tester, runtime: runtimeFor(), withContextAction: false);
      expect(find.byTooltip('View agent context'), findsNothing);

      await pumpCard(tester, runtime: runtimeFor(), withContextAction: true);
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await tester.pump();
      expect(contextViews, 1);
    });

    testWidgets('tapping the card reports a detail request', (tester) async {
      await pumpCard(tester, runtime: runtimeFor());
      await tester.tap(find.text('Alpha'));
      await tester.pump();
      expect(taps, 1);
    });
  });
}
