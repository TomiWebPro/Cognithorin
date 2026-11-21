/// Pixel-level locks for the two stable, animation-free reusable widgets.
///
/// Their behavior (message, callback invocation, non-poppable route, 440px
/// card) is already asserted in `test/widget/error_with_retry_test.dart` and
/// `test/widget/setup_dialog_test.dart`. These goldens add the one thing those
/// widget tests cannot express: the rendered shell — icon, colours, padding,
/// spacing and scrim — so an accidental styling regression is caught.
///
/// Both widgets are deliberately chosen because they are stateless and have no
/// animation or clock dependency, so the pixels are deterministic. The shimmer
/// and dashboard are excluded for exactly the opposite reason.
///
/// Hermetic and fast: no network, no plugins, no real timers. Under the
/// headless test font the message strings render as empty glyph boxes; that is
/// expected and is precisely why the goldens lock geometry/colour, not copy.
library;

import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/setup_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void _noop() {}

/// A fixed theme and surface so the goldens are reproducible across runs.
Widget _frame(Widget child) => MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: Scaffold(body: child),
    );

Future<void> _pumpGolden(WidgetTester tester, Widget child) async {
  await tester.binding.setSurfaceSize(const Size(400, 320));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(_frame(child));
  await tester.pump();
}

void main() {
  testWidgets('ErrorWithRetry with a retry button', (tester) async {
    await _pumpGolden(
      tester,
      ErrorWithRetry(
        message: 'Could not load agents',
        onRetry: _noop,
      ),
    );
    await expectLater(
      find.byType(ErrorWithRetry),
      matchesGoldenFile('error_with_retry_with_retry.png'),
    );
  });

  testWidgets('ErrorWithRetry without a retry button', (tester) async {
    await _pumpGolden(
      tester,
      const ErrorWithRetry(message: 'Fatal configuration error'),
    );
    await expectLater(
      find.byType(ErrorWithRetry),
      matchesGoldenFile('error_with_retry_no_retry.png'),
    );
  });

  testWidgets('SetupDialog card on its scrim', (tester) async {
    await _pumpGolden(
      tester,
      const SetupDialog(
        child: SizedBox(
          height: 120,
          child: Center(child: Text('setup-body')),
        ),
      ),
    );
    await expectLater(
      find.byType(SetupDialog),
      matchesGoldenFile('setup_dialog.png'),
    );
  });
}
