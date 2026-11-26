import 'package:cognithor_frontend/dashboard/agent_card.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// UX-REVIEW #466 (theme-token adoption): the primary dashboard card used to
/// supply a local `RoundedRectangleBorder(borderRadius: 16)` with no `side`.
/// `Card.build` resolves `shape ?? cardTheme.shape ?? defaults.shape`, so that
/// local shape completely shadowed the themed `CardTheme.shape` — the
/// `outlineVariant` outline (and the grouping cue it gives an elevation-free
/// `surfaceContainerLow` card) never reached the dashboard's primary cards,
/// worst in dark mode. The theme's shape uses `AppSpacing.radiusLg`, which is
/// exactly 16 — the same corner radius as before — so dropping the override is
/// geometry-for-geometry identical and simply lets the themed outline through.
///
/// These assertions fail on the pre-fix card (whose local `shape` was a
/// borderless `RoundedRectangleBorder`): [Card.shape] would be non-null and the
/// card's effective shape would carry no `outlineVariant` side.
void main() {
  AgentRuntime runtime() => AgentRuntime(
        agent: AgentRecord(
          agentId: 'a1',
          name: 'Alpha',
          status: 'active',
          contextWindow: 8192,
        ),
        notesCount: 0,
        diaryCount: 0,
        alarmsCount: 0,
        installedAppsCount: 1,
        enabledAppsCount: 1,
      );

  Future<void> pumpCard(WidgetTester tester, ThemeData theme) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: AgentCard(
            runtime: runtime(),
            onStatusChange: (_, _) {},
            onTap: () {},
          ),
        ),
      ),
    );
    // Settle MaterialApp's theme cross-fade so a theme switch in one test does
    // not read a mid-animation colour.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  for (final entry in {'light': AppTheme.light, 'dark': AppTheme.dark}.entries) {
    testWidgets('AgentCard inherits the themed card outline in ${entry.key}',
        (tester) async {
      final theme = entry.value;
      await pumpCard(tester, theme);

      final card = tester.widget<Card>(find.byType(Card));
      // No local shape override: the card resolves its shape from the theme.
      // (Pre-fix this was a borderless RoundedRectangleBorder.)
      expect(card.shape, isNull,
          reason: 'AgentCard must not shadow CardTheme.shape locally');

      final themedShape = theme.cardTheme.shape;
      expect(themedShape, isA<RoundedRectangleBorder>());
      final rounded = themedShape as RoundedRectangleBorder;
      expect(rounded.side.color, theme.colorScheme.outlineVariant,
          reason: 'themed card outline must be scheme-derived');
      expect(rounded.side.width, greaterThan(0),
          reason: 'themed outline must be visible');
      expect(rounded.borderRadius,
          BorderRadius.all(Radius.circular(AppSpacing.radiusLg)),
          reason: 'dropping the local shape preserves the 16dp radius');

      // The card element is under a Theme that actually resolves that shape.
      final cardThemeFromContext =
          Theme.of(tester.element(find.byType(Card))).cardTheme;
      expect(cardThemeFromContext.shape, themedShape);
    });
  }
}
