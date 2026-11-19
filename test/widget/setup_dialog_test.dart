import 'package:cognithor_frontend/reuseable_widgets/setup_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The SetupDialog is the shell that hosts onboarding (see main.dart). It must
/// trap system back so the user cannot dismiss setup halfway through, and it
/// has a fixed layout contract. None of that was covered before.
void main() {
  Widget shell(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets('renders its child', (tester) async {
    await tester.pumpWidget(shell(const SetupDialog(child: Text('setup-body'))));
    await tester.pump();

    expect(find.text('setup-body'), findsOneWidget);
  });

  testWidgets('wraps its route in a non-poppable PopScope', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const Scaffold(
                    body: SetupDialog(child: Text('setup-route')),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('setup-route'), findsOneWidget);

    final scope = tester.widget<PopScope>(find.byType(PopScope));
    expect(scope.canPop, isFalse);
    expect(find.text('setup-route'), findsOneWidget);
  });

  testWidgets('lays out a 440px card on a black scrim', (tester) async {
    await tester.pumpWidget(shell(const SetupDialog(child: SizedBox())));
    await tester.pump();

    final constrained = tester.widget<ConstrainedBox>(
      find.ancestor(
        of: find.byType(Card),
        matching: find.byType(ConstrainedBox),
      ),
    );
    expect(constrained.constraints.maxWidth, 440);

    final scrim = tester.widget<Material>(
      find.byWidgetPredicate((w) => w is Material && w.color == Colors.black54),
    );
    expect(scrim.color, Colors.black54);

    final card = tester.widget<Card>(find.byType(Card));
    expect(card.margin, const EdgeInsets.all(24));
    expect(card.elevation, 12);
    expect(card.shape, isA<RoundedRectangleBorder>());
    expect(
      (card.shape as RoundedRectangleBorder).borderRadius,
      BorderRadius.circular(16),
    );
  });
}
