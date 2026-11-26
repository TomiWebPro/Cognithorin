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
  ComposedAgentSettings? settings,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AgentSettingsView(
            composed: settings ?? composed,
            onFieldChanged: onChanged,
          ),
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
      // The declared state is stated, not a generic "inactive" tag: the user
      // can answer why the preserved value is not in effect.
      expect(find.text('disabled — excluded from the agent context'),
          findsOneWidget);
      expect(find.text('inactive'), findsNothing);
      expect(
        find.descendant(
          of: fieldByKey('app.legacy_notes.digest'),
          matching: find.text('Inactive app — does not apply'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('each inactive state states its own reason', (tester) async {
      // The explanation is state-driven, never app-specific: the same section
      // with a different declared state reports that state instead.
      await pumpView(
        tester,
        settings: const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(
            schemaMapWithAppState('app.legacy_notes', 'needs_configuration'),
          ),
        ),
      );

      expect(find.text('needs configuration — settings must be valid first'),
          findsOneWidget);
      expect(find.textContaining('disabled'), findsNothing);
    });

    testWidgets('an enabled app section is not labelled inactive',
        (tester) async {
      await pumpView(
        tester,
        settings: const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(
            schemaMapWithAppState('app.legacy_notes', 'enabled'),
          ),
        ),
      );

      expect(find.textContaining('excluded from the agent context'), findsNothing);
      expect(find.textContaining('needs configuration'), findsNothing);
      expect(find.text('Mail notifications'), findsOneWidget);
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
      expect(find.text('Applies next turn'), findsOneWidget);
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

    testWidgets('string and integer writable fields send the exact backend key',
        (tester) async {
      final calls = <String>[];
      await pumpView(
        tester,
        onChanged: (key, value) => calls.add('$key:${value.runtimeType}:$value'),
      );

      Finder editorOf(String key) => find.descendant(
            of: fieldByKey(key),
            matching: find.byType(TextField),
          );

      expect(editorOf('name'), findsOneWidget);
      expect(editorOf('model_ref'), findsOneWidget);
      expect(editorOf('context_window'), findsOneWidget);

      await tester.ensureVisible(editorOf('name'));
      await tester.enterText(editorOf('name'), 'Bravo');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      await tester.ensureVisible(editorOf('context_window'));
      await tester.enterText(editorOf('context_window'), '2048');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(calls, ['name:String:Bravo', 'context_window:int:2048']);
    });

    testWidgets('a writable enum editor uses only declared options',
        (tester) async {
      final calls = <String>[];
      await pumpView(
        tester,
        onChanged: (key, value) => calls.add('$key:$value'),
      );

      final dropdown = find.descendant(
        of: fieldByKey('status'),
        matching: find.byType(DropdownButton<String>),
      );
      expect(dropdown, findsOneWidget);

      await tester.ensureVisible(dropdown);
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Paused').last);
      await tester.pumpAndSettle();

      expect(calls, ['status:paused']);
    });

    testWidgets('writable fields with no editor say so instead of pretending to save',
        (tester) async {
      final undeclaredOptions = {
        'agent_revision': 1,
        'sections': [
          {
            'id': 'core.status',
            'scope': 'core',
            'label': 'Status',
            'fields': [
              {
                'key': 'status',
                'type': 'enum',
                'label': 'Agent status',
                'value': 'active',
                'source': 'agent_override',
              },
            ],
          },
        ],
      };
      await pumpView(
        tester,
        settings: const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(undeclaredOptions),
        ),
        onChanged: (_, _) {},
      );

      expect(
        find.descendant(
          of: fieldByKey('status'),
          matching: find.text('No editor for enum — read-only'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: fieldByKey('status'),
          matching: find.byType(DropdownButton<String>),
        ),
        findsNothing,
      );
    });

    testWidgets('read-only fields still have no editors with a write callback',
        (tester) async {
      final calls = <String>[];
      await pumpView(
        tester,
        onChanged: (key, value) => calls.add('$key:$value'),
      );

      for (final key in const [
        'show_notes',
        'show_diary',
        'show_context_window',
        'agent_id',
        'effective_model',
        'max_past_actions',
        'api_token',
        'notify_token',
        'app.example_mail.notify_on_message',
        'app.legacy_notes.digest',
      ]) {
        final field = fieldByKey(key);
        expect(find.descendant(of: field, matching: find.byType(TextField)),
            findsNothing, reason: key);
        expect(
            find.descendant(
                of: field, matching: find.byType(DropdownButton<String>)),
            findsNothing,
            reason: key);
        expect(find.descendant(of: field, matching: find.byType(Switch)),
            findsNothing, reason: key);
      }
      expect(calls, isEmpty);
    });

    testWidgets('read-only preview renders values with no editors',
        (tester) async {
      await pumpView(tester);

      expect(find.byType(Switch), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(valueOf(tester, 'show_time'), 'On');
    });
  });

  group('AgentSettingsView apply timing', () {
    ComposedAgentSettings neverApply() =>
        const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(neverApplySchemaMap),
        );

    testWidgets('apply never shows the value and a read-only badge, no editor',
        (tester) async {
      final calls = <String>[];
      await pumpView(
        tester,
        settings: neverApply(),
        onChanged: (key, value) => calls.add('$key:$value'),
      );

      // The value stays visible with its declared timing, but the host does
      // not offer a control that would save a change that never applies.
      expect(valueOf(tester, 'name'), 'Alpha');
      expect(find.text('Never applies — read-only'), findsOneWidget);
      expect(
        find.descendant(
          of: fieldByKey('name'),
          matching: find.text('Read-only — never applies'),
        ),
        findsOneWidget,
      );
      expect(
          find.descendant(
            of: fieldByKey('name'),
            matching: find.byType(TextField),
          ),
          findsNothing);
      expect(calls, isEmpty);
    });

    testWidgets('a normal apply timing keeps a writable field editable',
        (tester) async {
      final calls = <String>[];
      await pumpView(
        tester,
        settings: neverApply(),
        onChanged: (key, value) => calls.add('$key:$value'),
      );

      expect(switchOf('show_time'), findsOneWidget);
      await tester.ensureVisible(switchOf('show_time'));
      await tester.tap(switchOf('show_time'));
      await tester.pumpAndSettle();
      expect(calls, ['show_time:false']);
    });
  });

  group('AgentSettingsView saved-but-inactive apply timing', () {
    ComposedAgentSettings delayedApply() =>
        const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(delayedApplySchemaMap),
        );

    test('applyTimingExplanation names declared timings and echoes unknown ones',
        () {
      expect(applyTimingExplanation('immediate'), 'Applies immediately');
      expect(applyTimingExplanation('next_turn'), 'Applies next turn');
      expect(applyTimingExplanation('restart'),
          'Restart required — saved but not active yet');
      expect(applyTimingExplanation('enable'),
          'Applies when enabled — saved but inactive');
      expect(applyTimingExplanation('never'), 'Never applies — read-only');
      // Unknown-safe: a newer token is shown verbatim, never relabelled.
      expect(applyTimingExplanation('future_timing'), 'Timing: future_timing');
    });

    testWidgets(
        'restart and enable fields stay editable but say the value is not active yet',
        (tester) async {
      final calls = <String>[];
      await pumpView(
        tester,
        settings: delayedApply(),
        onChanged: (key, value) => calls.add('$key:$value'),
      );

      // ACHIEVING_VISION.md §5.5: a saved-but-inactive setting must say so.
      expect(find.text('Restart required — saved but not active yet'),
          findsOneWidget);
      expect(find.text('Applies when enabled — saved but inactive'),
          findsOneWidget);

      // Both keys are honoured by PUT /agents/{id}, so editing stays available —
      // the delayed timing is explained, not mistaken for read-only.
      expect(switchOf('show_time'), findsOneWidget);
      expect(
        find.descendant(
          of: fieldByKey('model_ref'),
          matching: find.byType(TextField),
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(switchOf('show_time'));
      await tester.tap(switchOf('show_time'));
      await tester.pumpAndSettle();
      expect(calls, ['show_time:false']);
    });

    testWidgets('an unknown timing token is echoed without relabelling',
        (tester) async {
      await pumpView(tester, settings: delayedApply());

      expect(find.text('Timing: future_timing'), findsOneWidget);
      // The field with the unknown timing keeps its honest value and is not
      // given a fabricated meaning.
      expect(valueOf(tester, 'name'), 'Alpha');
    });
  });

  group('AgentSettingsView unknown field types', () {
    final calls = <String>[];

    ComposedAgentSettings composeUnknown() =>
        const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(unsupportedTypeSchemaMap),
        );

    testWidgets('shows an explicit unsupported badge instead of coercing',
        (tester) async {
      await pumpView(tester, settings: composeUnknown());

      // The exact type is named, so a newer backend contribution is visible
      // as unsupported rather than silently rendered as a normal value.
      expect(find.text('Unsupported type: vector — read-only'), findsWidgets);
      expect(find.text('Unsupported type: tricolor — read-only'), findsOneWidget);
    });

    testWidgets('renders the raw JSON value read-only with no editor',
        (tester) async {
      calls.clear();
      await pumpView(
        tester,
        settings: composeUnknown(),
        onChanged: (key, value) => calls.add('$key:$value'),
      );

      // A structured value is shown verbatim, not joined/coerced into a string
      // this client pretends to understand.
      expect(valueOf(tester, 'name'), '{"dim":3}');
      expect(valueOf(tester, 'app.future_app.payload'), '[1,2]');
      expect(find.byType(Switch), findsNothing);
      expect(calls, isEmpty);
    });

    testWidgets('a derived unknown field keeps both its reason and its badge',
        (tester) async {
      final derivedUnknown = {
        'agent_revision': 1,
        'sections': [
          {
            'id': 'core.model',
            'scope': 'core',
            'label': 'Model',
            'fields': [
              {
                'key': 'effective_embedding',
                'type': 'vector',
                'label': 'Embedding',
                'value': [0.1],
                'source': 'derived',
              },
            ],
          },
        ],
      };
      await pumpView(
        tester,
        settings: const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(derivedUnknown),
        ),
      );

      expect(
        find.descendant(
          of: fieldByKey('effective_embedding'),
          matching: find.text('Derived — cannot be edited'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: fieldByKey('effective_embedding'),
          matching: find.text('Unsupported type: vector'),
        ),
        findsOneWidget,
      );
    });
  });

  group('AgentSettingsView validation state', () {
    testWidgets('an invalid value keeps its value and shows the backend reason',
        (tester) async {
      await pumpView(
        tester,
        settings: const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(invalidValueSchemaMap),
        ),
      );

      // The stored value is preserved and shown verbatim, not hidden or
      // replaced with a placeholder because it failed validation.
      expect(valueOf(tester, 'context_window'), '1');
      expect(valueOf(tester, 'app.example_mail.address'), 'not-an-address');
      expect(
        find.descendant(
          of: fieldByKey('context_window'),
          matching: find.text('Invalid value'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: fieldByKey('context_window'),
          matching: find.text('Problem: Window size must be at least 256.'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: fieldByKey('app.example_mail.address'),
          matching: find.text('Problem: Reply address must be a valid address.'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('valid fields do not claim to be invalid', (tester) async {
      await pumpView(tester, onChanged: (_, _) {});

      expect(find.text('Invalid value'), findsNothing);
      expect(find.textContaining('Problem:'), findsNothing);
    });
  });

  group('AgentSettingsView preserved legacy values', () {
    ComposedAgentSettings preserved() =>
        const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(preservedLegacyValuesSchemaMap),
        );

    testWidgets('keeps preserved values visible but read-only', (tester) async {
      final calls = <String>[];
      await pumpView(
        tester,
        settings: preserved(),
        onChanged: (key, value) => calls.add('$key:$value'),
      );

      expect(find.text('Preserved legacy values'), findsOneWidget);
      // Raw values, not displayValue coercion: a legacy boolean must not be
      // presented as a meaningful On/Off setting this client can no longer
      // interpret or write.
      expect(valueOf(tester, 'legacy_flag'), 'true');
      expect(valueOf(tester, 'app.old_mail.reply_to'), 'old@example.test');
      expect(
        find.descendant(
          of: fieldByKey('legacy_flag'),
          matching: find.text('Preserved legacy value — no longer in schema'),
        ),
        findsOneWidget,
      );
      expect(find.byType(Switch), findsNothing);
      expect(calls, isEmpty);
    });

    testWidgets('does not mislabel a legacy value as an unsupported type',
        (tester) async {
      await pumpView(tester, settings: preserved());

      expect(find.textContaining('Unsupported type'), findsNothing);
    });
  });

  group('AgentSettingsView backend-resolved visibility', () {
    testWidgets('hidden fields and their now-empty section are not rendered',
        (tester) async {
      await pumpView(
        tester,
        settings: const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(hiddenFieldSchemaMap),
        ),
        onChanged: (_, _) {},
      );

      // The backend resolved these fields as hidden: the host must not show a
      // control the backend said does not apply.
      expect(fieldByKey('agent_id'), findsNothing);
      expect(find.text('Agent ID'), findsNothing);
      expect(find.text('Hidden preference'), findsNothing);
      // The app section's only field was hidden, so neither the section nor a
      // stray "App-contributed settings" group header is left behind.
      expect(find.text('Mail notifications'), findsNothing);
      expect(find.text('App-contributed settings'), findsNothing);
      // The visible field of the same core section still renders and edits.
      expect(fieldByKey('name'), findsOneWidget);
      expect(
        find.descendant(
          of: fieldByKey('name'),
          matching: find.byType(TextField),
        ),
        findsOneWidget,
      );
    });

    testWidgets('an all-hidden core section stays with an honest reason',
        (tester) async {
      await pumpView(
        tester,
        settings: const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(allHiddenCoreSectionSchemaMap),
        ),
        onChanged: (_, _) {},
      );

      // The core section header keeps its stable position even though the
      // backend hid its only field; the view says why instead of silently
      // dropping the section (VISION §6/§7.3).
      expect(find.text('Memory visibility'), findsOneWidget);
      expect(find.text('All fields hidden by the backend'), findsOneWidget);
      // The hidden value is never rendered, and no placeholder control is
      // offered for it.
      expect(find.text('Notes tab'), findsNothing);
      expect(find.text('On'), findsNothing);
      expect(find.byType(Switch), findsNothing);
      // The visible core section and the still-dropped app section are intact.
      expect(fieldByKey('name'), findsOneWidget);
      expect(find.text('Mail notifications'), findsNothing);
      expect(find.text('App-contributed settings'), findsNothing);
    });

    testWidgets('a declared-empty core section says it has no declared fields',
        (tester) async {
      final noFields = {
        'agent_revision': 1,
        'sections': [
          {
            'id': 'core.status',
            'scope': 'core',
            'label': 'Status',
          },
        ],
      };
      await pumpView(
        tester,
        settings: const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(noFields),
        ),
      );

      expect(find.text('Status'), findsOneWidget);
      expect(find.text('No fields declared in this section'), findsOneWidget);
      expect(find.text('All fields hidden by the backend'), findsNothing);
    });
  });

  group('AgentSettingsView required metadata', () {
    testWidgets('required fields show a badge; optional fields do not',
        (tester) async {
      await pumpView(
        tester,
        settings: const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(requiredFieldSchemaMap),
        ),
        onChanged: (_, _) {},
      );

      for (final key in const ['name', 'app.example_mail.address']) {
        expect(
          find.descendant(
            of: fieldByKey(key),
            matching: find.text('Required'),
          ),
          findsOneWidget,
          reason: key,
        );
      }
      expect(
        find.descendant(
          of: fieldByKey('agent_id'),
          matching: find.text('Required'),
        ),
        findsNothing,
      );
      // A required core field keeps its honest editor: required-ness is
      // reported, never enforced by a client-side validator the backend
      // would have to trust.
      expect(
        find.descendant(
          of: fieldByKey('name'),
          matching: find.byType(TextField),
        ),
        findsOneWidget,
      );
    });

    testWidgets('schemas that omit required show no badge', (tester) async {
      await pumpView(tester, onChanged: (_, _) {});
      expect(find.text('Required'), findsNothing);
    });
  });

  group('AgentSettingsView deprecation metadata', () {
    ComposedAgentSettings deprecated() =>
        const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(deprecatedFieldSchemaMap),
        );

    testWidgets('shows the declared deprecation, replacement and sunset',
        (tester) async {
      await pumpView(
        tester,
        settings: deprecated(),
        onChanged: (_, _) {},
      );

      // The backend's own words are echoed; the host invents no reason or
      // replacement of its own (CAPABILITY_PLUGIN_API.md §5/§12).
      expect(
        find.descendant(
          of: fieldByKey('name'),
          matching: find.text('Deprecated'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: fieldByKey('name'),
          matching: find.text('Replaced by: display_name'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: fieldByKey('name'),
          matching: find.text('Sunset: 2026-12-31'),
        ),
        findsOneWidget,
      );
      // Deprecation is informational: the value keeps its honest editor.
      expect(
        find.descendant(
          of: fieldByKey('name'),
          matching: find.byType(TextField),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a non-deprecated field shows no deprecation badge',
        (tester) async {
      await pumpView(
        tester,
        settings: deprecated(),
        onChanged: (_, _) {},
      );

      expect(
        find.descendant(
          of: fieldByKey('agent_id'),
          matching: find.text('Deprecated'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: fieldByKey('agent_id'),
          matching: find.textContaining('Replaced by:'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: fieldByKey('agent_id'),
          matching: find.textContaining('Sunset:'),
        ),
        findsNothing,
      );
    });

    testWidgets('app-contributed deprecation reports only declared metadata',
        (tester) async {
      await pumpView(
        tester,
        settings: deprecated(),
        onChanged: (_, _) {},
      );

      expect(
        find.descendant(
          of: fieldByKey('app.example_mail.notify_on_message'),
          matching: find.text('Deprecated'),
        ),
        findsOneWidget,
      );
      // No replacement or sunset was declared, so none is fabricated.
      expect(find.textContaining('Replaced by:'), findsOneWidget);
      expect(find.textContaining('Sunset:'), findsOneWidget);
      // The app field still has no write route, deprecation or not.
      expect(
        find.descendant(
          of: fieldByKey('app.example_mail.notify_on_message'),
          matching: find.byType(Switch),
        ),
        findsNothing,
      );
    });

    testWidgets('a deprecated writable field still sends its backend key',
        (tester) async {
      final calls = <String>[];
      await pumpView(
        tester,
        settings: deprecated(),
        onChanged: (key, value) => calls.add('$key:$value'),
      );

      final editor = find.descendant(
        of: fieldByKey('name'),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(editor);
      await tester.enterText(editor, 'Bravo');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(calls, ['name:Bravo']);
    });
  });

  group('AgentSettingsView change timestamp', () {
    ComposedAgentSettings changed() =>
        const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(changedAtSchemaMap),
        );

    testWidgets('shows when a secret changed without revealing its value',
        (tester) async {
      final calls = <String>[];
      await pumpView(
        tester,
        settings: changed(),
        onChanged: (key, value) => calls.add('$key:$value'),
      );

      // The value is still write-only: only is_set and the verbatim backend
      // timestamp are shown, so "set by another device, and when" is answerable
      // without ever echoing the secret (ACHIEVING_VISION.md §11).
      expect(valueOf(tester, 'notify_token'), 'Set');
      expect(valueOf(tester, 'api_token'), 'Not set');
      expect(
        find.descendant(
          of: fieldByKey('notify_token'),
          matching: find.text('Changed: 2026-11-26T10:00:00Z'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: fieldByKey('api_token'),
          matching: find.text('Changed: 2026-11-20T08:30:00Z'),
        ),
        findsOneWidget,
      );
      // Both are secrets: neither gets an editor that could pretend to save.
      expect(switchOf('notify_token'), findsNothing);
      expect(calls, isEmpty);
    });

    testWidgets('a field without a timestamp gets no Changed badge',
        (tester) async {
      await pumpView(tester, settings: changed(), onChanged: (_, _) {});

      expect(
        find.descendant(
          of: fieldByKey('name'),
          matching: find.textContaining('Changed:'),
        ),
        findsNothing,
      );
      expect(find.textContaining('Changed:'), findsNWidgets(2));
    });
  });

  group('AgentSettingsView field description', () {
    ComposedAgentSettings described() =>
        const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(describedFieldSchemaMap),
        );

    testWidgets('shows backend descriptions verbatim on core and app fields',
        (tester) async {
      await pumpView(tester, settings: described(), onChanged: (_, _) {});

      expect(
        find.descendant(
          of: fieldByKey('context_window'),
          matching: find.text('Maximum tokens kept in the rebuilt context.'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: fieldByKey('app.example_mail.address'),
          matching: find.text('Replies are sent from this address.'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a field without a description gets no help text',
        (tester) async {
      await pumpView(tester, settings: described(), onChanged: (_, _) {});

      expect(
        find.descendant(
          of: fieldByKey('max_past_actions'),
          matching: find.textContaining('tokens kept'),
        ),
        findsNothing,
      );
      // Only the two declared descriptions appear — neither was invented.
      expect(find.textContaining('Maximum tokens kept'), findsOneWidget);
      expect(find.textContaining('Replies are sent from'), findsOneWidget);
    });

    testWidgets('a described writable field keeps its honest editor',
        (tester) async {
      final calls = <String>[];
      await pumpView(
        tester,
        settings: described(),
        onChanged: (key, value) => calls.add('$key:$value'),
      );

      // The description is explanatory only; it neither blocks the write the
      // PUT route honours nor grants one to the app-scoped field.
      final editor = find.descendant(
        of: fieldByKey('context_window'),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(editor);
      await tester.enterText(editor, '8192');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(calls, ['context_window:8192']);
      expect(
        find.descendant(
          of: fieldByKey('app.example_mail.address'),
          matching: find.byType(TextField),
        ),
        findsNothing,
      );
    });
  });

  group('AgentSettingsView declared field order', () {
    testWidgets('renders core and app fields in backend-declared order',
        (tester) async {
      await pumpView(
        tester,
        settings: const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(declaredOrderSchemaMap),
        ),
        onChanged: (_, _) {},
      );

      // KeyedSubtree wraps each rendered field in the composer's order, so the
      // widget-tree order is the on-screen order. A client that fell back to
      // map insertion order would fail this.
      List<String> renderedFieldKeys() => tester
          .widgetList<KeyedSubtree>(
            find.descendant(
              of: find.byType(AgentSettingsView),
              matching: find.byType(KeyedSubtree),
            ),
          )
          .map((widget) => widget.key)
          .whereType<ValueKey<String>>()
          .map((key) => key.value)
          .where((key) => key.startsWith('agent-field-'))
          .map((key) => key.substring('agent-field-'.length))
          .toList();

      expect(renderedFieldKeys(), [
        'backup_model_ref',
        'name',
        'context_window',
        'model_ref',
        'status',
        'app.example_mail.first',
        'app.example_mail.second',
      ]);
    });
  });

  group('AgentSettingsView lock layers', () {
    ComposedAgentSettings lockedBy() =>
        const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(lockedBySchemaMap),
        );

    testWidgets('a locked field names the backend layer and keeps the reason',
        (tester) async {
      await pumpView(tester, settings: lockedBy(), onChanged: (_, _) {});

      // The reason is prose; the declared layer is what actually tightened the
      // value. Both are echoed verbatim so the lock is explainable (VISION
      // principle 10, CAPABILITY_PLUGIN_API.md §5).
      expect(
        find.descendant(
          of: fieldByKey('max_past_actions'),
          matching: find.text('Locked by: global_policy'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: fieldByKey('max_past_actions'),
          matching: find.text('Reason: pinned by global policy'),
        ),
        findsOneWidget,
      );
      // An unlocked field has no layer to report — none is fabricated.
      expect(
        find.descendant(
          of: fieldByKey('context_window'),
          matching: find.textContaining('Locked by:'),
        ),
        findsNothing,
      );
    });

    testWidgets('an app-contributed lock reports every declared layer',
        (tester) async {
      await pumpView(tester, settings: lockedBy(), onChanged: (_, _) {});

      expect(
        find.descendant(
          of: fieldByKey('app.example_mail.address'),
          matching: find.text('Locked by: global_policy, runtime_override'),
        ),
        findsOneWidget,
      );
      // Lock layers are informational: the app field still has no write route.
      expect(
        find.descendant(
          of: fieldByKey('app.example_mail.address'),
          matching: find.byType(TextField),
        ),
        findsNothing,
      );
      expect(find.textContaining('Locked by:'), findsNWidgets(2));
    });
  });

  group('AgentSettingsView unsupported scope', () {
    late ComposedAgentSettings settings;

    setUp(() {
      settings = const AgentSettingsComposer().compose(
        AgentSettingsSchema.fromMap(unsupportedScopeSchemaMap),
      );
    });

    testWidgets('unsupported sections are grouped and explained verbatim',
        (tester) async {
      await pumpView(tester, settings: settings, onChanged: (_, _) {});

      expect(find.text('Unsupported settings sections'), findsOneWidget);
      expect(find.text('Scope: unsupported: runtime'), findsOneWidget);
      expect(
        find.text('Unsupported scope: runtime — ignored by this client'),
        findsOneWidget,
      );
      expect(find.text('Scope: core'), findsOneWidget);
    });

    testWidgets('a writable core key under an unknown scope gets no editor',
        (tester) async {
      await pumpView(tester, settings: settings, onChanged: (_, _) {});

      final unsupportedCard = find.ancestor(
        of: find.text('Unsupported scope: runtime — ignored by this client'),
        matching: find.byType(Card),
      );
      expect(
        find.descendant(of: unsupportedCard, matching: find.byType(TextField)),
        findsNothing,
      );
      expect(
        find.descendant(of: unsupportedCard, matching: find.byType(Switch)),
        findsNothing,
      );
      expect(
        find.descendant(
          of: unsupportedCard,
          matching: find.text('Read-only — unsupported section scope'),
        ),
        findsNWidgets(2),
      );

      // The genuine core field is untouched and still renders its editor.
      final coreCard = find.ancestor(
        of: find.text('Scope: core'),
        matching: find.byType(Card),
      );
      expect(
        find.descendant(of: coreCard, matching: find.byType(TextField)),
        findsOneWidget,
      );
    });
  });

  group('AgentSettingsView enum labels', () {
    ComposedAgentSettings enumLabels() =>
        const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(enumLabelSchemaMap),
        );

    testWidgets('read-only derived and app enums show their declared labels',
        (tester) async {
      await pumpView(tester, settings: enumLabels(), onChanged: (_, _) {});

      // The backend declared human-readable labels for these values. A derived
      // value and an app-contributed value must not be opaque tokens like
      // `fast`/`weekly` (VISION "Effective settings are explainable").
      expect(valueOf(tester, 'effective_mode'), 'Fast');
      expect(valueOf(tester, 'app.example_mail.digest'), 'Weekly');
      // The labels are display-only: neither read-only field becomes editable.
      expect(
        find.descendant(
          of: fieldByKey('effective_mode'),
          matching: find.byType(DropdownButton<String>),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: fieldByKey('app.example_mail.digest'),
          matching: find.byType(DropdownButton<String>),
        ),
        findsNothing,
      );
    });

    testWidgets('an undeclared enum value keeps its raw text with no label',
        (tester) async {
      final calls = <String>[];
      await pumpView(
        tester,
        settings: enumLabels(),
        onChanged: (key, value) => calls.add('$key:$value'),
      );

      expect(valueOf(tester, 'status'), 'future_mode');
      expect(find.text('Active'), findsNothing,
          reason: 'no label is fabricated for an undeclared value');
      expect(
        find.descendant(
          of: fieldByKey('status'),
          matching: find.byType(DropdownButton<String>),
        ),
        findsNothing,
      );
      expect(calls, isEmpty);
    });
  });

  group('AgentSettingsView runtime overrides', () {
    ComposedAgentSettings runtime() =>
        const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(runtimeOverrideSchemaMap),
        );

    testWidgets('a runtime-sourced writable key keeps its value but no editor',
        (tester) async {
      final calls = <String>[];
      await pumpView(
        tester,
        settings: runtime(),
        onChanged: (key, value) => calls.add('$key:$value'),
      );

      // The effective value stays visible and its source explains it, but no
      // control may suggest a save the backend will not persist.
      expect(valueOf(tester, 'name'), 'Alpha (runtime)');
      expect(
        find.descendant(
          of: fieldByKey('name'),
          matching: find.text('source: runtime_override'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: fieldByKey('name'),
          matching: find.text('Runtime override — read-only (not persisted)'),
        ),
        findsOneWidget,
      );
      expect(
          find.descendant(
            of: fieldByKey('name'),
            matching: find.byType(TextField),
          ),
          findsNothing);
      expect(calls, isEmpty);
    });

    testWidgets('a writable agent override in the same schema still sends its key',
        (tester) async {
      final calls = <String>[];
      await pumpView(
        tester,
        settings: runtime(),
        onChanged: (key, value) => calls.add('$key:$value'),
      );

      final editor = find.descendant(
        of: fieldByKey('context_window'),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(editor);
      await tester.enterText(editor, '2048');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(calls, ['context_window:2048']);
    });
  });
}
