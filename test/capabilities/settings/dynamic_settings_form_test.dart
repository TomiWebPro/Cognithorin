import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cognithor_frontend/capabilities/settings/dynamic_settings_form.dart';
import 'package:cognithor_frontend/capabilities/settings/settings_schema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

List<dynamic> _fields() {
  final fixture = jsonDecode(File(
          'test/capabilities/settings/fixtures/plugin_v2_dynamic.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return (fixture['installation_settings'] as Map<String, dynamic>)['fields']
      as List<dynamic>;
}

List<dynamic> _resolvedFields() {
  final fixture = jsonDecode(File(
          'test/capabilities/settings/fixtures/settings_secret.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return fixture['fields'] as List<dynamic>;
}

List<dynamic> _resolvedSettingFields() {
  final fixture = jsonDecode(File(
          'test/capabilities/settings/fixtures/settings_resolved.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return fixture['fields'] as List<dynamic>;
}

List<dynamic> _groupedFields() {
  final fixture = jsonDecode(File(
          'test/capabilities/settings/fixtures/plugin_v2_grouped.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return (fixture['installation_settings'] as Map<String, dynamic>)['fields']
      as List<dynamic>;
}

List<dynamic> _typeFields() {
  final fixture = jsonDecode(File(
          'test/capabilities/settings/fixtures/plugin_v2_types.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return (fixture['installation_settings'] as Map<String, dynamic>)['fields']
      as List<dynamic>;
}

List<dynamic> _numericConstraintFields() {
  final fixture = jsonDecode(File(
          'test/capabilities/settings/fixtures/plugin_v2_numeric_constraints.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return (fixture['installation_settings'] as Map<String, dynamic>)['fields']
      as List<dynamic>;
}

List<dynamic> _stringyFields() {
  final fixture = jsonDecode(File(
          'test/capabilities/settings/fixtures/plugin_v2_stringy_flags.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return (fixture['installation_settings'] as Map<String, dynamic>)['fields']
      as List<dynamic>;
}

List<dynamic> _stringyNumberFields() {
  final fixture = jsonDecode(File(
          'test/capabilities/settings/fixtures/plugin_v2_stringy_numbers.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return (fixture['installation_settings'] as Map<String, dynamic>)['fields']
      as List<dynamic>;
}

List<dynamic> _stringyStructuredFields() {
  final fixture = jsonDecode(File(
          'test/capabilities/settings/fixtures/plugin_v2_stringy_structured.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return (fixture['installation_settings'] as Map<String, dynamic>)['fields']
      as List<dynamic>;
}

List<dynamic> _stringyListFields() {
  final fixture = jsonDecode(File(
          'test/capabilities/settings/fixtures/plugin_v2_stringy_lists.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return (fixture['installation_settings'] as Map<String, dynamic>)['fields']
      as List<dynamic>;
}

List<dynamic> _deprecatedFields() {
  final fixture = jsonDecode(File(
          'test/capabilities/settings/fixtures/plugin_v2_deprecated.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return (fixture['installation_settings'] as Map<String, dynamic>)['fields']
      as List<dynamic>;
}

List<dynamic> _secretDefaultFields() {
  final fixture = jsonDecode(File(
          'test/capabilities/settings/fixtures/plugin_v2_secret_default.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return (fixture['installation_settings'] as Map<String, dynamic>)['fields']
      as List<dynamic>;
}

List<dynamic> _bareOptionFields() {
  final fixture = jsonDecode(File(
          'test/capabilities/settings/fixtures/plugin_v2_bare_options.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return (fixture['installation_settings'] as Map<String, dynamic>)['fields']
      as List<dynamic>;
}

List<dynamic> _noOptionEnumFields() {
  final fixture = jsonDecode(File(
          'test/capabilities/settings/fixtures/plugin_v2_enum_no_options.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return (fixture['installation_settings'] as Map<String, dynamic>)['fields']
      as List<dynamic>;
}

Map<String, dynamic> _lockedFixture() => jsonDecode(File(
        'test/capabilities/settings/fixtures/plugin_v2_locked.json')
    .readAsStringSync()) as Map<String, dynamic>;

List<dynamic> _lockedFields() =>
    (_lockedFixture()['installation_settings'] as Map<String, dynamic>)['fields']
        as List<dynamic>;

List<dynamic> _lockedResolved() =>
    (_lockedFixture()['resolved'] as Map<String, dynamic>)['fields']
        as List<dynamic>;

Widget _form(SettingsFormController controller,
        {Future<void> Function(SettingsSnapshot)? onSubmit}) =>
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: DynamicSettingsForm(
            controller: controller,
            onSubmit: onSubmit,
          ),
        ),
      ),
    );

Finder _input(String key) => find.byKey(ValueKey('dynamic-setting-$key'));
Finder _field(String key) => find.byKey(ValueKey('dynamic-field-$key'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The descriptor renders a dozen fields; use a tall surface so the submit
  // button is hit-testable without scrolling in every test.
  void configureView(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('renders descriptor fields with apply timing and masked secrets',
      (tester) async {
    configureView(tester);
    final controller = SettingsFormController.fromDescriptor(
      fieldJson: _fields(),
      resolvedFields: _resolvedFields(),
    );
    // smtp_password is conditionally visible only when external mail is on.
    controller.setValue('allow_external', true);
    await tester.pumpWidget(_form(controller));

    expect(_field('max_rows'), findsOneWidget);
    expect(_field('mode'), findsOneWidget);
    expect(_field('hosts'), findsOneWidget);
    expect(find.text('Applies next turn'), findsWidgets);
    expect(find.text('Restart required'), findsWidgets);

    // A secret that the backend reported as set is shown as a badge only; its
    // text box is empty and obscured, and the leaked value never appears.
    expect(find.text('Set'), findsOneWidget);
    final secret = tester.widget<TextFormField>(
      find.descendant(of: _input('smtp_password'), matching: find.byType(TextFormField)),
    );
    expect(secret.controller!.text, isEmpty);
    final editable = tester.widget<EditableText>(
      find.descendant(of: _input('smtp_password'), matching: find.byType(EditableText)),
    );
    expect(editable.obscureText, isTrue);
    expect(find.textContaining('MUST-NEVER-BE-SHOWN'), findsNothing);
    expect(find.textContaining('LEAK-THIS-MUST-NOT'), findsNothing);
  });

  testWidgets('a set secret shows its backend timestamp without the value',
      (tester) async {
    configureView(tester);
    final controller = SettingsFormController.fromDescriptor(
      fieldJson: _fields(),
      resolvedFields: _resolvedFields(),
    );
    // smtp_password is conditionally visible only when external mail is on.
    controller.setValue('allow_external', true);
    await tester.pumpWidget(_form(controller));

    // is_set plus a verbatim backend timestamp is the only honest answer to
    // "set, and when — including by another device?" (ACHIEVING_VISION.md §11).
    // Both resolved spellings are rendered; neither secret's value is shown.
    expect(find.text('Set'), findsOneWidget);
    expect(find.text('Changed: 2026-11-26T10:00:00Z'), findsOneWidget);
    expect(find.text('Changed: 2026-11-20T08:30:00Z'), findsOneWidget);
    expect(find.textContaining('MUST-NEVER-BE-SHOWN'), findsNothing);
    expect(find.textContaining('LEAK-THIS-MUST-NOT'), findsNothing);

    // Display metadata must not leak into the write payload either.
    expect(jsonEncode(controller.snapshot.toPayload()),
        isNot(contains('2026-11-26T10:00:00Z')));
  });

  testWidgets('whole-number integer default renders and saves as typed int',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(fieldJson: [
      {'key': 'retries', 'type': 'integer', 'default': 20.0},
    ]);
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    // A JSON `20.0` default must render as `20`: showing `20.0` in an integer
    // box made the field fail its own validation and block every save.
    final input = tester.widget<TextFormField>(
      find.descendant(
          of: _input('retries'), matching: find.byType(TextFormField)),
    );
    expect(input.controller!.text, '20');

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    expect(received!.values['retries'], 20);
    expect(received!.values['retries'], isA<int>());
    expect(find.text('Enter a whole number'), findsNothing);
  });

  testWidgets('stringified boolean default renders checked and submits typed bool',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller =
        SettingsFormController.fromDescriptor(fieldJson: _stringyFields());
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    // The manifest carries `"true"`; the box must reflect a real bool, not an
    // unchecked box backed by a String that would be written back untyped.
    final checkbox = tester.widget<Checkbox>(find.descendant(
        of: _input('enabled'), matching: find.byType(Checkbox)));
    expect(checkbox.value, isTrue);

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    expect(received!.values['enabled'], isTrue);
    expect(received!.values['enabled'], isA<bool>());
    expect(received!.toPayload()['values']['enabled'], isTrue);
  });

  testWidgets('stringified numeric defaults render and submit typed values',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(
        fieldJson: _stringyNumberFields());
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    // The manifest spells numbers as strings. The boxes show the normalised
    // text and the snapshot carries int/double, never the original String.
    TextFormField input(String key) => tester.widget<TextFormField>(
          find.descendant(
              of: _input(key), matching: find.byType(TextFormField)),
        );
    expect(input('retries').controller!.text, '20');
    expect(input('batch').controller!.text, '8');
    expect(input('ratio').controller!.text, '0.5');
    expect(input('timeout').controller!.text, '30.0');

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    // The unparseable default is not silently coerced: its validator blocks
    // the save, so no untyped value can reach a backend settings PUT.
    expect(find.text('Enter a whole number'), findsOneWidget);
    expect(received, isNull);

    await tester.enterText(
      find.descendant(
          of: _input('broken'), matching: find.byType(EditableText)),
      '3',
    );
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    expect(received!.values['retries'], isA<int>());
    expect(received!.values['retries'], 20);
    expect(received!.values['ratio'], isA<double>());
    expect(received!.values['ratio'], 0.5);
    expect(received!.values['timeout'], isA<double>());
    expect(received!.toPayload()['values']['retries'], 20);
    expect(jsonEncode(received!.toPayload()), isNot(contains('"retries":"20"')));
  });

  testWidgets('stringified structured defaults render and submit typed JSON',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(
        fieldJson: _stringyStructuredFields());
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    TextFormField input(String key) => tester.widget<TextFormField>(
          find.descendant(
              of: _input(key), matching: find.byType(TextFormField)),
        );
    // The boxes show the manifest's text, but typed state already holds the
    // declared List/Map so the PUT cannot submit a string for a structured field.
    expect(input('headers').controller!.text, '{"Accept":"application/json"}');
    expect(input('exclude_dirs').controller!.text, '[".git","__pycache__"]');
    expect(controller.value('headers'), isA<Map>());
    expect(controller.value('exclude_dirs'), isA<List>());

    // Bad text is never silently coerced: it blocks the save with an inline
    // reason of its own.
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.text('Enter a JSON object, e.g. {"key": "value"}'),
        findsNWidgets(2));
    expect(received, isNull);

    await tester.enterText(
      find.descendant(
          of: _input('broken_object'), matching: find.byType(EditableText)),
      '{"ok": true}',
    );
    await tester.enterText(
      find.descendant(
          of: _input('wrong_shape'), matching: find.byType(EditableText)),
      '{"ok": true}',
    );
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    final payload = received!.toPayload()['values'] as Map<String, dynamic>;
    expect(payload['headers'], isA<Map>());
    expect(payload['headers'], {'Accept': 'application/json'});
    expect(payload['exclude_dirs'], isA<List>());
    expect(payload['exclude_dirs'], ['.git', '__pycache__']);
    expect(jsonEncode(payload), isNot(contains('"headers":"{')));
  });

  testWidgets('stringified list defaults render and submit typed arrays',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(
        fieldJson: _stringyListFields());
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    TextFormField input(String key) => tester.widget<TextFormField>(
          find.descendant(
              of: _input(key), matching: find.byType(TextFormField)),
        );
    // Boxes show the manifest's comma text, but typed state already holds the
    // declared arrays so an untouched field cannot submit a scalar to a field
    // the backend declared as a list.
    expect(input('tags').controller!.text, 'alpha, beta');
    expect(input('hosts').controller!.text, 'localhost, example.com');
    expect(controller.value('tags'), ['alpha', 'beta']);
    expect(controller.value('hosts'), ['localhost', 'example.com']);
    expect(controller.hasChanges, isFalse);

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    final payload = received!.toPayload()['values'] as Map<String, dynamic>;
    expect(payload['tags'], ['alpha', 'beta']);
    expect(payload['hosts'], ['localhost', 'example.com']);
  });

  testWidgets('a programmatic value change is reflected in the visible text',
      (tester) async {
    configureView(tester);
    final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
    await tester.pumpWidget(_form(controller));

    TextFormField maxRows() => tester.widget<TextFormField>(find.descendant(
        of: _input('max_rows'), matching: find.byType(TextFormField)));

    // Defaults render once at construction. A caller may later change a value
    // programmatically — merging a resolved read, applying a policy update or
    // resolving a conflict — and the box must follow the typed state. Otherwise
    // the user sees 20 while the snapshot (and the PUT) carries 30.
    expect(maxRows().controller!.text, '20');
    controller.setValue('max_rows', 30);
    await tester.pump();

    expect(controller.value('max_rows'), 30);
    expect(maxRows().controller!.text, '30');

    // A programmatic reset returns to the original value on screen too.
    controller.setValue('max_rows', 20);
    await tester.pump();
    expect(maxRows().controller!.text, '20');
  });

  testWidgets('a partial value being typed is not clobbered by notifications',
      (tester) async {
    configureView(tester);
    final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
    await tester.pumpWidget(_form(controller));

    final input = find.descendant(
        of: _input('extra'), matching: find.byType(EditableText));
    // Every keystroke notifies the controller. Syncing typed values back into
    // the box on those notifications would replace the in-progress text with
    // the codec's re-encoding (or erase it while the JSON is still invalid),
    // so user-originated edits must leave the editor alone.
    const partial = '{"a":';
    await tester.enterText(input, partial);
    await tester.pump();

    expect(controller.value('extra'), isNull);
    expect(tester.widget<EditableText>(input).controller.text, partial);
  });

  testWidgets('an unrelated programmatic change keeps invalid input being typed',
      (tester) async {
    configureView(tester);
    final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
    await tester.pumpWidget(_form(controller));

    // Invalid text has no typed value to mirror. A programmatic change to a
    // different field (merging a conflict, for example) must not erase it.
    final maxRows = find.descendant(
        of: _input('max_rows'), matching: find.byType(EditableText));
    await tester.enterText(maxRows, 'abc');
    await tester.pump();
    controller.setValue('mode', 'basic');
    await tester.pump();

    expect(tester.widget<EditableText>(maxRows).controller.text, 'abc');
    expect(controller.value('max_rows'), isNull);
  });

  testWidgets('visible_when and required_when react to field changes',
      (tester) async {
    configureView(tester);
    final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
    await tester.pumpWidget(_form(controller));

    expect(_field('smtp_password'), findsNothing);
    expect(find.text('Batch size *'), findsNothing);

    await tester.tap(find.descendant(
        of: _input('allow_external'), matching: find.byType(Checkbox)));
    await tester.pump();

    expect(_field('smtp_password'), findsOneWidget);
    expect(controller.isRequired('batch_size'), isTrue);
    expect(find.descendant(
        of: _field('batch_size'), matching: find.text('Batch size *')),
        findsOneWidget);
  });

  testWidgets('an unexplainable visible_when never reveals a field',
      (tester) async {
    configureView(tester);
    final controller = SettingsFormController.fromDescriptor(fieldJson: [
      {'key': 'mode', 'type': 'string', 'default': 'basic'},
      {
        'key': 'future',
        'type': 'string',
        'label': 'Future setting',
        // A newer operator is a descriptor error. Inverted, it must not
        // silently reveal a field the backend never resolved.
        'visible_when': {
          'not': {'field': 'mode', 'op': 'future_op', 'value': 'x'},
        },
      },
    ]);
    await tester.pumpWidget(_form(controller));

    expect(_field('future'), findsNothing);
    expect(_field('mode'), findsOneWidget);
  });

  testWidgets('an unknown branch under not/any never reveals a field',
      (tester) async {
    configureView(tester);
    final controller = SettingsFormController.fromDescriptor(fieldJson: [
      {'key': 'mode', 'type': 'string', 'default': 'basic'},
      {
        'key': 'future',
        'type': 'string',
        'label': 'Future setting',
        // The `any` holds a false state plus a field this host cannot explain.
        // Inverting the false result must not reveal the field: the evaluator
        // only drives visibility for a whole tree it can explain.
        'visible_when': {
          'not': {
            'any': [
              {'field': 'missing', 'op': 'eq', 'value': 1},
              {'state': 'disabled'},
            ]
          }
        },
      },
    ]);
    await tester.pumpWidget(_form(controller));

    expect(controller.isVisible('future'), isFalse);
    expect(_field('future'), findsNothing);
    expect(_field('mode'), findsOneWidget);
  });

  testWidgets('a malformed operand under not never reveals a secret field',
      (tester) async {
    configureView(tester);
    final controller = SettingsFormController.fromDescriptor(fieldJson: [
      {'key': 'mode', 'type': 'string', 'default': 'basic'},
      {
        'key': 'smtp_password',
        'type': 'secret',
        'label': 'SMTP password',
        // `in` expects a list; the wire sent a scalar. _applyOp's "cannot
        // interpret" false must not be inverted by `not` into a visible
        // write-only field the backend never resolved.
        'visible_when': {
          'not': {'field': 'mode', 'op': 'in', 'value': 'basic'},
        },
      },
    ]);
    await tester.pumpWidget(_form(controller));

    expect(controller.isVisible('smtp_password'), isFalse);
    expect(_field('smtp_password'), findsNothing);
    expect(_field('mode'), findsOneWidget);
  });

  testWidgets('shows inline error and blocks submit on invalid input',
      (tester) async {
    configureView(tester);
    var submitted = false;
    final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      submitted = true;
    }));

    await tester.enterText(
      find.descendant(of: _input('max_rows'), matching: find.byType(EditableText)),
      'abc',
    );
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(find.text('Enter a whole number'), findsOneWidget);
    expect(submitted, isFalse);
    expect(controller.hasChanges, isTrue);
  });

  testWidgets('a corrected field clears its inline error without a second submit',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    final maxRows = find.descendant(
        of: _input('max_rows'), matching: find.byType(EditableText));
    await tester.enterText(maxRows, 'abc');
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    // The rejected value is shown inline and nothing was submitted.
    expect(find.text('Enter a whole number'), findsOneWidget);
    expect(received, isNull);

    // Correcting the field makes the controller's validation null again. The
    // inline message must clear on this edit, without a second submit: a form
    // that keeps showing "Enter a whole number" against a field it has already
    // accepted is not honestly showing inline errors.
    await tester.enterText(maxRows, '30');
    await tester.pumpAndSettle();

    expect(controller.validateText('max_rows', '30'), isNull);
    expect(find.text('Enter a whole number'), findsNothing);
  });

  testWidgets('editing a backend-rejected field clears its inline reason at once',
      (tester) async {
    configureView(tester);
    var attempts = 0;
    final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
    controller.setValue('endpoint', 'https://example.com');
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      attempts++;
      if (attempts == 1) {
        throw SettingsSaveException.fromResponse({
          'detail': {
            'code': 'settings_invalid',
            'fields': [
              {'key': 'max_rows', 'message': 'Max rows must be at most 10.'},
            ],
          },
        });
      }
    }));

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
          of: _field('max_rows'),
          matching: find.text('Max rows must be at most 10.')),
      findsOneWidget,
    );

    // setValue drops the controller's stale backend reason. The FormField must
    // drop its cached error text too, or the user keeps seeing a rejection for
    // a value they have already corrected.
    await tester.enterText(
      find.descendant(of: _input('max_rows'), matching: find.byType(EditableText)),
      '5',
    );
    await tester.pumpAndSettle();

    expect(controller.serverError('max_rows'), isNull);
    expect(
      find.descendant(
          of: _field('max_rows'),
          matching: find.text('Max rows must be at most 10.')),
      findsNothing,
    );
  });

  testWidgets('stale enum value is normalised and never written back',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(
      fieldJson: _fields(),
      values: {'mode': 'removed_choice'},
    );
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    final dropdown = tester.widget<DropdownButtonFormField<Object?>>(
      find.descendant(
          of: _input('mode'),
          matching: find.byType(DropdownButtonFormField<Object?>)),
    );
    expect(dropdown.initialValue, 'extended');

    // Satisfy the other required field so only enum validity can block submit.
    await tester.enterText(
      find.descendant(of: _input('endpoint'), matching: find.byType(EditableText)),
      'https://example.com',
    );
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    expect(received!.values['mode'], 'extended');
    expect(find.text('Choose a valid option'), findsNothing);
  });

  testWidgets('enum validator blocks submit for an out-of-schema value',
      (tester) async {
    configureView(tester);
    var submitted = false;
    final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
    // A caller may still put a value outside the descriptor into state (e.g.
    // an older cached config). The dropdown cannot display it, so the inline
    // validator — not the normalised display — must guard the save.
    controller.setValue('mode', 'removed_choice');
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      submitted = true;
    }));

    await tester.enterText(
      find.descendant(of: _input('endpoint'), matching: find.byType(EditableText)),
      'https://example.com',
    );
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(find.text('Choose a valid option'), findsOneWidget);
    expect(submitted, isFalse);
  });

  testWidgets('bare enum options stay a constrained choice, not free text',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller =
        SettingsFormController.fromDescriptor(fieldJson: _bareOptionFields());
    // A cached value outside the descriptor must be blocked by the inline
    // validator even though the dropdown itself can only show declared options.
    controller.setValue('mode', 'removed_choice');
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    final dropdown = tester.widget<DropdownButtonFormField<Object?>>(
      find.descendant(
          of: _input('mode'),
          matching: find.byType(DropdownButtonFormField<Object?>)),
    );
    // The dropdown can only show a declared choice, so it falls back to the
    // first one. That display normalisation must not hide the invalid state.
    expect(dropdown.initialValue, 'basic');

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(find.text('Choose a valid option'), findsOneWidget);
    expect(received, isNull);
  });

  testWidgets('backend field errors surface inline on an enum field',
      (tester) async {
    configureView(tester);
    var attempts = 0;
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
    // Satisfy local validation so the only rejection comes from the backend.
    controller.setValue('endpoint', 'https://example.com');
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      attempts++;
      if (attempts == 1) {
        throw SettingsSaveException.fromResponse({
          'detail': {
            'code': 'settings_invalid',
            'fields': [
              {'key': 'mode', 'message': 'Mode is not allowed by policy.'},
            ],
          },
        });
      }
      received = snapshot;
    }));

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(
        find.descendant(
            of: _input('mode'),
            matching: find.text('Mode is not allowed by policy.')),
        findsOneWidget);
    expect(received, isNull);
  });

  testWidgets('stringified enum option values render and submit typed',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(
      fieldJson: [
        {
          'key': 'priority',
          'type': 'enum',
          'default': 1,
          'options': [
            {'value': 1, 'label': 'Low'},
            {'value': 2, 'label': 'Normal'},
          ],
        },
      ],
      values: {'priority': '2'}, // cached config serialised the option as text
    );
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    // The dropdown's items hold ints; a String initialValue is not one of them.
    final dropdown = tester.widget<DropdownButtonFormField<Object?>>(
      find.descendant(
          of: _input('priority'),
          matching: find.byType(DropdownButtonFormField<Object?>)),
    );
    expect(dropdown.initialValue, 2);
    expect(dropdown.initialValue, isA<int>());

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    expect(received!.toPayload()['values']['priority'], 2);
    expect(received!.toPayload()['values']['priority'], isA<int>());
  });

  testWidgets('submission returns typed values, secret writes and clears dirty',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    await tester.enterText(
      find.descendant(of: _input('max_rows'), matching: find.byType(EditableText)),
      '30',
    );
    await tester.enterText(
      find.descendant(of: _input('endpoint'), matching: find.byType(EditableText)),
      'https://example.com',
    );
    await tester.enterText(
      find.descendant(of: _input('api_key'), matching: find.byType(EditableText)),
      'new-key',
    );
    expect(find.text('Unsaved changes'), findsOneWidget);

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    final snapshot = received!;
    expect(snapshot.values['max_rows'], 30);
    expect(snapshot.dirtyKeys, containsAll(['max_rows', 'endpoint', 'api_key']));
    expect(snapshot.secretWrites, {'api_key': 'new-key'});
    expect(snapshot.isDirty, isTrue);
    // markSaved folds the write into is_set and clears the dirty banner.
    expect(controller.isSecretSet('api_key'), isTrue);
    expect(find.text('Unsaved changes'), findsNothing);
    expect(controller.hasChanges, isFalse);
  });

  testWidgets('enabled_when disables a field and preserves its value',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    await tester.enterText(
      find.descendant(of: _input('endpoint'), matching: find.byType(EditableText)),
      'https://example.com',
    );
    await tester.enterText(
      find.descendant(of: _input('batch_size'), matching: find.byType(EditableText)),
      '10',
    );
    await tester.pump();
    bool batchReadOnly() => tester.widget<EditableText>(
          find.descendant(
              of: _input('batch_size'), matching: find.byType(EditableText)),
        ).readOnly;
    expect(batchReadOnly(), isFalse);

    // The descriptor disables batch_size whenever mode is unrestricted.
    await tester.tap(find.descendant(
        of: _input('mode'),
        matching: find.byType(DropdownButtonFormField<Object?>)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unrestricted').last);
    await tester.pumpAndSettle();

    expect(controller.isEnabled('batch_size'), isFalse);
    expect(batchReadOnly(), isTrue);
    expect(find.text('Disabled by current settings'), findsOneWidget);
    expect(controller.value('batch_size'), 10);

    // The preserved value is still submitted, never silently dropped.
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(received, isNotNull);
    expect(received!.values['batch_size'], 10);
  });

  testWidgets('a required-but-disabled field does not block a valid submit',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
    // allow_external makes batch_size required; unrestricted mode disables it.
    // The user cannot type into it, so it must not fail validation and block
    // the whole form. Its preserved value is still submitted.
    controller.setValue('allow_external', true);
    controller.setValue('mode', 'unrestricted');
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    await tester.enterText(
      find.descendant(of: _input('endpoint'), matching: find.byType(EditableText)),
      'https://example.com',
    );
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    expect(find.text('Required'), findsNothing);
    // The disabled field's kept value is still written, never silently dropped.
    expect(received!.values.containsKey('batch_size'), isTrue);
  });

  testWidgets('erasing a secret box submits no secret write', (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(fieldJson: [
      {'key': 'token', 'type': 'password', 'label': 'Token'},
    ]);
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    final input = find.descendant(
        of: _input('token'), matching: find.byType(EditableText));
    await tester.enterText(input, 'typed');
    await tester.pump();
    expect(controller.isDirty('token'), isTrue);
    expect(find.text('Unsaved changes'), findsOneWidget);

    await tester.enterText(input, '');
    await tester.pump();
    expect(controller.isDirty('token'), isFalse);
    expect(find.text('Unsaved changes'), findsNothing);

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    expect(received!.secretWrites, isEmpty);
    expect(controller.isSecretSet('token'), isFalse);
  });

  testWidgets(
      'a secret descriptor default is never prefilled, rendered or submitted',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(
        fieldJson: _secretDefaultFields());
    // A descriptor may echo a plaintext default for a write-only field. It must
    // be dropped at the model boundary, not merely ignored by this renderer: a
    // caller inspecting a spec must never find a credential in it.
    expect(controller.spec('api_key')!.defaultValue, isNull);
    expect(controller.spec('smtp_password')!.defaultValue, isNull);
    await tester.pumpWidget(_form(controller, onSubmit: (s) async {
      received = s;
    }));

    for (final key in ['api_key', 'smtp_password']) {
      final secret = tester.widget<TextFormField>(find.descendant(
          of: _input(key), matching: find.byType(TextFormField)));
      expect(secret.controller!.text, isEmpty, reason: key);
    }
    expect(find.text('Not set'), findsNWidgets(2));
    expect(find.textContaining('LEAK-THIS-SECRET-DEFAULT'), findsNothing);
    expect(find.textContaining('MUST-NEVER-CARRY-THIS-DEFAULT'), findsNothing);

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    final payload = jsonEncode(received!.toPayload());
    expect(payload, isNot(contains('LEAK-THIS-SECRET-DEFAULT')));
    expect(payload, isNot(contains('MUST-NEVER-CARRY-THIS-DEFAULT')));
    expect(payload, isNot(contains('secrets')));
  });

  testWidgets('clearing a required secret is blocked until a new value is set',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(
      fieldJson: [
        {'key': 'token', 'type': 'secret', 'label': 'Token', 'required': true},
      ],
      // The backend reports a secret as set; only its flag crosses the wire.
      resolvedFields: [
        {'key': 'token', 'type': 'secret', 'is_set': true},
      ],
    );
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    expect(controller.isSecretSet('token'), isTrue);
    await tester.tap(find.text('Clear'));
    await tester.pump();
    expect(controller.hasSecretClear('token'), isTrue);

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    // A pending clear unsets the secret, so "already set" can no longer satisfy
    // requiredness: the write must be blocked inline instead of clearing a
    // required credential and leaving the capability needing configuration.
    expect(find.text('Required'), findsOneWidget);
    expect(received, isNull);
    expect(controller.snapshot.secretWrites, {'token': null});

    // Setting a new value clears the rejection and lets the save through.
    await tester.enterText(
      find.descendant(
          of: _input('token'), matching: find.byType(EditableText)),
      'replacement',
    );
    await tester.pump();
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    expect(received!.secretWrites, {'token': 'replacement'});
    expect(find.text('Required'), findsNothing);
  });

  testWidgets('a pending secret clear or set is explicit before save',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(
      fieldJson: [
        {'key': 'token', 'type': 'secret', 'label': 'Token'},
      ],
      resolvedFields: [
        {'key': 'token', 'is_set': true},
      ],
    );
    await tester.pumpWidget(_form(controller, onSubmit: (s) async {
      received = s;
    }));

    // The badge is backend state: a set secret is reported as set, never its
    // value. With no edit there is no pending change to explain.
    expect(find.text('Set'), findsOneWidget);
    expect(find.textContaining('Will be'), findsNothing);

    // Clear queues a null write, but the backend state has not changed yet.
    // Show both facts so the user can see which write the save will send.
    await tester.tap(find.text('Clear'));
    await tester.pump();
    expect(controller.hasSecretClear('token'), isTrue);
    expect(find.textContaining('Will be cleared on save'), findsOneWidget);

    // Replacing the pending clear with a new value must retire its explanation.
    await tester.enterText(
      find.descendant(
          of: _input('token'), matching: find.byType(EditableText)),
      'replacement',
    );
    await tester.pump();
    expect(find.textContaining('Will be cleared on save'), findsNothing);
    expect(find.textContaining('Will be set on save'), findsOneWidget);

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    expect(received!.secretWrites, {'token': 'replacement'});
    // A successful save folds the write into set/unset state and leaves no
    // pending-change text behind.
    expect(find.text('Set'), findsOneWidget);
    expect(find.textContaining('Will be'), findsNothing);
  });

  testWidgets('structured json default renders valid JSON and saves without retyping',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(fieldJson: [
      {
        'key': 'payload',
        'type': 'json',
        'label': 'Payload',
        'default': {'a': 1, 'b': [2, 3]},
      },
    ]);
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    final input = tester.widget<TextFormField>(
      find.descendant(
          of: _input('payload'), matching: find.byType(TextFormField)),
    );
    // A structured default must render as JSON text, not Dart's `{a: 1}`
    // (which fails the field's own validator and blocks every save).
    expect(input.controller!.text, '{"a":1,"b":[2,3]}');

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    expect(find.text('Invalid JSON'), findsNothing);
    expect(received!.values['payload'], '{"a":1,"b":[2,3]}');
  });

  testWidgets('unknown field type is preserved read-only, not coerced',
      (tester) async {
    configureView(tester);
    final controller = SettingsFormController.fromDescriptor(fieldJson: [
      {'key': 'mystery', 'type': 'vector', 'default': {'x': 1}},
    ]);
    await tester.pumpWidget(_form(controller));

    expect(find.textContaining('Unsupported field type'), findsOneWidget);
    expect(find.textContaining('{"x":1}'), findsOneWidget);
  });

  testWidgets('unknown field type stays read-only and never reaches a submit payload',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(fieldJson: [
      {
        'key': 'mystery',
        'type': 'vector',
        'default': {'x': 1},
        // Even an editable timing cannot make an uninterpretable type writable.
        'apply': 'immediate',
      },
      {'key': 'label', 'type': 'string', 'default': 'ok'},
    ]);
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    // The unsupported value is explained and kept for inspection, but there is
    // no editor and no write-back for a type the host cannot re-serialise.
    expect(find.textContaining('Unsupported field type (unknown)'), findsOneWidget);
    expect(find.textContaining('{"x":1}'), findsOneWidget);
    expect(
        find.descendant(
            of: _input('mystery'), matching: find.byType(EditableText)),
        findsNothing);
    expect(controller.isReadOnly('mystery'), isTrue);

    await tester.enterText(
      find.descendant(of: _input('label'), matching: find.byType(EditableText)),
      'changed',
    );
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    final payload = received!.toPayload()['values'] as Map;
    expect(payload, containsPair('label', 'changed'));
    expect(payload, isNot(contains('mystery')));
    expect(controller.value('mystery'), {'x': 1});
  });

  testWidgets('renders backend-resolved flags without ever showing a secret value',
      (tester) async {
    configureView(tester);
    final controller = SettingsFormController.fromDescriptor(
      fieldJson: _fields(),
      values: {
        'max_rows': 20,
        'mode': 'extended',
        'endpoint': 'https://example.com',
      },
      resolvedFields: _resolvedSettingFields(),
    );
    // The descriptor would reveal this field; the resolved read hides it.
    controller.setValue('allow_external', true);
    await tester.pumpWidget(_form(controller));

    expect(_field('smtp_password'), findsNothing);
    expect(find.textContaining('MUST-NEVER-PREFILL-OR-RENDER'), findsNothing);
    expect(find.text('Source: Global policy'), findsOneWidget);
    expect(find.text('Source: Manifest default'), findsOneWidget);
    expect(find.text('Locked: policy locks the mode'), findsOneWidget);
    expect(
      find.descendant(
          of: _field('mode'), matching: find.text('Saved value needs attention')),
      findsOneWidget,
    );
    // Resolved apply timing (restart) wins over the descriptor's next_turn.
    expect(
      find.descendant(
          of: _field('mode'), matching: find.text('Restart required')),
      findsOneWidget,
    );

    // Policy-locked choices cannot be changed locally.
    final dropdown = tester.widget<DropdownButtonFormField<Object?>>(
      find.descendant(
          of: _input('mode'), matching: find.byType(DropdownButtonFormField<Object?>)),
    );
    expect(dropdown.onChanged, isNull);
    expect(controller.isDirty('mode'), isFalse);
    expect(controller.isDirty('endpoint'), isFalse);
    expect(controller.isDirty('allow_external'), isTrue);
  });

  testWidgets('groups descriptor fields under sections, ungrouped first',
      (tester) async {
    configureView(tester);
    final controller =
        SettingsFormController.fromDescriptor(fieldJson: _groupedFields());
    await tester.pumpWidget(_form(controller));

    expect(_field('label'), findsOneWidget);
    final networkHeader =
        find.byKey(const ValueKey('dynamic-group-network_access'));
    final credentialsHeader =
        find.byKey(const ValueKey('dynamic-group-credentials'));
    expect(networkHeader, findsOneWidget);
    expect(credentialsHeader, findsOneWidget);
    expect(find.text('Network access'), findsOneWidget);
    expect(find.text('Credentials'), findsOneWidget);

    // Ungrouped fields precede named sections; each header precedes its fields.
    final labelY = tester.getCenter(_field('label')).dy;
    final networkY = tester.getCenter(networkHeader).dy;
    final hostY = tester.getCenter(_field('host')).dy;
    final portY = tester.getCenter(_field('port')).dy;
    expect(labelY, lessThan(networkY));
    expect(networkY, lessThan(hostY));
    expect(hostY, lessThan(portY));
  });

  testWidgets('backend-preserved fields are reported read-only', (tester) async {
    configureView(tester);
    // Without unknown_fields there is nothing to explain.
    await tester.pumpWidget(
        _form(SettingsFormController.fromDescriptor(fieldJson: _fields())));
    expect(find.byKey(const ValueKey('dynamic-preserved-fields')), findsNothing);

    final read = jsonDecode(File(
            'test/capabilities/settings/fixtures/settings_resolved.json')
        .readAsStringSync()) as Map<String, dynamic>;
    final controller = SettingsFormController.fromDescriptor(
      fieldJson: _fields(),
      unknownFields: SettingsFormController.unknownFieldsFromRead(read),
    );
    await tester.pumpWidget(_form(controller));

    expect(find.byKey(const ValueKey('dynamic-preserved-fields')), findsOneWidget);
    expect(find.textContaining('legacy_flag'), findsOneWidget);
    expect(find.textContaining('not editable'), findsOneWidget);
    // Preserved keys are not rendered as editable fields and never enter state.
    expect(_field('legacy_flag'), findsNothing);
    expect(controller.value('legacy_flag'), isNull);
  });

  testWidgets('submission carries expected_revision from the resolved read',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final read = jsonDecode(File(
            'test/capabilities/settings/fixtures/settings_resolved.json')
        .readAsStringSync()) as Map<String, dynamic>;
    final controller = SettingsFormController.fromDescriptor(
      fieldJson: _fields(),
      values: {
        'max_rows': 20,
        'mode': 'extended',
        'endpoint': 'https://example.com',
      },
      resolvedFields: read['fields'] as List<dynamic>,
      configRevision: SettingsFormController.configRevisionFromRead(read),
    );
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    expect(received!.expectedRevision, 9);
    expect(received!.toPayload()['expected_revision'], 9);
  });

  testWidgets('a group with no visible fields renders no empty header',
      (tester) async {
    configureView(tester);
    final controller =
        SettingsFormController.fromDescriptor(fieldJson: _groupedFields());
    await tester.pumpWidget(_form(controller));

    // legacy_flag is hidden by its visible_when, so its whole section is absent.
    expect(find.byKey(const ValueKey('dynamic-group-legacy')), findsNothing);

    await tester.enterText(
      find.descendant(of: _field('label'), matching: find.byType(EditableText)),
      'show',
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('dynamic-group-legacy')), findsOneWidget);
    expect(_field('legacy_flag'), findsOneWidget);
  });

  testWidgets('number/path/directory/string_list/array render and submit typed values',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller =
        SettingsFormController.fromDescriptor(fieldJson: _typeFields());
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    for (final key in ['ratio', 'working_dir', 'cache_dir', 'tags', 'weights']) {
      expect(_field(key), findsOneWidget);
    }
    // cache_dir is required and starts empty: submit must be blocked inline.
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.text('Required'), findsOneWidget);
    expect(received, isNull);

    await tester.enterText(
      find.descendant(
          of: _input('cache_dir'), matching: find.byType(EditableText)),
      '/var/cache',
    );
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    expect(received!.values['ratio'], 0.5);
    expect(received!.values['working_dir'], '/tmp');
    expect(received!.values['cache_dir'], '/var/cache');
    expect(received!.values['tags'], ['a']);
    expect(received!.values['weights'], [1, 2]);
  });

  testWidgets('number and list constraints surface inline and block submit',
      (tester) async {
    configureView(tester);
    var submitted = false;
    final controller =
        SettingsFormController.fromDescriptor(fieldJson: _typeFields());
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      submitted = true;
    }));

    await tester.enterText(
      find.descendant(of: _input('cache_dir'), matching: find.byType(EditableText)),
      '/var/cache',
    );
    await tester.enterText(
      find.descendant(of: _input('ratio'), matching: find.byType(EditableText)),
      '2',
    );
    await tester.enterText(
      find.descendant(of: _input('tags'), matching: find.byType(EditableText)),
      'a, b, c, d',
    );
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(find.text('Must be at most 1'), findsOneWidget);
    expect(find.text('Select at most 3 items'), findsOneWidget);
    expect(submitted, isFalse);
  });

  testWidgets('emptying list editors keeps typed arrays, not null clears',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(fieldJson: [
      {
        'key': 'tags',
        'type': 'string_list',
        'default': ['a'],
        'min_items': 1,
      },
      {'key': 'hosts', 'type': 'host_list', 'default': ['localhost']},
    ]);
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    await tester.enterText(
      find.descendant(of: _input('tags'), matching: find.byType(EditableText)),
      '',
    );
    await tester.enterText(
      find.descendant(of: _input('hosts'), matching: find.byType(EditableText)),
      '',
    );
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    // A blank box is an empty collection, so min_items still applies inline
    // instead of being silently skipped as an absent value.
    expect(find.text('Select at least 1 items'), findsOneWidget);
    expect(received, isNull);
    expect(controller.value('tags'), isA<List>());
    expect(controller.value('hosts'), isA<List>());
    expect(controller.value('hosts'), isEmpty);

    // Fixing the constrained field must not turn the other blank list into an
    // explicit null write: the settings PUT reads null as "clear", which is not
    // valid for a non-nullable array field (CAPABILITY_PLUGIN_API.md §7.2).
    await tester.enterText(
      find.descendant(of: _input('tags'), matching: find.byType(EditableText)),
      'a',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(received, isNotNull);
    final payload = received!.toPayload()['values'] as Map<String, dynamic>;
    expect(payload['hosts'], isA<List>());
    expect(payload['hosts'], isEmpty);
  });

  testWidgets('non-finite number input surfaces inline and blocks submit',
      (tester) async {
    configureView(tester);
    var submitted = false;
    final controller = SettingsFormController.fromDescriptor(fieldJson: [
      // No min/max: the only reason this is invalid is that it is not a
      // finite number, which jsonEncode cannot serialise for the settings PUT.
      {'key': 'budget', 'type': 'number', 'default': 2.5},
    ]);
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      submitted = true;
    }));

    await tester.enterText(
      find.descendant(of: _input('budget'), matching: find.byType(EditableText)),
      'Infinity',
    );
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(find.text('Enter a number'), findsOneWidget);
    expect(submitted, isFalse);
    // The rejected draft stays in the box for correction; no unsendable value
    // is emitted to the caller.
    final editable = tester.widget<EditableText>(find.descendant(
        of: _input('budget'), matching: find.byType(EditableText)));
    expect(editable.controller.text, 'Infinity');
  });

  testWidgets('backend field errors appear inline on the exact fields',
      (tester) async {
    configureView(tester);
    var attempts = 0;
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
    // Satisfy local validation so the rejection can only come from the backend.
    controller.setValue('endpoint', 'https://example.com');
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      attempts++;
      if (attempts == 1) {
        throw SettingsSaveException.fromResponse({
          'detail': {
            'code': 'settings_invalid',
            'fields': [
              {'key': 'max_rows', 'message': 'Max rows must be at most 10.'},
              {'key': 'endpoint', 'message': 'Host is blocked'},
            ],
          },
        });
      }
      received = snapshot;
    }));

    await tester.ensureVisible(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(
        find.descendant(
            of: _field('max_rows'),
            matching: find.text('Max rows must be at most 10.')),
        findsOneWidget);
    expect(
        find.descendant(
            of: _field('endpoint'), matching: find.text('Host is blocked')),
        findsOneWidget);
    expect(find.textContaining('Failed to save:'), findsOneWidget);
    expect(received, isNull);
  });

  testWidgets('a corrected field clears its error and a retry saves cleanly',
      (tester) async {
    configureView(tester);
    var attempts = 0;
    final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
    controller.setValue('endpoint', 'https://example.com');
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      attempts++;
      if (attempts == 1) {
        throw SettingsSaveException('Rejected', fieldErrors: {
          'max_rows': 'Max rows must be at most 10.',
          'endpoint': 'Host is blocked',
        });
      }
    }));

    Future<void> submit() async {
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
    }

    await submit();
    expect(find.text('Max rows must be at most 10.'), findsOneWidget);
    expect(find.text('Host is blocked'), findsOneWidget);

    await tester.enterText(
      find.descendant(
          of: _input('max_rows'), matching: find.byType(EditableText)),
      '30',
    );
    await tester.enterText(
      find.descendant(
          of: _input('endpoint'), matching: find.byType(EditableText)),
      'https://other.example.com',
    );
    await tester.pump();

    // Editing drops only that field's stale backend reason; local validation
    // takes over so the user can actually retry the all-or-nothing save.
    expect(controller.validateText('max_rows', '30'), isNull);
    expect(
        controller.validateText('endpoint', 'https://other.example.com'), isNull);

    await submit();
    expect(attempts, 2);
    expect(find.text('Max rows must be at most 10.'), findsNothing);
    expect(find.text('Host is blocked'), findsNothing);
    expect(find.textContaining('Failed to save:'), findsNothing);
    expect(controller.hasChanges, isFalse);
  });

  testWidgets('a revision conflict is visible and an explicit retry carries the fresh revision',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    var attempts = 0;
    final controller = SettingsFormController.fromDescriptor(
      fieldJson: _fields(),
      values: {
        'max_rows': 20,
        'mode': 'extended',
        'endpoint': 'https://example.com',
      },
      configRevision: 7,
    );
    controller.setValue('max_rows', 30); // unsaved edit must survive the conflict
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      attempts++;
      if (attempts == 1) {
        throw SettingsRevisionConflict(
          'Settings were rejected (revision_conflict)',
          currentRevision: 8,
          changedFields: ['max_rows', 'allow_external'],
        );
      }
      received = snapshot;
    }));

    Future<void> submit() async {
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
    }

    await submit();
    // The conflict is explained with the fields that changed meanwhile — not
    // silently swallowed as a generic failure, and not auto-retried.
    expect(
        find.textContaining('Changed on server: max_rows, allow_external'),
        findsOneWidget);
    expect(received, isNull);
    expect(attempts, 1);
    expect(controller.hasChanges, isTrue);

    // The caller rebases only after showing the conflict; the retry keeps the
    // draft and succeeds against the server's current revision.
    controller.rebaseExpectedRevision(8);
    await submit();
    expect(received, isNotNull);
    expect(received!.expectedRevision, 8);
    expect(received!.toPayload()['values']['max_rows'], 30);
    expect(controller.hasChanges, isFalse);
    expect(find.textContaining('Changed on server:'), findsNothing);
  });

  testWidgets('descriptor policy locks are explained, read-only and never submitted',
      (tester) async {
    configureView(tester);
    final controller = SettingsFormController.fromDescriptor(
      fieldJson: _lockedFields(),
      resolvedFields: _lockedResolved(),
    );
    SettingsSnapshot? submitted;
    await tester.pumpWidget(_form(controller, onSubmit: (s) async {
      submitted = s;
    }));

    // Both locked fields name the policy layer that locked them, so the user
    // can answer "why is this inert / who locked it" without guessing.
    expect(
      find.descendant(
          of: _field('max_rows'), matching: find.text('Locked by: global_policy')),
      findsOneWidget,
    );
    expect(
      find.descendant(
          of: _field('smtp_password'),
          matching: find.text('Locked by: global_policy')),
      findsOneWidget,
    );

    // The controls are inert: a `locked_by` declaration cannot be edited away.
    TextField inputFor(String key) => tester.widget<TextField>(
          find.descendant(of: _input(key), matching: find.byType(TextField)),
        );
    expect(inputFor('max_rows').readOnly, isTrue);
    expect(inputFor('smtp_password').readOnly, isTrue);

    // The editable field still saves; neither the locked value nor the locked
    // secret reaches the PUT.
    await tester.enterText(
      find.descendant(
          of: _input('endpoint'), matching: find.byType(TextFormField)),
      'https://changed.example.com',
    );
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(submitted, isNotNull);
    final payload = submitted!.toPayload();
    expect(payload['values'], {'endpoint': 'https://changed.example.com'});
    expect(payload['values'], isNot(contains('max_rows')));
    expect(payload, isNot(contains('secrets')));
  });

  testWidgets('step and decimals violations surface inline and block submit',
      (tester) async {
    configureView(tester);
    SettingsSnapshot? received;
    final controller = SettingsFormController.fromDescriptor(
        fieldJson: _numericConstraintFields());
    await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
      received = snapshot;
    }));

    Future<void> submit() async {
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
    }

    // Descriptor defaults are on-grid, so an untouched form saves cleanly.
    await submit();
    expect(received, isNotNull);
    expect((received!.toPayload()['values'] as Map)['batch'], 5);

    received = null;
    await tester.enterText(
      find.descendant(of: _input('batch'), matching: find.byType(EditableText)),
      '7',
    );
    await tester.enterText(
      find.descendant(of: _input('ratio'), matching: find.byType(EditableText)),
      '0.3',
    );
    await tester.enterText(
      find.descendant(of: _input('precision'), matching: find.byType(EditableText)),
      '0.125',
    );
    await submit();

    expect(
        find.descendant(
            of: _field('batch'), matching: find.text('Must be a multiple of 5')),
        findsOneWidget);
    expect(
        find.descendant(
            of: _field('ratio'),
            matching: find.text('Must be a multiple of 0.25')),
        findsOneWidget);
    expect(
        find.descendant(
            of: _field('precision'),
            matching: find.text('Use at most 2 decimal places')),
        findsOneWidget);
    expect(received, isNull);

    // On-grid corrections clear every inline reason and let the save through.
    await tester.enterText(
      find.descendant(of: _input('batch'), matching: find.byType(EditableText)),
      '10',
    );
    await tester.enterText(
      find.descendant(of: _input('ratio'), matching: find.byType(EditableText)),
      '0.75',
    );
    await tester.enterText(
      find.descendant(of: _input('precision'), matching: find.byType(EditableText)),
      '0.12',
    );
    await submit();

    expect(received, isNotNull);
    final payload = received!.toPayload()['values'] as Map<String, dynamic>;
    expect(payload['batch'], 10);
    expect(payload['batch'], isA<int>());
    expect(payload['ratio'], 0.75);
    expect(payload['precision'], 0.12);
    expect(find.text('Must be a multiple of 5'), findsNothing);
  });

  testWidgets('backend problems render inline on the exact invalid field',
      (tester) async {
    configureView(tester);
    final read = jsonDecode(File(
            'test/capabilities/settings/fixtures/settings_problems.json')
        .readAsStringSync()) as Map<String, dynamic>;
    final controller = SettingsFormController.fromDescriptor(
      fieldJson: _fields(),
      resolvedFields: read['fields'] as List<dynamic>,
    );
    await tester.pumpWidget(_form(controller));

    // The backend's reasons arrive on a resolved read, not a rejected write.
    // They must reach the exact field so an invalid stored value is explainable
    // instead of a dead end (VISION principle 10).
    expect(
      find.descendant(
          of: _field('endpoint'),
          matching: find.text('Problem: Endpoint must use https.')),
      findsOneWidget,
    );
    expect(
      find.descendant(
          of: _field('endpoint'),
          matching: find.text('Problem: Host is blocked by policy.')),
      findsOneWidget,
    );
    expect(
      find.descendant(
          of: _field('mode'),
          matching: find.text(
              'Problem: Mode is no longer supported by this plugin version.')),
      findsOneWidget,
    );
    // A reason stays on its own field; no stale text on a valid one, and a
    // secret field never renders a problem (or any leaked value) while valid.
    expect(
        find.descendant(
            of: _field('max_rows'), matching: find.textContaining('Problem:')),
        findsNothing);
    expect(find.textContaining('SECRET-PROBLEM-MUST-NOT-RENDER'), findsNothing);
  });

  group('deprecated field declarations', () {
    testWidgets('deprecation and its replacement render on the exact field',
        (tester) async {
      configureView(tester);
      final controller = SettingsFormController.fromDescriptor(
          fieldJson: _deprecatedFields());
      await tester.pumpWidget(_form(controller));

      // The descriptor declares both facts; the form echoes them verbatim on
      // the field they describe, matching the agent settings surface, so the
      // user can explain that the value still applies but is on its way out.
      expect(
        find.descendant(
            of: _field('legacy_mode'), matching: find.text('Deprecated')),
        findsOneWidget,
      );
      expect(
        find.descendant(
            of: _field('legacy_mode'),
            matching: find.text('Replaced by: mode')),
        findsOneWidget,
      );
      expect(
          find.descendant(
              of: _field('mode'), matching: find.text('Deprecated')),
          findsNothing);
    });

    testWidgets('a malformed replacement is not fabricated into a key',
        (tester) async {
      configureView(tester);
      final controller = SettingsFormController.fromDescriptor(
          fieldJson: _deprecatedFields());
      await tester.pumpWidget(_form(controller));

      // `deprecated: "true"` is still honoured, but `replaced_by: 42` is not a
      // field key: only the deprecation is shown, never "Replaced by: 42".
      expect(
        find.descendant(
            of: _field('legacy_note'), matching: find.text('Deprecated')),
        findsOneWidget,
      );
      expect(
        find.descendant(
            of: _field('legacy_note'),
            matching: find.textContaining('Replaced by:')),
        findsNothing,
      );
    });

    testWidgets('a deprecated field stays editable and its value is submitted',
        (tester) async {
      configureView(tester);
      SettingsSnapshot? submitted;
      final controller = SettingsFormController.fromDescriptor(
          fieldJson: _deprecatedFields());
      await tester.pumpWidget(_form(controller, onSubmit: (s) async {
        submitted = s;
      }));

      final input = find.descendant(
          of: _input('legacy_mode'), matching: find.byType(TextFormField));
      expect(
        tester.widget<TextField>(
          find.descendant(of: _input('legacy_mode'), matching: find.byType(TextField)),
        ).readOnly,
        isFalse,
      );
      await tester.enterText(input, 'changed');
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      // Deprecation is a declaration, not a lock or a backend-owned value: the
      // backend alone decides when the setting stops applying.
      expect(submitted, isNotNull);
      expect(submitted!.toPayload()['values']['legacy_mode'], 'changed');
    });
  });

  group('keyboard input is not silently rewritten', () {
    testWidgets('technical text and secret inputs disable autocorrect, '
        'suggestions and sentence-case capitalisation', (tester) async {
      configureView(tester);
      final controller = SettingsFormController.fromDescriptor(
        fieldJson: [
          {
            'key': 'endpoint',
            'type': 'string',
            'label': 'Endpoint',
            'pattern': r'^https://',
            'required': true,
          },
          {'key': 'api_key', 'type': 'secret', 'label': 'API key'},
        ],
      );
      await tester.pumpWidget(_form(controller));

      // A mobile keyboard's default sentence capitalisation would turn
      // `https://…` into `Https://…` (failing this field's own pattern) and a
      // typed secret such as `hunter2` into `Hunter2`, silently corrupting a
      // credential with no hint that the input was altered. Technical settings
      // and secrets must request byte-for-byte input, exactly like the shared
      // PasswordField/AppTextField primitives do.
      for (final key in ['endpoint', 'api_key']) {
        final editable = tester.widget<EditableText>(find.descendant(
          of: _input(key),
          matching: find.byType(EditableText),
        ));
        expect(editable.textCapitalization, TextCapitalization.none,
            reason: '$key must not be sentence-cased by the keyboard');
        expect(editable.autocorrect, isFalse,
            reason: '$key must not be autocorrected by the keyboard');
        expect(editable.enableSuggestions, isFalse,
            reason: '$key must not offer keyboard suggestions');
      }
    });
  });

  group('a choiceless enum is explained read-only, never a free-text write', () {
    testWidgets('it renders an unsupported card with no editable input',
        (tester) async {
      configureView(tester);
      final controller =
          SettingsFormController.fromDescriptor(fieldJson: _noOptionEnumFields());
      await tester.pumpWidget(_form(controller));

      // A descriptor can declare `type: enum` but no options. There is no
      // dropdown to render and no constrained choice to validate against, so
      // the field must degrade to an explained read-only value — not an
      // ordinary text box that would write an arbitrary string into an enum.
      expect(
          find.textContaining('Enum has no declared choices'), findsOneWidget);
      expect(find.textContaining('"basic"'), findsOneWidget);
      expect(
          find.descendant(
              of: _input('mode'), matching: find.byType(EditableText)),
          findsNothing);
      expect(
          find.descendant(
              of: _input('mode'),
              matching: find.byType(DropdownButtonFormField<Object?>)),
          findsNothing);
    });

    testWidgets('a submit cannot write it while ordinary fields still save',
        (tester) async {
      configureView(tester);
      SettingsSnapshot? received;
      final controller =
          SettingsFormController.fromDescriptor(fieldJson: _noOptionEnumFields());
      await tester.pumpWidget(_form(controller, onSubmit: (s) async {
        received = s;
      }));

      await tester.enterText(
        find.descendant(
            of: _input('endpoint'), matching: find.byType(EditableText)),
        'https://changed.example.com',
      );
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(received, isNotNull);
      final payload = received!.toPayload()['values'] as Map<String, dynamic>;
      expect(payload, {'endpoint': 'https://changed.example.com'});
      expect(payload, isNot(contains('mode')));
    });
  });

  group('editing while a save is in flight', () {
    testWidgets('an edit made during an in-flight save stays dirty after success',
        (tester) async {
      configureView(tester);
      final gate = Completer<void>();
      final submissions = <SettingsSnapshot>[];
      final controller = SettingsFormController.fromDescriptor(fieldJson: _fields());
      await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
        submissions.add(snapshot);
        if (submissions.length == 1) await gate.future;
      }));

      // A valid first submission: max_rows changed, required endpoint filled.
      await tester.enterText(
        find.descendant(
            of: _input('max_rows'), matching: find.byType(EditableText)),
        '30',
      );
      await tester.enterText(
        find.descendant(
            of: _input('endpoint'), matching: find.byType(EditableText)),
        'https://example.com',
      );
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pump(); // the write is still pending

      // The user keeps working while the request is in flight. This edit was
      // never in the snapshot the writer received, so a successful save must
      // not silently mark it as persisted.
      await tester.enterText(
        find.descendant(
            of: _input('extra'), matching: find.byType(EditableText)),
        '{"b": 2}',
      );
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();

      expect(submissions, hasLength(1));
      expect(controller.value('max_rows'), 30);
      expect(controller.isDirty('max_rows'), isFalse);
      expect(controller.value('extra'), '{"b": 2}');
      expect(controller.isDirty('extra'), isTrue,
          reason: 'an edit made after the snapshot was taken was not saved');
      expect(find.text('Unsaved changes'), findsOneWidget);

      // A second submit persists exactly that edit instead of losing it to the
      // first save's dirty reset.
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(submissions, hasLength(2));
      expect(submissions.last.toPayload()['values']['extra'], '{"b": 2}');
      expect(controller.hasChanges, isFalse);
    });

    testWidgets('a rejection arriving after a correction does not block the retry',
        (tester) async {
      configureView(tester);
      final gate = Completer<void>();
      var attempts = 0;
      final submitted = <SettingsSnapshot>[];
      final controller =
          SettingsFormController.fromDescriptor(fieldJson: _fields());
      await tester.pumpWidget(_form(controller, onSubmit: (snapshot) async {
        attempts++;
        submitted.add(snapshot);
        if (attempts == 1) {
          await gate.future;
          // The backend rejected the value it actually received, not the one
          // the user has since typed over it.
          throw SettingsSaveException('Settings were rejected', fieldErrors: {
            'max_rows': 'Not allowed by policy',
          });
        }
      }));

      await tester.enterText(
        find.descendant(
            of: _input('max_rows'), matching: find.byType(EditableText)),
        '30',
      );
      await tester.enterText(
        find.descendant(
            of: _input('endpoint'), matching: find.byType(EditableText)),
        'https://example.com',
      );
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pump(); // the write is still pending

      // While the request is in flight the user corrects the rejected field.
      await tester.enterText(
        find.descendant(
            of: _input('max_rows'), matching: find.byType(EditableText)),
        '31',
      );
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();

      // The reason belongs to the old value. It must not surface on the
      // corrected field and block a retry of the value the backend never saw.
      expect(controller.serverError('max_rows'), isNull);
      expect(find.text('Not allowed by policy'), findsNothing);
      expect(controller.value('max_rows'), 31);

      await tester.ensureVisible(find.byType(FilledButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(attempts, 2);
      expect(submitted.last.toPayload()['values']['max_rows'], 31);
      expect(controller.hasChanges, isFalse);
    });
  });

  group('a consumed secret draft never lingers in the editor', () {
    testWidgets('the box is cleared after a save, but a newer in-flight draft '
        'survives until it is saved', (tester) async {
      configureView(tester);
      final gate = Completer<void>();
      var attempts = 0;
      final controller =
          SettingsFormController.fromDescriptor(fieldJson: _fields());
      await tester.pumpWidget(_form(controller, onSubmit: (_) async {
        attempts++;
        if (attempts == 1) await gate.future;
      }));

      final secretInput =
          find.descendant(of: _input('api_key'), matching: find.byType(EditableText));
      await tester.enterText(
        find.descendant(
            of: _input('endpoint'), matching: find.byType(EditableText)),
        'https://example.com',
      );
      await tester.enterText(secretInput, 'new-key');

      await tester.ensureVisible(find.byType(FilledButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pump(); // the secret write is still in flight

      // A newer credential typed over the submitted one was not part of that
      // write. It must stay in the editor because the controller still holds
      // it as an unsaved draft — markSaved must not discard it.
      await tester.enterText(secretInput, 'newer-key');
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();

      expect(controller.isSecretSet('api_key'), isTrue);
      expect(controller.secretDraft('api_key'), 'newer-key');
      expect(controller.isDirty('api_key'), isTrue);
      expect(
        tester.widget<TextFormField>(
          find.descendant(
              of: _input('api_key'), matching: find.byType(TextFormField)),
        ).controller!.text,
        'newer-key',
      );
      expect(find.text('Will be set on save'), findsOneWidget);

      // Saving that draft consumes it. The badge now says the secret is set,
      // so the plaintext must leave the editor instead of lingering next to a
      // clean form with no pending-write hint.
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(attempts, 2);
      expect(controller.isSecretSet('api_key'), isTrue);
      expect(controller.secretDraft('api_key'), isNull);
      expect(controller.hasChanges, isFalse);
      expect(
        tester.widget<TextFormField>(
          find.descendant(
              of: _input('api_key'), matching: find.byType(TextFormField)),
        ).controller!.text,
        isEmpty,
      );
      expect(find.text('Will be set on save'), findsNothing);
    });
  });
}
