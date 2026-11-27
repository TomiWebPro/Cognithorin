/// Regression coverage for the AgentCard status presentation fix.
///
/// The header used to draw a bare coloured dot plus a chip whose text was the
/// same colour as its own 0.12-alpha tint (contrast failure in dark mode), with
/// no semantics label — status was conveyed by colour alone. It now uses the
/// shared [StatusChip] with a semantic [StatusTone], so the foreground/container
/// pair comes from the active [ColorScheme] and one Semantics node speaks the
/// status. These are pure widget tests over both [AppTheme] brightnesses; no
/// services or network.
library;

import 'package:cognithor_frontend/dashboard/agent_card.dart';
import 'package:cognithor_frontend/reuseable_widgets/status_indicator.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AgentRuntime _cardRuntime(String status) => AgentRuntime(
      agent: AgentRecord(
        agentId: 'a1',
        name: 'Alpha',
        status: status,
        contextWindow: 8192,
      ),
      notesCount: 0,
      diaryCount: 0,
      alarmsCount: 0,
      installedAppsCount: 1,
      enabledAppsCount: 1,
    );

Widget _card(String status) => AgentCard(
      runtime: _cardRuntime(status),
      onStatusChange: (_, _) {},
      onTap: () {},
    );

/// The `StatusChip` fill is the Container with a rounded-rectangle decoration
/// inside the chip (the dot is the circular one).
Container _chipFill(WidgetTester tester) => tester.widget<Container>(
      find.descendant(
        of: find.byType(StatusChip),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).borderRadius != null,
        ),
      ),
    );

void main() {
  group('AgentCard status is accessible and theme-driven', () {
    testWidgets('announces the status and uses guaranteed-contrast scheme '
        'roles in both brightnesses', (tester) async {
      for (final theme in <ThemeData>[AppTheme.light, AppTheme.dark]) {
        await tester.pumpWidget(
          MaterialApp(theme: theme, home: Scaffold(body: _card('active'))),
        );

        final colors = Theme.of(tester.element(find.byType(AgentCard))).colorScheme;

        // Status is spoken, not only coloured.
        expect(find.bySemanticsLabel('Status: Active'), findsOneWidget);

        final chip = tester.widget<StatusChip>(find.byType(StatusChip));
        expect(chip.tone, StatusTone.success);
        expect(chip.showDot, isTrue);

        // The fill derives from the scheme's success container role and the
        // dot/label from its guaranteed-contrast on*Container role — never a
        // raw `Colors.green` painted on a same-hue tint.
        final fill = (_chipFill(tester).decoration! as BoxDecoration).color!;
        expect(fill, colors.successContainer);

        final dot = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byType(StatusChip),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).shape == BoxShape.circle,
            ),
          ),
        );
        expect((dot.decoration as BoxDecoration).color,
            colors.onSuccessContainer);
      }
    });

    testWidgets('status menu glyph colour follows the scheme, not a literal',
        (tester) async {
      for (final theme in <ThemeData>[AppTheme.light, AppTheme.dark]) {
        await tester.pumpWidget(
          MaterialApp(theme: theme, home: Scaffold(body: _card('paused'))),
        );
        final colors = Theme.of(tester.element(find.byType(AgentCard))).colorScheme;
        final glyph = tester.widget<Icon>(find.byIcon(Icons.pause_circle)).color!;
        // Resolved from the active scheme's danger role, never the old raw
        // `Colors.red` literal (which does not track the theme).
        expect(glyph, colors.danger);
        expect(glyph, isNot(Colors.red));
      }
    });
  });
}
