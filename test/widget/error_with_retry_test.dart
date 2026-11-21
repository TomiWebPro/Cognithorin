import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pumpError(
    WidgetTester tester, {
    required String message,
    VoidCallback? onRetry,
    String retryLabel = 'Retry',
    IconData icon = Icons.warning_amber_rounded,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ErrorWithRetry(
            message: message,
            onRetry: onRetry,
            retryLabel: retryLabel,
            icon: icon,
          ),
        ),
      ),
    );
  }

  testWidgets('renders the message and default icon', (tester) async {
    await pumpError(tester, message: 'Could not load agents');

    expect(find.text('Could not load agents'), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
  });

  testWidgets('omits the retry button when no callback is provided',
      (tester) async {
    await pumpError(tester, message: 'Fatal');

    expect(find.byType(FilledButton), findsNothing);
    expect(find.byIcon(Icons.refresh), findsNothing);
  });

  testWidgets('invokes the callback when Retry is tapped', (tester) async {
    var calls = 0;
    await pumpError(tester, message: 'Oops', onRetry: () => calls++);

    expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pump();

    expect(calls, 1);
  });

  testWidgets('supports a custom label and icon', (tester) async {
    await pumpError(
      tester,
      message: 'Timed out',
      onRetry: () {},
      retryLabel: 'Try Again',
      icon: Icons.cloud_off,
    );

    expect(find.widgetWithText(FilledButton, 'Try Again'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    expect(find.byIcon(Icons.cloud_off), findsOneWidget);
  });
}
