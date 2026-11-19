import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/setup_dialog.dart';
import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';

Widget _host(Widget child) => MaterialApp(home: child);

void main() {
  group('ErrorWithRetry', () {
    testWidgets('shows the message and invokes onRetry when tapped',
        (tester) async {
      var retries = 0;
      await tester.pumpWidget(_host(ErrorWithRetry(
        message: 'Could not load agents',
        onRetry: () => retries++,
      )));

      expect(find.text('Could not load agents'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(retries, 0);

      await tester.tap(find.byType(FilledButton));
      await tester.pump();

      expect(retries, 1);
    });

    testWidgets('hides the retry action when there is no callback',
        (tester) async {
      await tester.pumpWidget(
        _host(const ErrorWithRetry(message: 'Nothing to show')),
      );

      expect(find.text('Nothing to show'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
    });

    testWidgets('uses the supplied retry label and icon', (tester) async {
      await tester.pumpWidget(_host(ErrorWithRetry(
        message: 'Offline',
        icon: Icons.cloud_off,
        retryLabel: 'Try again',
        onRetry: () {},
      )));

      expect(find.byIcon(Icons.cloud_off), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
    });
  });

  group('SetupDialog', () {
    testWidgets('renders the connect form it wraps', (tester) async {
      await tester.pumpWidget(
        _host(const SetupDialog(child: Text('Connect form'))),
      );

      expect(find.text('Connect form'), findsOneWidget);
    });

    testWidgets('block back navigation while setup is required',
        (tester) async {
      await tester.pumpWidget(
        _host(const SetupDialog(child: Text('Connect form'))),
      );

      final scope = tester.widget<PopScope>(find.byType(PopScope));
      expect(scope.canPop, isFalse);
    });
  });

  group('Loading placeholders', () {
    testWidgets('ShimmerWidget respects the requested size', (tester) async {
      await tester.pumpWidget(_host(const Center(
        child: ShimmerWidget(width: 120, height: 30, borderRadius: 12),
      )));

      final shimmer = tester.widget<ShimmerWidget>(find.byType(ShimmerWidget));
      expect(shimmer.width, 120);
      expect(shimmer.height, 30);
      expect(shimmer.borderRadius, 12);

      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
    });

    testWidgets('DashboardShimmer lays out four agent placeholders',
        (tester) async {
      await tester.pumpWidget(_host(const DashboardShimmer()));

      expect(find.byType(Card), findsNWidgets(4));
      expect(find.byType(ShimmerWidget), findsWidgets);

      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    });

    testWidgets('SettingsShimmer renders shimmer blocks', (tester) async {
      await tester.pumpWidget(_host(const SettingsShimmer()));

      expect(find.byType(ShimmerWidget), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });
}
