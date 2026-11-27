/// Regression coverage for the AgentCard "no usable apps" warning banner.
///
/// The banner used to be a hand-rolled amber `Container`: `Colors.amber.shade800`
/// text on a 0.15-alpha amber tint (contrast failure in dark mode), a raw
/// `fontSize: 12` that ignored text scaling, a decorative icon left in the
/// semantics tree, and no live region — so a warning that appeared after a
/// background refresh was never announced (UX-REVIEW #31/#310). It now uses the
/// shared [StatusBanner], which resolves guaranteed-contrast `on*Container` /
/// `*Container` roles from the ambient scheme and speaks the message exactly
/// once as a tone-prefixed live region.
///
/// Pure widget tests over both [AppTheme] brightnesses; no services, network,
/// timers or golden files.
library;

import 'package:cognithor_frontend/dashboard/agent_card.dart';
import 'package:cognithor_frontend/reuseable_widgets/status_banner.dart';
import 'package:cognithor_frontend/reuseable_widgets/status_indicator.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AgentRuntime _runtime({
  required int installedApps,
  required int enabledApps,
}) =>
    AgentRuntime(
      agent: AgentRecord(
        agentId: 'a1',
        name: 'Alpha',
        status: 'active',
        contextWindow: 8192,
      ),
      notesCount: 0,
      diaryCount: 0,
      alarmsCount: 0,
      installedAppsCount: installedApps,
      enabledAppsCount: enabledApps,
    );

Future<void> _pumpCard(
  WidgetTester tester, {
  required ThemeData theme,
  required AgentRuntime runtime,
}) =>
    tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(body: AgentCard(
          runtime: runtime,
          onStatusChange: (_, _) {},
          onTap: () {},
        )),
      ),
    );

void main() {
  group('AgentCard no-usable-apps warning', () {
    testWidgets('is a themed, guaranteed-contrast live region in both '
        'brightnesses', (tester) async {
      for (final theme in <ThemeData>[AppTheme.light, AppTheme.dark]) {
        await _pumpCard(
          tester,
          theme: theme,
          runtime: _runtime(installedApps: 0, enabledApps: 0),
        );
        final colors = Theme.of(tester.element(find.byType(AgentCard))).colorScheme;
        const message = 'No apps installed — agent cannot execute commands';

        final banner = tester.widget<StatusBanner>(find.byType(StatusBanner));
        expect(banner.message, message);
        expect(banner.tone, StatusTone.warning);
        expect(banner.busy, isFalse);

        // The message is spoken once, with the tone prefixed so the warning
        // is never conveyed by colour (or a stray "warning" icon) alone.
        expect(
          find.bySemanticsLabel('Warning: $message'),
          findsOneWidget,
        );
        final semantics = tester.widget<Semantics>(
          find.descendant(
            of: find.byType(StatusBanner),
            matching: find.byType(Semantics),
          ).first,
        );
        expect(semantics.properties.liveRegion, isTrue);

        // Colours derive from the scheme's warning roles in *both* themes —
        // never the old hardcoded amber tint/foreground.
        final fill = tester.widget<Container>(
          find.descendant(
            of: find.byType(StatusBanner),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).borderRadius != null,
            ),
          ),
        );
        expect((fill.decoration! as BoxDecoration).color, colors.warningContainer);
        expect(tester.widget<Text>(find.text(message)).style!.color,
            colors.onWarningContainer);
        expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      }
    });

    testWidgets('announces the all-apps-disabled dead-end too', (tester) async {
      await _pumpCard(
        tester,
        theme: AppTheme.light,
        runtime: _runtime(installedApps: 2, enabledApps: 0),
      );
      expect(
        find.bySemanticsLabel(
          'Warning: All apps are disabled — agent cannot execute commands',
        ),
        findsOneWidget,
      );
    });

    testWidgets('renders no warning when at least one app is enabled',
        (tester) async {
      await _pumpCard(
        tester,
        theme: AppTheme.light,
        runtime: _runtime(installedApps: 2, enabledApps: 1),
      );
      expect(find.byType(StatusBanner), findsNothing);
    });
  });
}
