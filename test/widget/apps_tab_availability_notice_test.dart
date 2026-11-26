import 'package:cognithor_frontend/capabilities/browser/availability_impact.dart';
import 'package:cognithor_frontend/capabilities/browser/availability_notice.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/settings/app_form_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AppRecord existing({bool available = true}) => AppRecord(
        appId: 'weather',
        name: 'Weather',
        isAvailable: available,
      );

  Future<void> pumpForm(
    WidgetTester tester, {
    AppRecord? existingRecord,
  }) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppFormScreen(
            existing: existingRecord,
            appService: AppService(ApiClient()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('AvailabilityNotice', () {
    testWidgets('states the consequence for the current flag and keeps the '
        'backend gap one tooltip away', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AvailabilityNotice(
                impact: AvailabilityImpact(available: true)),
          ),
        ),
      );

      expect(find.text(AvailabilityImpact.withdrawNotice), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) =>
            w is Tooltip && w.message == AvailabilityImpact.backendGap),
        findsOneWidget,
      );
    });
  });

  group('app edit form availability', () {
    testWidgets('editing an app explains the available switch blast radius '
        'and follows the toggle', (tester) async {
      await pumpForm(tester, existingRecord: existing());

      expect(find.text('Available'), findsOneWidget);
      expect(find.text(AvailabilityImpact.withdrawNotice), findsOneWidget);

      await tester.tap(find.widgetWithText(SwitchListTile, 'Available'));
      await tester.pumpAndSettle();

      expect(find.text(AvailabilityImpact.restoreNotice), findsOneWidget);
      expect(find.text(AvailabilityImpact.withdrawNotice), findsNothing);
    });

    testWidgets('registering a new app has no availability switch to explain',
        (tester) async {
      await pumpForm(tester);

      expect(find.text('Available'), findsNothing);
      expect(find.byType(AvailabilityNotice), findsNothing);
    });
  });
}
