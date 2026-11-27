import 'package:cognithor_frontend/dashboard/agent_card.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// UX-REVIEW #81/#303/#455 (theme-token adoption): the two metadata lines on
/// the agent card used to bypass the text theme — the model reference pinned a
/// raw `fontSize: 12` with no line cap, and the context-window line painted
/// itself in `colorScheme.outline` (a border role that fails text contrast) at
/// a raw `fontSize: 11`. This locks the corrected contract: both lines inherit
/// the themed `bodySmall` size, the CW metadata uses the surface-text role, and
/// a long model key is clipped to one ellipsised line instead of wrapping.
void main() {
  AgentRuntime runtimeFor(String? modelRef) => AgentRuntime(
        agent: AgentRecord(
          agentId: 'a1',
          name: 'Alpha',
          status: 'active',
          modelRef: modelRef,
          contextWindow: 8192,
        ),
        notesCount: 3,
        diaryCount: 2,
        alarmsCount: 1,
        installedAppsCount: 4,
        enabledAppsCount: 2,
      );

  Future<ThemeData> pumpCard(
    WidgetTester tester, {
    required ThemeData theme,
    String? modelRef = 'provider::model',
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: AgentCard(
            runtime: runtimeFor(modelRef),
            onStatusChange: (_, _) {},
            onTap: () {},
          ),
        ),
      ),
    );
    // MaterialApp cross-fades a changed `theme` via AnimatedTheme; settle so a
    // theme switch in the same test does not read a mid-animation colour.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    return theme;
  }

  testWidgets('CW metadata uses onSurfaceVariant and the themed bodySmall size',
      (tester) async {
    final theme = await pumpCard(tester, theme: AppTheme.light);

    final cw = tester.widget<Text>(find.text('CW: 8192'));
    expect(cw.style?.color, theme.colorScheme.onSurfaceVariant,
        reason: 'a border/divider role (outline) is not a text colour');
    expect(cw.style?.fontSize, theme.textTheme.bodySmall?.fontSize,
        reason: 'the raw fontSize: 11 must not override the bodySmall token');
  });

  testWidgets('CW metadata colour follows the ambient dark theme',
      (tester) async {
    final light = await pumpCard(tester, theme: AppTheme.light);
    final cwLight = tester.widget<Text>(find.text('CW: 8192'));
    expect(cwLight.style?.color, light.colorScheme.onSurfaceVariant);

    final dark = await pumpCard(tester, theme: AppTheme.dark);
    final cwDark = tester.widget<Text>(find.text('CW: 8192'));
    expect(cwDark.style?.color, dark.colorScheme.onSurfaceVariant);
    expect(cwDark.style?.color, isNot(cwLight.style?.color),
        reason: 'metadata colour must derive from the scheme, not a literal');
  });

  testWidgets('model reference is ellipsised to one themed line',
      (tester) async {
    final theme = await pumpCard(
      tester,
      theme: AppTheme.light,
      modelRef: 'openai::a-very-long-model-identifier-that-must-not-wrap',
    );

    final model = tester.widget<Text>(
        find.text('openai — a-very-long-model-identifier-that-must-not-wrap'));
    expect(model.maxLines, 1,
        reason: 'a long model key must clip, not inflate the card height');
    expect(model.overflow, TextOverflow.ellipsis);
    expect(model.style?.fontSize, theme.textTheme.bodySmall?.fontSize,
        reason: 'the raw fontSize: 12 must not override the bodySmall token');
    expect(model.style?.color, theme.colorScheme.primary);
  });
}
