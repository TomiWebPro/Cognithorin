import 'package:cognithor_frontend/dashboard/agent_card.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'agent_card_test.dart' as base show runtimeFor;

/// Backends are self-hosted and versioned independently of this client. The
/// dashboard status chip shows the human label for known statuses and the raw
/// backend string otherwise. This file locks how the card behaves when that
/// string drifts — in particular that long, unbreakable values stay bounded
/// inside the header Row. All cases are pure widget tests (no services, no
/// network).

AgentRuntime _runtimeWithStatus(String status) =>
    base.runtimeFor(status: status, name: 'Alpha');

/// Pumps [card] while collecting any [FlutterError] raised during layout.
///
/// A RenderFlex overflow is reported through `FlutterError.reportError`, which
/// the test binding normally turns into a test failure. Routing it to a local
/// collector lets a tripwire assert the overflow *happened* without failing;
/// the binding's handler is restored immediately afterwards so this capture
/// can never leak into another test.
Future<List<FlutterErrorDetails>> _pumpCapturingLayoutErrors(
  WidgetTester tester,
  Widget card,
) async {
  final collected = <FlutterErrorDetails>[];
  final previous = FlutterError.onError;
  FlutterError.onError = collected.add;
  try {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: card)));
  } finally {
    FlutterError.onError = previous;
  }
  return collected;
}

Widget _card(String status) => AgentCard(
      runtime: _runtimeWithStatus(status),
      onStatusChange: (_, _) {},
      onTap: () {},
    );

bool _isOverflow(FlutterErrorDetails details) =>
    details.exceptionAsString().contains('overflowed by');

void main() {
  group('AgentCard status chip under backend status drift', () {
    testWidgets('a short unknown status is shown verbatim without overflow',
        (tester) async {
      final errors = await _pumpCapturingLayoutErrors(tester, _card('drifting'));

      expect(find.text('drifting'), findsOneWidget);
      expect(errors.where(_isOverflow), isEmpty);
    });

    /// The header chip is now bounded (maxWidth 120 + ellipsis), so even a
    /// long unbreakable backend status renders its full value in the chip
    /// without overflowing the header Row.
    testWidgets('a long unbreakable unknown status is shown verbatim without '
        'overflow', (tester) async {
      const status =
          'maintenance_mode_requires_an_immediate_restart_and_a_full_'
          'system_verification_before_any_agent_can_resume_operations_again';

      final errors = await _pumpCapturingLayoutErrors(tester, _card(status));

      expect(find.text(status), findsOneWidget);
      expect(errors.where(_isOverflow), isEmpty);
    });

    /// Boundary for the tripwire above: Text soft-wraps on spaces, so a long
    /// *breakable* status has a small max intrinsic width, keeps the chip narrow
    /// and never overflows. This pins the trigger to unbreakable length rather
    /// to "any unknown status", so a future fix cannot be mistaken for a
    /// regression simply because a long status renders.
    testWidgets('a long status containing spaces wraps and does not overflow',
        (tester) async {
      const status = 'maintenance mode requires an immediate restart now';

      final errors = await _pumpCapturingLayoutErrors(tester, _card(status));

      expect(find.text(status), findsOneWidget);
      expect(errors.where(_isOverflow), isEmpty);
    });
  });
}
