/// The needs-configuration condition must read the same in every state view.
/// This notice is rendered both in the catalog row and in the Enabled Apps card,
/// so the live-world view cannot let an auto-enabled app with missing required
/// settings masquerade as healthy. These tests pin that it shows only declared
/// field keys, carries the honest backend-gap explanation in its tooltip, and
/// renders nothing when there is no condition to report. No stored value is
/// echoed.
library;

import 'package:cognithor_frontend/capabilities/browser/config_readiness.dart';
import 'package:cognithor_frontend/capabilities/browser/config_readiness_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pumpNotice(
    WidgetTester tester, {
    required ConfigReadiness readiness,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ConfigReadinessNotice(readiness: readiness)),
      ),
    );
  }

  testWidgets('a missing required field shows only its key with the gap '
      'explanation in a tooltip', (tester) async {
    const readiness = ConfigReadiness(
      missingFields: <String>['api_key'],
      declaredRequiredFields: 1,
      schemaReadable: true,
    );
    await pumpNotice(tester, readiness: readiness);

    expect(find.text('Needs configuration: api_key'), findsOneWidget);
    final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
    expect(tooltip.message, contains(ConfigReadiness.missingConfigNotice));
    expect(tooltip.message, contains('api_key'));
    expect(tooltip.message, isNot(contains('secret-value')));
  });

  testWidgets('no missing field renders nothing at all', (tester) async {
    await pumpNotice(
      tester,
      readiness: const ConfigReadiness(
        missingFields: <String>[],
        declaredRequiredFields: 2,
        schemaReadable: true,
      ),
    );

    expect(find.byType(Tooltip), findsNothing);
    expect(find.textContaining('Needs configuration'), findsNothing);
  });

  testWidgets('an unreadable schema is silent rather than a guessed verdict', (
    tester,
  ) async {
    await pumpNotice(
      tester,
      readiness: const ConfigReadiness(
        missingFields: <String>[],
        declaredRequiredFields: 0,
        schemaReadable: false,
      ),
    );

    expect(find.byType(Tooltip), findsNothing);
    expect(find.textContaining('Needs configuration'), findsNothing);
  });
}
