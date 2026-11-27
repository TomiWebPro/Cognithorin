/// Regression coverage for the AgentCard metric-count accessibility fix.
///
/// The four stat counts used to be hand-rolled `Row`s of a decorative icon and
/// a bare number `Text`. Assistive technology announced context-free numbers
/// ("3", "5", "2", "1/4") and never the icon's meaning. They now use the shared
/// [MetricChip], whose required `semanticLabel` is the chip's single spoken
/// phrase with the visuals excluded from the semantics tree. The visible values
/// are unchanged, existing text-based tests keep passing, and the glyph/number
/// colours come from the ambient [ColorScheme] rather than a literal.
library;

import 'package:cognithor_frontend/dashboard/agent_card.dart';
import 'package:cognithor_frontend/reuseable_widgets/metric_chip.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AgentRuntime _runtime() => AgentRuntime(
      agent: AgentRecord(
        agentId: 'a1',
        name: 'Alpha',
        status: 'active',
        contextWindow: 8192,
      ),
      notesCount: 3,
      diaryCount: 2,
      alarmsCount: 1,
      installedAppsCount: 4,
      enabledAppsCount: 2,
    );

Widget _card() => AgentCard(
      runtime: _runtime(),
      onStatusChange: (_, _) {},
      onTap: () {},
    );

void main() {
  group('AgentCard metric counts are labelled and theme-driven', () {
    testWidgets('each count is spoken with its meaning, not as a bare number',
        (tester) async {
      for (final theme in <ThemeData>[AppTheme.light, AppTheme.dark]) {
        await tester.pumpWidget(
          MaterialApp(theme: theme, home: Scaffold(body: _card())),
        );

        // Four shared, labelled chips replace the old unlabelled Rows.
        expect(find.byType(MetricChip), findsNWidgets(4));
        expect(find.bySemanticsLabel('Notes: 3'), findsOneWidget);
        expect(find.bySemanticsLabel('Diary entries: 2'), findsOneWidget);
        expect(find.bySemanticsLabel('Alarms: 1'), findsOneWidget);
        expect(find.bySemanticsLabel('Apps enabled: 2 of 4'), findsOneWidget);

        // The decorative visuals are excluded, so no context-free number is
        // announced a second time.
        expect(find.bySemanticsLabel('3'), findsNothing);
        expect(find.bySemanticsLabel('1/4'), findsNothing);
        expect(find.bySemanticsLabel('2/4'), findsNothing);
      }
    });

    testWidgets('visible values are unchanged and colours follow the scheme',
        (tester) async {
      for (final theme in <ThemeData>[AppTheme.light, AppTheme.dark]) {
        await tester.pumpWidget(
          MaterialApp(theme: theme, home: Scaffold(body: _card())),
        );

        // The visible copy is byte-for-byte what the old _miniChip rendered,
        // so downstream text assertions are unaffected.
        expect(find.text('3'), findsOneWidget);
        expect(find.text('2'), findsOneWidget);
        expect(find.text('1'), findsOneWidget);
        expect(find.text('2/4'), findsOneWidget);
        expect(find.text('CW: 8192'), findsOneWidget);

        final colors = Theme.of(tester.element(find.byType(AgentCard))).colorScheme;
        final chips = tester.widgetList<MetricChip>(find.byType(MetricChip));
        for (final chip in chips) {
          expect(chip.tone, isNull);
          expect(chip.semanticLabel, isNotEmpty);
        }
        // The default muted metadata colour derives from the ambient scheme,
        // never the old hardcoded Colors.grey.
        final noteIcon = tester.widget<Icon>(
          find.descendant(
            of: find.bySemanticsLabel('Notes: 3'),
            matching: find.byIcon(Icons.note),
          ),
        );
        expect(noteIcon.color, colors.onSurfaceVariant);
      }
    });

    testWidgets('counts reflow without overflow at a narrow, scaled viewport',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 480));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(3)),
          child: MaterialApp(theme: AppTheme.light, home: Scaffold(body: _card())),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(MetricChip), findsNWidgets(4));
    });
  });
}
