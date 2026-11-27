/// The collapsed catalog row is the scannable lifecycle view. Needs-
/// configuration must be readable there too, because this backend can show an
/// "Enabled" row whose manifest still declares a required field with no value.
/// These tests pin the chip to the same read-only observation as the expanded
/// note: compact count, full explanation in the tooltip, no echoed values, no
/// invented validated state.
library;

import 'package:cognithor_frontend/capabilities/browser/config_readiness.dart';
import 'package:cognithor_frontend/capabilities/browser/config_readiness_chip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pumpChip(WidgetTester tester, ConfigReadiness readiness) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Center(child: ConfigReadinessChip(readiness: readiness))),
    ));
    await tester.pump();
  }

  Future<void> pumpText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.pump();
  }

  testWidgets('a missing required field renders a compact count and explains '
      'the backend gap in its tooltip', (tester) async {
    final readiness = ConfigReadiness(
      missingFields: const ['api_key', 'smtp_password'],
      declaredRequiredFields: 2,
      schemaReadable: true,
    );
    await pumpChip(tester, readiness);

    expect(find.text('Needs config (2)'), findsOneWidget);
    // Neither the count label nor the tooltip may echo stored values, and the
    // tooltip must state that the backend validates nothing.
    expect(find.textContaining('api_key'), findsNothing);
    expect(find.textContaining('smtp_password'), findsNothing);
    final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
    expect(tooltip.message, contains(ConfigReadiness.missingConfigNotice));
    expect(tooltip.message, contains('api_key'));
    expect(tooltip.message, contains('smtp_password'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('no missing fields renders nothing, not an empty chip',
      (tester) async {
    await pumpChip(
      tester,
      const ConfigReadiness(
        missingFields: <String>[],
        declaredRequiredFields: 1,
        schemaReadable: true,
      ),
    );

    expect(find.byType(Tooltip), findsNothing);
    expect(find.byType(ConfigReadinessChip), findsOneWidget);
    expect(find.textContaining('Needs config'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long label ellipsises instead of overflowing a narrow row',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(240, 400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final readiness = ConfigReadiness(
      missingFields: List.generate(30, (i) => 'field_$i'),
      declaredRequiredFields: 30,
      schemaReadable: true,
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: Row(children: [
            const Flexible(child: Text('weather v1')),
            const SizedBox(width: 8),
            Flexible(child: ConfigReadinessChip(readiness: readiness)),
          ]),
        ),
      ),
    ));
    await tester.pump();

    await pumpText(tester, 'Needs config (30)');
    expect(tester.takeException(), isNull);
  });
}
