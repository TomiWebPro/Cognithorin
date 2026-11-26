import 'package:cognithor_frontend/capabilities/browser/capability_lifecycle.dart';
import 'package:cognithor_frontend/capabilities/browser/capability_state_chip.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final app = AppRecord(appId: 'weather', name: 'Weather');

  Future<void> pumpChip(WidgetTester tester, CapabilityLifecycle life) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Center(child: CapabilityStateChip(lifecycle: life))),
    ));
  }

  testWidgets('shows the one truthful state label', (tester) async {
    await pumpChip(
      tester,
      resolveCapabilityLifecycle(app, null),
    );

    expect(find.text('Available'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the full reason one tooltip away', (tester) async {
    final life = resolveCapabilityLifecycle(
      app,
      AgentAppRecord(agentId: 'a1', appId: 'weather', isEnabled: false),
    );
    await pumpChip(tester, life);

    final chip = tester.widget<CapabilityStateChip>(
      find.byType(CapabilityStateChip),
    );
    expect(chip.lifecycle, same(life));

    final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
    expect(tooltip.message, life.reason);
    expect(tooltip.message, contains('disabled'));

    await tester.longPress(find.byType(CapabilityStateChip));
    await tester.pump();
    expect(find.text(life.reason), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unavailable and enabled states are colour-coded distinctly',
      (tester) async {
    await pumpChip(
      tester,
      resolveCapabilityLifecycle(
        AppRecord(appId: 'weather', name: 'Weather', isAvailable: false),
        null,
      ),
    );
    final unavailableColor = CapabilityStateChip.stateColor(
      tester.element(find.byType(CapabilityStateChip)),
      tester.widget<CapabilityStateChip>(find.byType(CapabilityStateChip)).lifecycle,
    );
    expect(
      unavailableColor,
      Theme.of(tester.element(find.byType(CapabilityStateChip)))
          .colorScheme
          .error,
    );

    await pumpChip(
      tester,
      resolveCapabilityLifecycle(
        app,
        AgentAppRecord(agentId: 'a1', appId: 'weather', isEnabled: true),
      ),
    );
    final enabledColor = CapabilityStateChip.stateColor(
      tester.element(find.byType(CapabilityStateChip)),
      tester.widget<CapabilityStateChip>(find.byType(CapabilityStateChip)).lifecycle,
    );
    expect(enabledColor, isNot(unavailableColor));
    expect(tester.takeException(), isNull);
  });
}
