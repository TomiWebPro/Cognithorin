import 'package:cognithor_frontend/capabilities/browser/no_settings_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pumpDialog(WidgetTester tester, {required bool hasConfig}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => NoSettingsDialog(
                    appName: 'Weather',
                    agentName: 'Alpha',
                    hasStoredConfig: hasConfig,
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('an installation with no stored config is explained',
      (tester) async {
    await pumpDialog(tester, hasConfig: false);

    expect(find.text('Settings for Weather'), findsOneWidget);
    expect(find.textContaining(NoSettingsDialog.noFieldsNotice), findsOneWidget);
    expect(find.textContaining(NoSettingsDialog.emptyConfigNotice),
        findsOneWidget);
    expect(find.textContaining(NoSettingsDialog.storedConfigNotice),
        findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a stored config is reported without echoing its values',
      (tester) async {
    await pumpDialog(tester, hasConfig: true);

    expect(find.textContaining(NoSettingsDialog.storedConfigNotice),
        findsOneWidget);
    expect(find.textContaining(NoSettingsDialog.emptyConfigNotice),
        findsNothing);

    await tester.tap(find.widgetWithText(TextButton, 'Close'));
    await tester.pumpAndSettle();
    expect(find.text('Settings for Weather'), findsNothing);
  });
}
