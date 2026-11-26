/// Regression coverage for UX-REVIEW #90: the AgentCard's detail tap target
/// must not wrap its own icon actions.
///
/// The card used to put one `InkWell(onTap:)` around the *entire* card, so the
/// accessibility node that opened the agent detail also contained the "View
/// agent context" and "Change status" buttons. Screen readers saw one big
/// button whose label folded in every card value, with two more buttons nested
/// inside it — ambiguous, double-nested tap/semantics targets. The detail tap
/// is now scoped to the header only, leaving the icon actions as independent
/// siblings. Pure widget test over an isolated card; no services or network.
library;

import 'package:cognithor_frontend/dashboard/agent_card.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

AgentRuntime _runtime() => AgentRuntime(
  agent: AgentRecord(
    agentId: 'a1',
    name: 'Alpha',
    status: 'active',
    contextWindow: 8192,
  ),
  notesCount: 3,
  diaryCount: 2,
  alarmsCount: 1,
  installedAppsCount: 4,
  enabledAppsCount: 2,
);

Widget _card({
  required VoidCallback onTap,
  required VoidCallback onViewContext,
}) => MaterialApp(
  home: Scaffold(
    body: AgentCard(
      runtime: _runtime(),
      onStatusChange: (_, _) {},
      onTap: onTap,
      onViewContext: onViewContext,
    ),
  ),
);

List<SemanticsNode> _descendants(SemanticsNode node) {
  final result = <SemanticsNode>[];
  void visit(SemanticsNode current) {
    current.visitChildren((child) {
      result.add(child);
      visit(child);
      return true;
    });
  }

  visit(node);
  return result;
}

bool _isDescendantOf(SemanticsNode node, SemanticsNode ancestor) {
  var parent = node.parent;
  while (parent != null) {
    if (parent.id == ancestor.id) return true;
    parent = parent.parent;
  }
  return false;
}

void main() {
  testWidgets(
    'detail tap is scoped to the header and icon actions are not nested '
    'inside it',
    (tester) async {
      var taps = 0;
      var contextViews = 0;
      await tester.pumpWidget(
        _card(onTap: () => taps++, onViewContext: () => contextViews++),
      );
      final handle = tester.ensureSemantics();

      // The test binding's view owns a pipeline owner distinct from the
      // binding-level `rootPipelineOwner`; read the semantics owner off it.
      final root = RendererBinding
          .instance
          .renderViews
          .single
          .owner!
          .semanticsOwner!
          .rootSemanticsNode!;
      final nodes = _descendants(root);

      // One concise, labelled button opens the detail; the whole card's text is
      // no longer folded into a single oversized action (#90).
      final detailNodes = nodes
          .where((n) => n.label.contains('Alpha'))
          .toList();
      expect(detailNodes, hasLength(1));
      final detail = detailNodes.single;
      expect(detail.flagsCollection.isButton, isTrue);
      expect(detail.label, 'Agent Alpha, Active');
      expect(detail.label, isNot(contains('ID:')));
      expect(detail.label, isNot(contains('Notes:')));
      expect(detail.label, isNot(contains('Apps enabled:')));

      // Both icon actions are still real, individually reachable buttons ...
      final actionButtons = nodes
          .where((n) => n.flagsCollection.isButton && n.id != detail.id)
          .toList();
      expect(actionButtons, hasLength(2));
      // ... but neither is a child of the detail tap target's node.
      for (final action in actionButtons) {
        expect(action.parent?.id, isNot(detail.id));
        expect(_isDescendantOf(action, detail), isFalse);
      }

      // The actions still behave independently: the context button must not
      // also fire the card's detail callback.
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await tester.pump();
      expect(contextViews, 1);
      expect(taps, 0);

      await tester.tap(find.text('Alpha'));
      await tester.pump();
      expect(taps, 1);

      handle.dispose();
    },
  );
}
