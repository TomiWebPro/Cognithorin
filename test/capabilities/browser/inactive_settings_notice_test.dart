/// The settings form must state that a disabled capability's values are stored
/// but inactive, while staying editable. These widget tests pin that the notice
/// is silent for an active state, shows the short label plus the apply-timing
/// gap for an inactive one, and never offers a control that cannot work.
library;

import 'package:cognithor_frontend/capabilities/browser/inactive_settings_notice.dart';
import 'package:cognithor_frontend/capabilities/browser/settings_apply_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pumpNotice(
    WidgetTester tester, {
    required SettingsApplyState state,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: InactiveSettingsNotice(state: state)),
      ),
    );
  }

  testWidgets('an active setting renders nothing', (tester) async {
    await pumpNotice(tester, state: SettingsApplyState.active);

    expect(find.byType(Tooltip), findsNothing);
    expect(find.textContaining('do not apply'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an inactive setting is explained with the backend gap one '
      'tooltip away', (tester) async {
    const state = SettingsApplyState(
      inactive: true,
      reason: 'Installed but disabled — its tool surface is inactive.',
      canEnable: true,
    );
    await pumpNotice(tester, state: state);

    expect(find.text(SettingsApplyState.inactiveNotice), findsOneWidget);
    expect(find.text(SettingsApplyState.applyTimingGap), findsOneWidget);
    expect(find.text(SettingsApplyState.cannotEnableNotice), findsNothing);

    final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
    expect(tooltip.message, contains(state.reason));
    expect(tooltip.message, contains(SettingsApplyState.applyTimingGap));

    // The notice is informational: no button or switch that could act is
    // rendered here, so it can never be a dead action.
    expect(find.byType(ButtonStyleButton), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an inactive capability that cannot be enabled never suggests '
      'a dead action', (tester) async {
    const state = SettingsApplyState(
      inactive: true,
      reason: 'App is unavailable in the registry. Its installation and '
          'history remain, but it cannot be enabled.',
    );
    await pumpNotice(tester, state: state);

    expect(find.text(SettingsApplyState.cannotEnableNotice), findsOneWidget);
    expect(find.textContaining('Enable it'), findsNothing);
    final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
    expect(tooltip.message, contains('cannot be enabled'));
    expect(tester.takeException(), isNull);
  });
}
