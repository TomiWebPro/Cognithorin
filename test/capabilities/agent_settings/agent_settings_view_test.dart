import 'package:cognithor_frontend/capabilities/agent_settings/agent_settings_composer.dart';
import 'package:cognithor_frontend/capabilities/agent_settings/agent_settings_schema.dart';
import 'package:cognithor_frontend/capabilities/agent_settings/agent_settings_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/agent_schema_fixture.dart';

ComposedAgentSettings get composed => const AgentSettingsComposer().compose(
      AgentSettingsSchema.fromMap(composedAgentSchemaMap),
    );

Future<void> pumpView(
  WidgetTester tester, {
  void Function(String key, Object? value)? onChanged,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AgentSettingsView(composed: composed, onFieldChanged: onChanged),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder fieldByKey(String key) =>
    find.byKey(ValueKey<String>('agent-field-$key'));

Finder switchOf(String key) =>
    find.descendant(of: fieldByKey(key), matching: find.byType(Switch));

String valueOf(WidgetTester tester, String key) {
  final row = find
      .descendant(of: fieldByKey(key), matching: find.byType(Row))
      .first;
  return tester.widget<Text>(
    find.descendant(of: row, matching: find.byType(Text)).last,
  ).data!;
}

void main() {
  group('AgentSettingsView composition', () {
    testWidgets('renders all core sections and both app groups', (tester) async {
      await pumpView(tester);

      for (final label in const [
        'Identity',
        'Model',
        'Context window',
        'Memory visibility',
        'Status',
        'Mail notifications',
        'Legacy notes',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.text('App-contributed settings'), findsOneWidget);
      expect(find.text('Inactive app settings'), findsOneWidget);
      expect(find.text('Scope: core'), findsNWidgets(5));
      expect(find.text('Scope: app: example_mail'), findsOneWidget);
    });

    testWidgets('inactive app section keeps its value and says why',
        (tester) async {
      await pumpView(tester);

      expect(valueOf(tester, 'app.legacy_notes.digest'), 'Off');
      expect(find.text('inactive'), findsOneWidget);
      expect(
        find.descendant(
          of: fieldByKey('app.legacy_notes.digest'),
          matching: find.text('Inactive app — does not apply'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a set secret shows its state, never a fabricated value',
        (tester) async {
      await pumpView(tester);

      expect(valueOf(tester, 'notify_token'), 'Set');
      expect(valueOf(tester, 'api_token'), 'Not set');
      expect(switchOf('notify_token'), findsNothing);
    });

    testWidgets('shows source, apply timing and derived/locked labels',
        (tester) async {
      await pumpView(tester);

      expect(find.text('source: agent_override'), findsWidgets);
      expect(find.text('applies: next_turn'), findsOneWidget);
      expect(
        find.descendant(
          of: fieldByKey('effective_model'),
          matching: find.text('Derived — cannot be edited'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: fieldByKey('max_past_actions'),
          matching: find.text('Locked by policy'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: fieldByKey('show_notes'),
          matching: find.text('Read-only — backend ignores this field'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a locked field shows the backend reason, not just a badge',
        (tester) async {
      await pumpView(tester);

      // The generic badge alone cannot answer "why is this locked?" — the
      // backend-reported locked_reason must be surfaced verbatim on that field.
      expect(
        find.descendant(
          of: fieldByKey('max_past_actions'),
          matching: find.text('Reason: pinned by global policy'),
        ),
        findsOneWidget,
      );
      // Unlocked fields must not fabricate a reason (no locked_reason in the
      // schema for them).
      expect(
        find.descendant(
          of: fieldByKey('name'),
          matching: find.textContaining('Reason:'),
        ),
        findsNothing,
      );
    });
  });

  group('AgentSettingsView editing', () {
    testWidgets('only writable boolean core fields render a switch',
        (tester) async {
      await pumpView(tester, onChanged: (_, _) {});

      // show_time and agent_can_change_max_past_actions are honoured by PUT.
      expect(switchOf('show_time'), findsOneWidget);
      expect(
        switchOf('agent_can_change_max_past_actions'),
        findsOneWidget,
      );
      // backend-ignored, app-scoped and inactive booleans are read-only.
      expect(switchOf('show_notes'), findsNothing);
      expect(switchOf('show_diary'), findsNothing);
      expect(switchOf('show_context_window'), findsNothing);
      expect(switchOf('app.example_mail.notify_on_message'), findsNothing);
      expect(switchOf('app.legacy_notes.digest'), findsNothing);
      expect(find.byType(Switch), findsNWidgets(2));
    });

    testWidgets('toggling a writable field sends the exact backend key',
        (tester) async {
      final calls = <String>[];
      await pumpView(
        tester,
        onChanged: (key, value) => calls.add('$key:$value'),
      );

      // show_time starts true in the fixture, so the switch turns it off.
      // The view is taller than the test surface, so scroll it into view.
      await tester.ensureVisible(switchOf('show_time'));
      await tester.pumpAndSettle();
      await tester.tap(switchOf('show_time'));
      await tester.pumpAndSettle();

      expect(calls, ['show_time:false']);
    });

    testWidgets('read-only preview renders values with no editors',
        (tester) async {
      await pumpView(tester);

      expect(find.byType(Switch), findsNothing);
      expect(valueOf(tester, 'show_time'), 'On');
    });
  });
}
