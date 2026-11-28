import 'dart:convert';
import 'dart:io';

import 'package:cognithor_frontend/capabilities/settings/settings_schema.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _fixture(String name) =>
    jsonDecode(File('test/capabilities/settings/fixtures/$name').readAsStringSync())
        as Map<String, dynamic>;

List<dynamic> get _v2Fields => (_fixture('plugin_v2_dynamic.json')
        ['installation_settings'] as Map<String, dynamic>)['fields'] as List<dynamic>;

SettingsFieldSpec _spec(String key) => SettingsFieldSpec.fromJson(
      _v2Fields.firstWhere((f) => (f as Map)['key'] == key),
    );

List<dynamic> get _typeFields => (_fixture('plugin_v2_types.json')
        ['installation_settings'] as Map<String, dynamic>)['fields'] as List<dynamic>;

List<dynamic> get _stringyFields => (_fixture('plugin_v2_stringy_flags.json')
        ['installation_settings'] as Map<String, dynamic>)['fields'] as List<dynamic>;

List<dynamic> get _stringyNumberFields =>
    (_fixture('plugin_v2_stringy_numbers.json')['installation_settings']
        as Map<String, dynamic>)['fields'] as List<dynamic>;

List<dynamic> get _stringyStructuredFields =>
    (_fixture('plugin_v2_stringy_structured.json')['installation_settings']
        as Map<String, dynamic>)['fields'] as List<dynamic>;

List<dynamic> get _stringyListFields =>
    (_fixture('plugin_v2_stringy_lists.json')['installation_settings']
        as Map<String, dynamic>)['fields'] as List<dynamic>;

List<dynamic> get _lockedFields => (_fixture('plugin_v2_locked.json')
        ['installation_settings'] as Map<String, dynamic>)['fields'] as List<dynamic>;

List<dynamic> get _deprecatedFields =>
    (_fixture('plugin_v2_deprecated.json')['installation_settings']
        as Map<String, dynamic>)['fields'] as List<dynamic>;

List<dynamic> get _secretDefaultFields =>
    (_fixture('plugin_v2_secret_default.json')['installation_settings']
        as Map<String, dynamic>)['fields'] as List<dynamic>;

List<dynamic> get _noOptionEnumFields =>
    (_fixture('plugin_v2_enum_no_options.json')['installation_settings']
        as Map<String, dynamic>)['fields'] as List<dynamic>;

List<dynamic> get _lockedResolved =>
    (_fixture('plugin_v2_locked.json')['resolved'] as Map<String, dynamic>)['fields']
        as List<dynamic>;

SettingsFieldSpec _typeSpec(String key) => SettingsFieldSpec.fromJson(
      _typeFields.firstWhere((f) => (f as Map)['key'] == key),
    );

List<dynamic> get _numericConstraints =>
    (_fixture('plugin_v2_numeric_constraints.json')['installation_settings']
        as Map<String, dynamic>)['fields'] as List<dynamic>;

SettingsFieldSpec _constraintSpec(String key) =>
    SettingsFieldSpec.fromJson(_numericConstraints
        .firstWhere((f) => (f as Map)['key'] == key));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('field spec parsing (defensive, descriptor-driven)', () {
    test('parses v2 types, constraints, timing, conditions and options', () {
      final fields = _v2Fields.map(SettingsFieldSpec.fromJson).toList();
      expect(fields, hasLength(12));

      final maxRows = fields.firstWhere((f) => f.key == 'max_rows');
      expect(maxRows.type, SettingsFieldType.integer);
      expect(maxRows.min, 1);
      expect(maxRows.max, 50);
      expect(maxRows.apply, SettingsApplyTiming.immediate);

      final mode = fields.firstWhere((f) => f.key == 'mode');
      expect(mode.type, SettingsFieldType.enumType);
      expect(mode.options.map((o) => o.value),
          ['basic', 'extended', 'unrestricted']);
      expect(mode.apply, SettingsApplyTiming.nextTurn);

      final password = fields.firstWhere((f) => f.key == 'smtp_password');
      expect(password.isSecret, isTrue);
      expect(password.visibleWhen, isNotNull);
      final batch = fields.firstWhere((f) => f.key == 'batch_size');
      expect(batch.requiredWhen, isNotNull);
      expect(batch.enabledWhen, isNotNull);

      final hosts = fields.firstWhere((f) => f.key == 'hosts');
      expect(hosts.type, SettingsFieldType.hostList);
      expect(hosts.apply, SettingsApplyTiming.restart);
    });

    test('bare enum options are a constrained choice, not free text', () {
      final fields = (_fixture('plugin_v2_bare_options.json')
              ['installation_settings'] as Map<String, dynamic>)['fields']
          as List<dynamic>;
      final mode = SettingsFieldSpec.fromJson(fields.single);

      expect(mode.type, SettingsFieldType.enumType);
      expect(mode.options.map((o) => o.value),
          ['basic', 'extended', 'unrestricted']);
      expect(mode.options.map((o) => o.label),
          ['basic', 'extended', 'unrestricted']);
      expect(SettingsValidator.validate(mode, 'extended'), isNull);
      expect(SettingsValidator.validate(mode, 'bogus'), 'Choose a valid option');
    });

    test('adapts v1 config_schema names/enum and tolerates malformed entries', () {
      final schema = _fixture('plugin_v1_config_schema.json');
      final manifest = schema['manifest'] as Map<String, dynamic>;
      final raw = manifest['config_schema'] as List<dynamic>;
      final fields = raw.map(SettingsFieldSpec.fromJson).toList();

      expect(fields.first.key, 'op');
      expect(fields.first.options.map((o) => o.value), ['send', 'inbox']);
      expect(fields.first.defaultValue, 'inbox');
      expect(fields[1].type, SettingsFieldType.integer);
      expect(fields[2].type, SettingsFieldType.boolean);

      // A numeric key/label and a non-list `enum` must not throw.
      expect(fields[3].key, '42');
      expect(fields[3].label, '99');
      expect(fields[3].options, isEmpty);
      // A non-map entry degrades to an empty spec.
      expect(fields[4].key, '');
      expect(fields[4].type, SettingsFieldType.string);
    });

    test('unknown field types and apply timings stay explicit', () {
      final spec = SettingsFieldSpec.fromJson({
        'key': 'future',
        'type': 'vector',
        'apply': 'after_reboot',
      });
      expect(spec.type, SettingsFieldType.unknown);
      expect(spec.apply, SettingsApplyTiming.unknown);
      expect(applyTimingLabel(spec.apply), 'Timing unknown');
      expect(applyTimingLabel(SettingsApplyTiming.nextTurn), 'Applies next turn');
      expect(applyTimingLabel(SettingsApplyTiming.restart), 'Restart required');
    });

    test('descriptor policy lock layers are parsed defensively', () {
      final fields = _lockedFields.map(SettingsFieldSpec.fromJson).toList();
      expect(fields.firstWhere((f) => f.key == 'max_rows').lockedBy,
          ['global_policy']);
      expect(fields.firstWhere((f) => f.key == 'endpoint').lockedBy, isEmpty);

      // Only non-empty strings are declared layers. A scalar is not a list of
      // layers; malformed entries are skipped, never fabricated into a lock.
      final mixed = SettingsFieldSpec.fromJson({
        'key': 'mixed',
        'type': 'string',
        'locked_by': [7, '', 'global_policy', null, {'layer': 'x'}],
      });
      expect(mixed.lockedBy, ['global_policy']);
      expect(mixed.isReadOnly, isTrue);
      final scalar = SettingsFieldSpec.fromJson({
        'key': 'scalar',
        'type': 'string',
        'locked_by': 'global_policy',
      });
      expect(scalar.lockedBy, isEmpty);
      expect(scalar.isReadOnly, isFalse);
    });
  });

  group('small condition evaluator', () {
    SettingsEvalContext ctx(Map<String, dynamic> values,
            {Set<String> states = const {}, Set<String> permissions = const {}}) =>
        SettingsEvalContext(values: values, states: states, permissions: permissions);

    SettingsCondition cond(Map<String, dynamic> raw) => SettingsCondition(raw);

    test('comparison ops work on booleans, numbers and strings', () {
      final values = {'flag': true, 'count': 2, 'mode': 'extended'};
      expect(cond({'field': 'flag', 'op': 'eq', 'value': true}).evaluate(ctx(values)),
          isTrue);
      expect(cond({'field': 'count', 'op': 'gt', 'value': 1}).evaluate(ctx(values)),
          isTrue);
      expect(cond({'field': 'count', 'op': 'lt', 'value': 1}).evaluate(ctx(values)),
          isFalse);
      expect(cond({'field': 'count', 'op': 'eq', 'value': 2.0})
          .evaluate(ctx(values)), isTrue);
      expect(cond({'field': 'mode', 'op': 'neq', 'value': 'basic'})
          .evaluate(ctx(values)), isTrue);
      expect(cond({'field': 'mode', 'op': 'in', 'value': ['basic', 'extended']})
          .evaluate(ctx(values)), isTrue);
      expect(cond({'field': 'mode', 'op': 'not_in', 'value': ['basic']})
          .evaluate(ctx(values)), isTrue);
      expect(cond({'field': 'mode', 'op': 'matches', 'value': '^ext'})
          .evaluate(ctx(values)), isTrue);
      expect(cond({'field': 'mode', 'op': 'matches', 'value': '[unclosed'})
          .evaluate(ctx(values)), isFalse);
      expect(cond({'field': 'count', 'op': 'exists'}).evaluate(ctx(values)), isTrue);
    });

    test('all/any/not, state and permission compose', () {
      final c = ctx({'a': 1, 'b': 2},
          states: {'enabled'}, permissions: {'net.smtp'});
      expect(
          cond({
            'all': [
              {'field': 'a', 'op': 'eq', 'value': 1},
              {'state': 'enabled'},
            ]
          }).evaluate(c),
          isTrue);
      expect(
          cond({
            'any': [
              {'permission': 'net.smtp'},
              {'state': 'enabled'},
            ]
          }).evaluate(c),
          isTrue);
      // An unknown branch is a descriptor error, not a silent true: even when
      // another branch matches, the whole condition stays unexplainable.
      expect(
          cond({
            'any': [
              {'permission': 'net.smtp'},
              {'field': 'missing', 'op': 'exists'},
            ]
          }).evaluate(c),
          isFalse);
      expect(cond({'not': {'state': 'disabled'}}).evaluate(c), isTrue);
      expect(cond({'state': ['disabled', 'enabled']}).evaluate(c), isTrue);
    });

    test('unknown fields, empty conditions and unknown ops never mean true', () {
      expect(cond({}).evaluate(ctx({})), isFalse);
      expect(cond({'field': 'missing', 'op': 'eq', 'value': 1})
          .evaluate(ctx({'other': 1})), isFalse);
      expect(cond({'field': 'a', 'op': 'bogus', 'value': 1})
          .evaluate(ctx({'a': 1})), isFalse);
      expect(cond({'all': const []}).evaluate(ctx({})), isFalse);
    });

    test('not never turns an unknown field or op into a silent true', () {
      final c = ctx({'mode': 'basic'});
      // A missing field is a descriptor error. Inverted, its plain `false`
      // would otherwise reveal a field the backend never resolved.
      expect(
          cond({'not': {'field': 'missing', 'op': 'eq', 'value': 1}})
              .evaluate(c),
          isFalse);
      // The same holds for an operator this client cannot explain and for a
      // malformed/absent child, including under a compound node.
      expect(
          cond({'not': {'field': 'mode', 'op': 'future_op', 'value': 'x'}})
              .evaluate(c),
          isFalse);
      expect(cond({'not': 'garbage'}).evaluate(c), isFalse);
      expect(cond({'not': {}}).evaluate(c), isFalse);
      expect(
          cond({
            'all': [
              {'state': 'enabled'},
              {'not': {'field': 'missing', 'op': 'exists'}},
            ]
          }).evaluate(ctx({}, states: {'enabled'})),
          isFalse);
      // A genuinely false, explainable condition still inverts normally.
      expect(
          cond({'not': {'field': 'mode', 'op': 'eq', 'value': 'extended'}})
              .evaluate(c),
          isTrue);
    });

    test('an unknown branch under not/any never reveals a field', () {
      final c = ctx({'mode': 'basic'});
      // `any` only needed one explainable branch, so a false state plus an
      // unknown field left the whole `any` false — which `not` inverted into a
      // silent true, revealing a field the backend never resolved.
      final condition = {
        'not': {
          'any': [
            {'field': 'missing', 'op': 'eq', 'value': 1},
            {'state': 'disabled'},
          ]
        }
      };
      expect(cond(condition).evaluate(c), isFalse);
      // Double negation must not make the unexplainable branch explainable.
      expect(cond({'not': condition}).evaluate(c), isFalse);
    });

    test('a malformed operand under not never becomes a silent true', () {
      final c = ctx({'mode': 'basic', 'count': 2});
      final cWithState = ctx({'mode': 'basic', 'count': 2},
          states: {'enabled'});
      // These are known operators on an existing field, but the wire sent an
      // operand _applyOp cannot decide (a scalar where a list is required, an
      // unparseable regex, text where a number is required). Each returns the
      // "cannot interpret" false — which `not` must not invert into a true
      // that reveals or requires a field the backend never resolved.
      final undecidable = [
        {'field': 'mode', 'op': 'in', 'value': 'basic'},
        {'field': 'mode', 'op': 'not_in', 'value': 'basic'},
        {'field': 'mode', 'op': 'matches', 'value': '[unclosed'},
        {'field': 'mode', 'op': 'matches'},
        {'field': 'count', 'op': 'gt', 'value': 'not-a-number'},
        {'field': 'count', 'op': 'lt', 'value': null},
      ];
      for (final leaf in undecidable) {
        expect(cond(leaf).evaluate(c), isFalse, reason: '$leaf');
        expect(cond({'not': leaf}).evaluate(c), isFalse,
            reason: 'not $leaf');
        expect(cond({'not': {'not': leaf}}).evaluate(c), isFalse,
            reason: 'double-negated $leaf');
        expect(
            cond({
              'all': [
                {'state': 'enabled'},
                {'not': leaf},
              ]
            }).evaluate(cWithState),
            isFalse,
            reason: 'compound not $leaf');
      }
      // A well-formed operand still inverts normally: only undecidable
      // leaves are suppressed, not genuine false results.
      expect(
          cond({
            'not': {'field': 'mode', 'op': 'in', 'value': ['extended']}
          }).evaluate(c),
          isTrue);
    });

    test('recursion is capped so a hostile descriptor cannot blow the stack', () {
      Map<String, dynamic> nested(Map<String, dynamic> leaf, int depth) {
        var node = leaf;
        for (var i = 0; i < depth; i++) {
          node = {'all': [node]};
        }
        return node;
      }

      final leaf = {'state': 'enabled'};
      final c = ctx({}, states: {'enabled'});
      expect(cond(nested(leaf, 3)).evaluate(c), isTrue);
      expect(cond(nested(leaf, 12)).evaluate(c), isFalse);
    });
  });

  group('validation and text codec', () {
    test('required, min/max, pattern and JSON constraints are enforced', () {
      expect(SettingsValidator.validate(_spec('endpoint'), '   '), 'Required');
      expect(SettingsValidator.validate(_spec('max_rows'), 0),
          'Must be at least 1');
      expect(SettingsValidator.validate(_spec('max_rows'), 51),
          'Must be at most 50');
      expect(SettingsValidator.validate(_spec('endpoint'), 'http://bad'),
          'Invalid format');
      expect(SettingsValidator.validate(_spec('endpoint'), 'https://ok'), isNull);

      expect(SettingsValidator.validate(_spec('exclude_dirs'), <dynamic>[]),
          'Select at least 1 items');
      expect(SettingsValidator.validate(
          _spec('exclude_dirs'), <dynamic>['a']), isNull);
      expect(SettingsValidator.validate(_spec('headers'), <dynamic>[]),
          'Enter a JSON object');
      expect(SettingsValidator.validate(_spec('extra'), '{bad json'),
          'Invalid JSON');
      expect(SettingsValidator.validate(_spec('extra'), '{"a":1}'), isNull);
      expect(SettingsValidator.validate(_spec('mode'), 'bogus'),
          'Choose a valid option');
      expect(SettingsValidator.validate(_spec('timeout'), -1),
          'Duration cannot be negative');
    });

    test('decode returns typed values or an inline error', () {
      expect(SettingsValueCodec.decode(_spec('max_rows'), '12').value, 12);
      expect(SettingsValueCodec.decode(_spec('max_rows'), 'abc').error,
          'Enter a whole number');
      expect(SettingsValueCodec.decode(_spec('timeout'), '1.5').value, 1.5);

      final list = SettingsValueCodec.decode(_spec('exclude_dirs'), '["a"]').value;
      expect(list, isA<List>());
      expect(SettingsValueCodec.decode(_spec('exclude_dirs'), '{}').error,
          contains('JSON list'));
      expect(SettingsValueCodec.decode(_spec('headers'), '{"a":1}').value,
          isA<Map>());
      expect(SettingsValueCodec.decode(_spec('extra'), '{"a":1}').value,
          '{"a":1}');
      expect(SettingsValueCodec.decode(_spec('extra'), 'oops').error,
          'Invalid JSON');
      expect(SettingsValueCodec.decode(_spec('hosts'), 'a, b').value,
          ['a', 'b']);
    });

    test('encode round-trips structured defaults as JSON, not Dart toString', () {
      expect(
          SettingsValueCodec.encode(
              _spec('exclude_dirs'), const ['.git', '__pycache__']),
          '[".git","__pycache__"]');
      expect(SettingsValueCodec.encode(_spec('headers'), {'Accept': 'x'}),
          '{"Accept":"x"}');
      expect(SettingsValueCodec.encode(_spec('hosts'), ['a', 'b']), 'a, b');
      expect(SettingsValueCodec.encode(_spec('max_rows'), null), '');
    });

    test('json fields encode structured defaults as valid JSON text', () {
      // A json field's default may be a real map/list, not pre-serialised text.
      // Rendering Dart's toString() ("{a: 1}") would fail the field's own JSON
      // validator and block every save until the user retypes it by hand.
      final spec = SettingsFieldSpec.fromJson({
        'key': 'payload',
        'type': 'json',
        'default': {'a': 1, 'b': [2, 3]},
      });
      final text = SettingsValueCodec.encode(spec, spec.defaultValue);
      final decoded = SettingsValueCodec.decode(spec, text);
      expect(text, '{"a":1,"b":[2,3]}');
      expect(decoded.error, isNull);
      expect(SettingsValidator.validate(spec, decoded.value), isNull);

      // The controller holds the same JSON text as a typed value, so no edit
      // and no save has to round-trip a raw map.
      final c = SettingsFormController.fromDescriptor(fieldJson: [
        {'key': 'payload', 'type': 'json', 'default': {'a': 1, 'b': [2, 3]}},
      ]);
      expect(c.value('payload'), '{"a":1,"b":[2,3]}');
      expect(c.validateText('payload', c.value('payload') as String), isNull);
      c.setValue('payload', {'x': true});
      expect(c.value('payload'), '{"x":true}');
      expect(c.snapshot.values['payload'], '{"x":true}');
    });
  });

  group('descriptor step and decimals constraints', () {
    test('fractional steps are parsed as numbers, not truncated to ints', () {
      expect(_constraintSpec('batch').step, 5);
      expect(_constraintSpec('ratio').step, 0.25);
      expect(_constraintSpec('ratio').step, isA<num>());
      expect(_constraintSpec('ratio').decimals, 2);
    });

    test('step rejects off-grid values and accepts multiples', () {
      // A zero-anchored step is a plain multiple check.
      expect(SettingsValidator.validate(_constraintSpec('batch'), 7),
          'Must be a multiple of 5');
      expect(SettingsValidator.validate(_constraintSpec('batch'), 10), isNull);
      // Floating-point noise must not reject a legitimate fractional grid.
      expect(SettingsValidator.validate(_constraintSpec('ratio'), 0.75), isNull);
      expect(SettingsValidator.validate(_constraintSpec('ratio'), 0.3),
          'Must be a multiple of 0.25');
      // With a declared min, steps are anchored there (the number-input
      // convention): 1, 6, 11... for min=1/step=5. 5 is below that grid even
      // though it is a multiple of 5.
      expect(SettingsValidator.validate(_constraintSpec('offset'), 5),
          'Must start at 1 and increase in steps of 5');
      expect(SettingsValidator.validate(_constraintSpec('offset'), 6), isNull);
    });

    test('decimals caps fractional precision on number fields', () {
      expect(SettingsValidator.validate(_constraintSpec('precision'), 0.125),
          'Use at most 2 decimal places');
      expect(SettingsValidator.validate(_constraintSpec('precision'), 0.12),
          isNull);
      expect(SettingsValidator.validate(_constraintSpec('precision'), 1), isNull);
      final whole = SettingsFieldSpec.fromJson({
        'key': 'count', 'type': 'number', 'decimals': 0,
      });
      expect(SettingsValidator.validate(whole, 1.5),
          'Use at most 0 decimal places');
      expect(SettingsValidator.validate(whole, 2), isNull);
    });

    test('malformed steps and decimals never block ordinary values', () {
      final badStep = _constraintSpec('bad_step');
      final badDecimals = _constraintSpec('bad_decimals');
      expect(badStep.step, 0);
      expect(SettingsValidator.validate(badStep, 3), isNull);
      expect(() => SettingsValidator.validate(badDecimals, 0.125),
          returnsNormally);
      expect(SettingsValidator.validate(badDecimals, 0.125), isNull);

      final hostile = SettingsFieldSpec.fromJson({
        'key': 'hostile',
        'type': 'number',
        'step': 'not-a-number',
        'decimals': -4,
      });
      expect(hostile.step, isNull);
      expect(SettingsValidator.validate(hostile, 0.3), isNull);
    });

    test('controller validates step and decimals through the text path', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _numericConstraints);
      // Descriptor defaults are all on-grid; an untouched form is submittable.
      for (final spec in _numericConstraints) {
        final key = (spec as Map)['key'] as String;
        expect(c.validateText(key, SettingsValueCodec.encode(c.spec(key)!, c.value(key))),
            isNull,
            reason: 'default for $key must satisfy its own constraints');
      }
      expect(c.validateText('batch', '7'), 'Must be a multiple of 5');
      expect(c.validateText('ratio', '0.3'), 'Must be a multiple of 0.25');
      expect(c.validateText('precision', '0.125'), 'Use at most 2 decimal places');

      c.setText('batch', '10');
      c.setText('ratio', '0.75');
      c.setText('precision', '0.12');
      expect(c.validateText('batch', '10'), isNull);
      expect(c.validateText('ratio', '0.75'), isNull);
      expect(c.validateText('precision', '0.12'), isNull);
    });
  });

  group('whole-number integers stay typed across the pipeline', () {
    SettingsFieldSpec integerField() => SettingsFieldSpec.fromJson({
          'key': 'retries',
          'type': 'integer',
          'default': 20.0, // JSON manifests serialise integers this way
        });

    test('encode/decode/validator agree on whole-number doubles', () {
      final spec = integerField();
      // encode must not produce text that decode rejects.
      expect(SettingsValueCodec.encode(spec, 20.0), '20');
      final roundTrip = SettingsValueCodec.decode(spec, '20.0');
      expect(roundTrip.error, isNull);
      expect(roundTrip.value, 20);
      expect(roundTrip.value, isA<int>());
      // Fractional and non-finite values are still errors, never truncated.
      expect(SettingsValueCodec.decode(spec, '20.5').error,
          'Enter a whole number');
      expect(SettingsValueCodec.decode(spec, 'Infinity').error,
          'Enter a whole number');
      expect(SettingsValidator.validate(spec, 20.0), isNull);
      expect(SettingsValidator.validate(spec, 20.5), 'Enter a whole number');
    });

    test('controller holds, validates and submits an int, not a double', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: [
        {'key': 'retries', 'type': 'integer', 'default': 20.0},
      ]);
      expect(c.value('retries'), 20);
      expect(c.value('retries'), isA<int>());
      expect(c.validateText('retries', '20.0'), isNull);
      expect(c.validateText('retries', '20.5'), 'Enter a whole number');

      c.setValue('retries', 30);
      expect(c.snapshot.values['retries'], isA<int>());
      expect(c.snapshot.dirtyValues, {'retries': 30});
    });

    test('a programmatic whole-number double edit stays an int in the payload',
        () {
      final c = SettingsFormController.fromDescriptor(fieldJson: [
        {'key': 'retries', 'type': 'integer', 'default': 1},
      ]);
      // A caller merging a resolved config may hand back a JSON-decoded whole
      // number (manifests serialise integers as 20.0). setValue must apply the
      // same normalisation the constructor does: an integer field must never
      // submit a double, even though the text codec already gets this right.
      c.setValue('retries', 30.0);
      expect(c.value('retries'), 30);
      expect(c.value('retries'), isA<int>());
      expect(c.snapshot.dirtyValues, {'retries': 30});
      expect(c.snapshot.dirtyValues['retries'], isA<int>());
      final payload = c.snapshot.toPayload();
      expect(payload['values']['retries'], 30);
      expect(payload['values']['retries'], isA<int>());

      // A genuinely fractional value is never truncated into an int. It stays
      // a double so the field's own validator blocks the atomic save.
      c.setValue('retries', 30.5);
      expect(c.value('retries'), 30.5);
      expect(c.validateValue('retries'), 'Enter a whole number');
    });
  });

  group('non-finite numbers never reach a settings payload', () {
    SettingsFieldSpec numeric(String type) => SettingsFieldSpec.fromJson({
          'key': 'budget',
          'type': type,
          // No min/max: a constraint would reject infinity by accident. The
          // field must be invalid because the value is not a finite number.
        });

    for (final type in ['number', 'duration']) {
      test('$type decode rejects every non-finite spelling', () {
        final spec = numeric(type);
        for (final text in ['Infinity', '-Infinity', 'NaN', '1e999', '-1e999']) {
          final decoded = SettingsValueCodec.decode(spec, text);
          expect(decoded.error, 'Enter a number', reason: 'input: $text');
          expect(decoded.value, isNull, reason: 'input: $text');
        }
        // Ordinary values and a plain overflowing-but-finite number still pass.
        expect(SettingsValueCodec.decode(spec, '2.5').error, isNull);
        expect(SettingsValueCodec.decode(spec, '1e38').error, isNull);
      });

      test('$type validator rejects non-finite values from any source', () {
        final spec = numeric(type);
        for (final value in [double.infinity, double.negativeInfinity, double.nan]) {
          expect(SettingsValidator.validate(spec, value), 'Enter a number',
              reason: 'value: $value');
        }
        expect(SettingsValidator.validate(spec, 2.5), isNull);
      });

      test('$type controller blocks non-finite text and keeps the payload JSON-safe', () {
        final c = SettingsFormController.fromDescriptor(fieldJson: [
          {'key': 'budget', 'type': type, 'default': 2.5},
        ]);
        expect(c.validateText('budget', 'Infinity'), 'Enter a number');
        expect(c.validateText('budget', 'NaN'), 'Enter a number');

        // A programmatic value (e.g. merged from a resolved read) is guarded
        // too: jsonEncode of a non-finite double throws, so submitting it would
        // crash the typed service before any request is sent.
        c.setValue('budget', double.infinity);
        expect(SettingsValidator.validate(c.spec('budget')!, c.value('budget')),
            'Enter a number');
        expect(() => jsonEncode(c.snapshot.toPayload()), returnsNormally);
      });
    }
  });

  group('stringified boolean flags stay typed across the pipeline', () {
    test('manifest string defaults normalise to bool, not a String', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _stringyFields);
      expect(c.value('enabled'), isTrue);
      expect(c.value('enabled'), isA<bool>());
      expect(c.value('verbose'), isTrue);
      // Stringified required flags are still parsed defensively.
      expect(c.isRequired('endpoint'), isTrue);
      expect(c.hasChanges, isFalse);

      expect(c.snapshot.values['enabled'], isTrue);
      expect(c.snapshot.values['enabled'], isA<bool>());
    });

    test('setValue/setText/decode agree on a typed boolean', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _stringyFields);
      // A caller may seed a flag after the form was built (cached config,
      // resolved read). That value must be typed too, not just the default.
      c.setValue('enabled', 'false');
      expect(c.value('enabled'), isFalse);
      expect(c.value('enabled'), isA<bool>());
      expect(c.isDirty('enabled'), isTrue);

      c.setText('verbose', 'no');
      expect(c.value('verbose'), isFalse);
      expect(c.snapshot.dirtyValues['verbose'], isFalse);

      final spec = SettingsFieldSpec.fromJson(_stringyFields.firstWhere(
          (f) => (f as Map)['key'] == 'enabled'));
      expect(SettingsValueCodec.decode(spec, '1').value, isTrue);
      expect(SettingsValueCodec.decode(spec, 'false').value, isFalse);
      expect(SettingsValidator.validate(spec, true), isNull);
    });

    test('a resolved stringified boolean never writes a string back', () {
      final c = SettingsFormController.fromDescriptor(
        fieldJson: _stringyFields,
        values: {'enabled': 'false'},
      );
      final payload = jsonEncode(c.snapshot.toPayload());
      expect(payload, contains('"enabled":false'));
      expect(payload, isNot(contains('"enabled":"false"')));
    });
  });

  group('stringified numeric values stay typed across the pipeline', () {
    test('manifest string defaults normalise to int/double, not a String', () {
      final c = SettingsFormController.fromDescriptor(
          fieldJson: _stringyNumberFields);
      expect(c.value('retries'), 20);
      expect(c.value('retries'), isA<int>());
      // A whole-number double spelled as a string is still an integer.
      expect(c.value('batch'), 8);
      expect(c.value('batch'), isA<int>());
      expect(c.value('ratio'), 0.5);
      expect(c.value('ratio'), isA<double>());
      expect(c.value('timeout'), 30.0);
      expect(c.value('timeout'), isA<double>());
      expect(c.hasChanges, isFalse);

      final payload = jsonEncode(c.snapshot.toPayload());
      expect(payload, contains('"retries":20'));
      expect(payload, isNot(contains('"retries":"20"')));
    });

    test('unparseable and non-finite strings are kept for inline validation',
        () {
      final c = SettingsFormController.fromDescriptor(
          fieldJson: _stringyNumberFields);
      // Coercion must never invent a value for text that is not a number: the
      // field's own validator reports it instead of silently writing a zero.
      expect(c.value('broken'), 'not-a-number');
      expect(c.validateText('broken', 'not-a-number'),
          'Enter a whole number');

      c.setValue('ratio', 'Infinity');
      expect(c.value('ratio'), 'Infinity');
      expect(c.isDirty('ratio'), isTrue);
      expect(c.validateText('ratio', 'Infinity'), 'Enter a number');
    });

    test('programmatic string values normalise too, not just defaults', () {
      final c = SettingsFormController.fromDescriptor(
          fieldJson: _stringyNumberFields);
      c.setValue('retries', '32');
      expect(c.value('retries'), 32);
      expect(c.value('retries'), isA<int>());
      expect(c.snapshot.dirtyValues['retries'], 32);
    });
  });

  group('stringified structured values adopt the declared JSON type', () {
    test('manifest string defaults normalise to List/Map, not a String', () {
      final c = SettingsFormController.fromDescriptor(
          fieldJson: _stringyStructuredFields);
      expect(c.value('headers'), isA<Map>());
      expect(c.value('headers'), {'Accept': 'application/json'});
      expect(c.value('exclude_dirs'), isA<List>());
      expect(c.value('exclude_dirs'), ['.git', '__pycache__']);
      expect(c.value('aliases'), isA<List>());
      expect(c.value('aliases'), ['main']);
      // A canonical decoding is not an edit: no spurious dirty flag or write.
      expect(c.hasChanges, isFalse);

      final payload = jsonEncode(c.snapshot.toPayload());
      expect(payload,
          contains('"headers":{"Accept":"application/json"}'));
      expect(payload, isNot(contains('"headers":"{\\')));
      expect(payload, contains('"exclude_dirs":[".git","__pycache__"]'));
    });

    test('resolved-read string values normalise too, not just defaults', () {
      final c = SettingsFormController.fromDescriptor(
        fieldJson: _stringyStructuredFields,
        values: {'headers': '{"X-Retry": "3"}'},
      );
      expect(c.value('headers'), {'X-Retry': '3'});
      expect(c.value('headers'), isA<Map>());
      expect(c.snapshot.toPayload()['values']['headers'],
          {'X-Retry': '3'});
    });

    test('a programmatic stringified edit adopts the declared type', () {
      final c = SettingsFormController.fromDescriptor(
          fieldJson: _stringyStructuredFields);
      c.setValue('exclude_dirs', '["dist", "build"]');
      expect(c.value('exclude_dirs'), ['dist', 'build']);
      expect(c.value('exclude_dirs'), isA<List>());
      expect(c.snapshot.dirtyValues['exclude_dirs'], ['dist', 'build']);
    });

    test('malformed or wrong-shape strings are kept for inline validation', () {
      final c = SettingsFormController.fromDescriptor(
          fieldJson: _stringyStructuredFields);
      // Never invent a value or coerce a list into an object: the field's own
      // validator reports the bad text instead of silently writing it back.
      expect(c.value('broken_object'), '{oops');
      expect(c.validateText('broken_object', '{oops'),
          'Enter a JSON object, e.g. {"key": "value"}');
      expect(c.value('wrong_shape'), '[1, 2]');
      expect(c.validateText('wrong_shape', '[1, 2]'),
          'Enter a JSON object, e.g. {"key": "value"}');

      c.setValue('headers', '{oops');
      expect(c.value('headers'), '{oops');
      expect(c.isDirty('headers'), isTrue);
    });
  });

  group('stringified enum values adopt the declared option type', () {
    List<dynamic> enumFields() => [
      {
        'key': 'priority',
        'type': 'enum',
        'default': 1,
        'options': [
          {'value': 1, 'label': 'Low'},
          {'value': 2, 'label': 'Normal'},
        ],
      },
      {
        'key': 'tls',
        'type': 'enum',
        'default': false,
        'options': [
          {'value': true, 'label': 'On'},
          {'value': false, 'label': 'Off'},
        ],
      },
    ];

    test('cached stringified option values stay typed at intake', () {
      final c = SettingsFormController.fromDescriptor(
        fieldJson: enumFields(),
        values: {'priority': '2', 'tls': 'true'},
      );
      expect(c.value('priority'), 2);
      expect(c.value('priority'), isA<int>());
      expect(c.value('tls'), true);
      expect(c.value('tls'), isA<bool>());
      // A canonical option is not an edit: no spurious dirty flag or write.
      expect(c.hasChanges, isFalse);
      expect(c.snapshot.toPayload()['values'], {'priority': 2, 'tls': true});
    });

    test('a programmatic stringified edit adopts the option type', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: enumFields());
      c.setValue('priority', '2');
      expect(c.value('priority'), 2);
      expect(c.snapshot.dirtyValues['priority'], 2);
    });
  });

  group('stringified list values adopt the declared list type', () {
    test('manifest defaults and resolved-read values normalise to typed lists', () {
      final controller = SettingsFormController.fromDescriptor(
        fieldJson: _stringyListFields,
        // A resolved read can echo the same comma text for a stored value.
        values: const {'hosts': 'localhost, example.com'},
      );
      expect(controller.value('tags'), ['alpha', 'beta']);
      expect(controller.value('hosts'), ['localhost', 'example.com']);
      // Normalisation at intake makes these clean initial values, not edits.
      expect(controller.hasChanges, isFalse);
      expect(controller.snapshot.toPayload()['values'], {
        'tags': ['alpha', 'beta'],
        'hosts': ['localhost', 'example.com'],
      });
    });

    test('a programmatic stringified list edit adopts the declared type', () {
      final controller = SettingsFormController(
        fields: _stringyListFields.map(SettingsFieldSpec.fromJson).toList(),
      );
      controller.setValue('tags', 'a, b');
      expect(controller.value('tags'), ['a', 'b']);
      expect(controller.isDirty('tags'), isTrue);
      expect(controller.snapshot.dirtyValues['tags'], ['a', 'b']);
    });
  });

  group('SettingsFormController (dirty + secret semantics)', () {
    test('applies defaults, tracks dirty state and returns to clean', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);
      expect(c.value('max_rows'), 20);
      expect(c.value('mode'), 'extended');
      expect(c.hasChanges, isFalse);

      c.setValue('max_rows', 30);
      expect(c.isDirty('max_rows'), isTrue);
      expect(c.snapshot.dirtyValues, {'max_rows': 30});

      c.setValue('max_rows', 20);
      expect(c.isDirty('max_rows'), isFalse);
      expect(c.hasChanges, isFalse);
    });

    test('stale enum values normalise to a valid choice before entering state',
        () {
      final c = SettingsFormController.fromDescriptor(
        fieldJson: _v2Fields,
        values: {'mode': 'removed_choice'},
      );
      // The descriptor default is still offered, so it wins over the first
      // option — the same rule the monolithic config dialog used. A save would
      // otherwise carry the legacy value straight back to the backend.
      expect(c.value('mode'), 'extended');
      expect(c.isDirty('mode'), isFalse);
      expect(c.snapshot.values['mode'], 'extended');

      final noDefault = SettingsFormController.fromDescriptor(
        fieldJson: [
          {
            'key': 'm',
            'type': 'enum',
            'options': [
              {'value': 'a', 'label': 'A'},
              {'value': 'b', 'label': 'B'},
            ],
          },
        ],
        values: {'m': 'removed_choice'},
      );
      expect(noDefault.value('m'), 'a');
      expect(noDefault.isDirty('m'), isFalse);

      // Non-string enum values normalise too, and still-valid values are kept.
      final numeric = SettingsFormController.fromDescriptor(
        fieldJson: [
          {
            'key': 'n',
            'type': 'enum',
            'default': 2,
            'options': [
              {'value': 1, 'label': 'One'},
              {'value': 2, 'label': 'Two'},
            ],
          },
        ],
        values: {'n': 3},
      );
      expect(numeric.value('n'), 2);
    });

    test('never seeds a secret value from the backend; only set/unset crosses', () {
      final resolved = _fixture('settings_secret.json');
      final c = SettingsFormController.fromDescriptor(
        fieldJson: _v2Fields,
        resolvedFields: resolved['fields'] as List<dynamic>,
        values: {'max_rows': 20},
      );

      expect(c.isSecretSet('smtp_password'), isTrue);
      expect(c.isSecretSet('api_key'), isFalse);
      // Neither the controller nor a submission exposes the leaked values.
      expect(c.value('smtp_password'), isNull);
      expect(c.secretDraft('smtp_password'), isNull);
      final payload = jsonEncode(c.snapshot.toPayload());
      expect(payload, isNot(contains('MUST-NEVER-BE-SHOWN')));
      expect(payload, isNot(contains('LEAK-THIS-MUST-NOT')));
      expect(c.snapshot.secretWrites, isEmpty);
    });

    test('resolved secret timestamps are carried verbatim, never fabricated', () {
      final resolved = _fixture('settings_secret.json');
      final c = SettingsFormController.fromDescriptor(
        fieldJson: _v2Fields,
        resolvedFields: resolved['fields'] as List<dynamic>,
      );

      // CAPABILITY_PLUGIN_API.md §7.1 uses `last_changed_at`;
      // ACHIEVING_VISION.md §11 uses `updated_at`. Both spellings are accepted
      // and echoed exactly — the client never reformats a backend-owned date.
      expect(c.lastChangedAt('smtp_password'), '2026-11-26T10:00:00Z');
      expect(c.lastChangedAt('api_key'), '2026-11-20T08:30:00Z');
      // A field the read did not timestamp gets no invented date.
      expect(c.lastChangedAt('max_rows'), isNull);

      // A malformed (non-string) timestamp is ignored rather than coerced.
      final parsed = SettingsResolvedField.fromJson({
        'key': 'smtp_password',
        'is_set': true,
        'last_changed_at': 1732610400,
      });
      expect(parsed.lastChangedAt, isNull);

      // The timestamp is display metadata only: it never enters a PUT payload.
      final payload = jsonEncode(c.snapshot.toPayload());
      expect(payload, isNot(contains('2026-11-26T10:00:00Z')));
    });

    test('secret set/clear produce explicit write-only payload and fold on save',
        () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);

      c.setSecretValue('api_key', 'new-key');
      expect(c.snapshot.secretWrites, {'api_key': 'new-key'});
      c.markSaved();
      expect(c.isSecretSet('api_key'), isTrue);
      expect(c.snapshot.secretWrites, isEmpty);
      expect(c.hasChanges, isFalse);

      c.clearSecret('api_key');
      expect(c.hasSecretClear('api_key'), isTrue);
      expect(c.snapshot.secretWrites, {'api_key': null});
      c.markSaved();
      expect(c.isSecretSet('api_key'), isFalse);

      c.setSecretValue('api_key', 'temp');
      c.resetSecret('api_key');
      expect(c.snapshot.secretWrites, isEmpty);
      expect(c.hasChanges, isFalse);
    });

    test('a secret edited during an in-flight save stays dirty after success',
        () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);

      c.setSecretValue('api_key', 'first-key');
      final submitted = c.snapshot; // the write the backend actually receives

      // A newer value is typed while that write is still pending.
      c.setSecretValue('api_key', 'second-key');
      c.markSaved(submitted);

      // The backend now holds first-key, so the badge is honestly "Set" — but
      // second-key was never submitted and must remain a pending write.
      expect(c.isSecretSet('api_key'), isTrue);
      expect(c.isDirty('api_key'), isTrue);
      expect(c.snapshot.secretWrites, {'api_key': 'second-key'});

      // The mirror case: a clear is submitted, then a new value is typed while
      // the write is pending. The badge follows what the backend saved (unset)
      // while the newer draft remains an unsaved write.
      c.clearSecret('api_key');
      final clearSnapshot = c.snapshot;
      c.setSecretValue('api_key', 'third-key');
      c.markSaved(clearSnapshot);
      expect(c.isSecretSet('api_key'), isFalse);
      expect(c.isDirty('api_key'), isTrue);
      expect(c.snapshot.secretWrites, {'api_key': 'third-key'});

      // Erasing the draft mid-request is not a newer write: once the saved
      // value is on the backend, the form is clean with nothing pending.
      final erased = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);
      erased.setSecretValue('api_key', 'saved-key');
      final erasureSnapshot = erased.snapshot;
      erased.setSecretValue('api_key', '');
      erased.markSaved(erasureSnapshot);
      expect(erased.isSecretSet('api_key'), isTrue);
      expect(erased.isDirty('api_key'), isFalse);
      expect(erased.snapshot.secretWrites, isEmpty);
    });

    test('a blank secret box means unchanged, never an empty write', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);

      // Typing then erasing an unset secret restores "unchanged" — an empty
      // string must not be submitted as a real secret value or mark the form
      // dirty, otherwise saving would flip is_set to true for an empty secret.
      c.setSecretValue('api_key', 'typed');
      expect(c.snapshot.secretWrites, {'api_key': 'typed'});
      c.setSecretValue('api_key', '');
      expect(c.snapshot.secretWrites, isEmpty);
      expect(c.isDirty('api_key'), isFalse);

      // An already-set secret left blank is kept, not overwritten or cleared.
      final resolved = _fixture('settings_secret.json');
      final withSet = SettingsFormController.fromDescriptor(
        fieldJson: _v2Fields,
        resolvedFields: resolved['fields'] as List<dynamic>,
      );
      expect(withSet.isSecretSet('smtp_password'), isTrue);
      withSet.setSecretValue('smtp_password', '   ');
      expect(withSet.snapshot.secretWrites, isEmpty);
      expect(withSet.isDirty('smtp_password'), isFalse);
      withSet.markSaved();
      expect(withSet.isSecretSet('smtp_password'), isTrue);
    });

    test('a pending clear makes a required secret fail validation', () {
      final c = SettingsFormController.fromDescriptor(
        fieldJson: [
          {
            'key': 'token',
            'type': 'secret',
            'label': 'Token',
            'required': true,
          },
        ],
        // Backend reports the secret as set; no value crosses the wire.
        resolvedFields: [
          {'key': 'token', 'type': 'secret', 'is_set': true},
        ],
      );

      // Left untouched, the set secret satisfies 'required'.
      expect(c.validateSecret('token', ''), isNull);

      c.clearSecret('token');
      expect(c.hasSecretClear('token'), isTrue);
      expect(c.snapshot.secretWrites, {'token': null});
      // The write would unset it, so the stale is_set flag cannot satisfy
      // requiredness any more.
      expect(c.validateSecret('token', ''), 'Required');

      c.setSecretValue('token', 'replacement');
      expect(c.hasSecretClear('token'), isFalse);
      expect(c.validateSecret('token', ''), isNull);
      expect(c.validateSecret('token', 'replacement'), isNull);
    });

    test('a secret descriptor never carries a plaintext default', () {
      // The backend's unvalidated descriptors can echo a plaintext `default`
      // on a write-only field (v1 `password`, v2 `secret`, or a `secret: true`
      // flag on any type). The canonical FieldSchema already refuses to carry
      // it; the settings-form model must not be the place it leaks back in.
      final specs = _secretDefaultFields.map(SettingsFieldSpec.fromJson).toList();
      for (final spec in specs.where((s) => s.isSecret)) {
        expect(spec.defaultValue, isNull,
            reason: '${spec.key} is write-only and must not hold a default');
      }
      expect(specs.firstWhere((s) => s.key == 'endpoint').defaultValue,
          'https://example.com');

      final flagged = SettingsFieldSpec.fromJson({
        'key': 'token',
        'type': 'string',
        'secret': true,
        'default': 'LEAK-THIS-TOO',
      });
      expect(flagged.isSecret, isTrue);
      expect(flagged.defaultValue, isNull);
    });

    test('no secret default enters values, dirty state or a payload', () {
      final c =
          SettingsFormController.fromDescriptor(fieldJson: _secretDefaultFields);
      expect(c.value('api_key'), isNull);
      expect(c.value('smtp_password'), isNull);
      expect(c.isSecretSet('api_key'), isFalse);
      expect(c.isSecretSet('smtp_password'), isFalse);
      expect(c.hasChanges, isFalse);

      final payload = jsonEncode(c.snapshot.toPayload());
      expect(payload, isNot(contains('LEAK-THIS-SECRET-DEFAULT')));
      expect(payload, isNot(contains('MUST-NEVER-CARRY-THIS-DEFAULT')));
      expect(payload, isNot(contains('secrets')));
    });

    test('visible_when and required_when are evaluated against current values',
        () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);
      expect(c.isVisible('smtp_password'), isFalse);
      expect(c.isRequired('batch_size'), isFalse);

      c.setValue('allow_external', true);
      expect(c.isVisible('smtp_password'), isTrue);
      expect(c.isRequired('batch_size'), isTrue);
      expect(c.validateSecret('smtp_password', ''), isNull);
      expect(c.validateText('batch_size', ''), 'Required');

      c.setValue('allow_external', false);
      expect(c.isVisible('smtp_password'), isFalse);
      expect(c.validateText('smtp_password', ''), isNull);
    });

    test('a visible_when with an unknown leaf under not stays hidden', () {
      final unknown = SettingsFormController.fromDescriptor(fieldJson: [
        {'key': 'mode', 'type': 'string', 'default': 'basic'},
        {
          'key': 'future',
          'type': 'string',
          'visible_when': {
            'not': {'field': 'mode', 'op': 'future_op', 'value': 'x'},
          },
        },
      ]);
      expect(unknown.isVisible('future'), isFalse);

      // A known-false condition under not still reveals the field, so the
      // guard does not break legitimate conditional visibility.
      final known = SettingsFormController.fromDescriptor(fieldJson: [
        {'key': 'mode', 'type': 'string', 'default': 'basic'},
        {
          'key': 'shown',
          'type': 'string',
          'visible_when': {
            'not': {'field': 'mode', 'op': 'eq', 'value': 'extended'},
          },
        },
      ]);
      expect(known.isVisible('shown'), isTrue);
    });

    test('a malformed operand under not never reveals a secret or requires it',
        () {
      // A known op with an undecidable operand is no more explainable than an
      // unknown op. Inverted, its fallback false used to become a true that
      // surfaced a write-only field the backend never resolved.
      final c = SettingsFormController.fromDescriptor(fieldJson: [
        {'key': 'mode', 'type': 'string', 'default': 'basic'},
        {
          'key': 'smtp_password',
          'type': 'secret',
          'visible_when': {
            'not': {'field': 'mode', 'op': 'in', 'value': 'basic'},
          },
        },
        {
          'key': 'batch_size',
          'type': 'integer',
          'required_when': {
            'not': {'field': 'mode', 'op': 'gt', 'value': 'not-a-number'},
          },
        },
      ]);
      expect(c.isVisible('smtp_password'), isFalse);
      expect(c.isRequired('batch_size'), isFalse);
      expect(c.validateText('batch_size', ''), isNull);

      // A well-formed operand still drives both conditions normally.
      final valid = SettingsFormController.fromDescriptor(fieldJson: [
        {'key': 'mode', 'type': 'string', 'default': 'basic'},
        {
          'key': 'smtp_password',
          'type': 'secret',
          'visible_when': {
            'not': {'field': 'mode', 'op': 'in', 'value': ['extended']},
          },
        },
      ]);
      expect(valid.isVisible('smtp_password'), isTrue);
    });

    test('enabled_when disables a field without dropping its value', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);
      expect(c.isEnabled('batch_size'), isTrue);
      expect(c.isReadOnly('batch_size'), isFalse);

      c.setValue('batch_size', 10);
      c.setValue('mode', 'unrestricted');
      expect(c.isEnabled('batch_size'), isFalse);
      expect(c.isReadOnly('batch_size'), isTrue);
      // A disabled field keeps its value and rejects local edits: the backend
      // stays authoritative and the value is never silently dropped.
      c.setValue('batch_size', 99);
      expect(c.value('batch_size'), 10);
      expect(c.snapshot.values['batch_size'], 10);

      c.setValue('mode', 'extended');
      expect(c.isEnabled('batch_size'), isTrue);
      expect(c.isReadOnly('batch_size'), isFalse);

      // An unknown reference is a descriptor error, never a silent enable.
      final unknown = SettingsFormController.fromDescriptor(fieldJson: [
        {
          'key': 'f',
          'type': 'string',
          'enabled_when': {'field': 'missing', 'op': 'eq', 'value': 1},
        },
      ]);
      expect(unknown.isEnabled('f'), isFalse);
      expect(unknown.isReadOnly('f'), isTrue);
    });

    test('a field disabled by enabled_when cannot block the form via required_when',
        () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);
      // allow_external makes batch_size required; unrestricted mode disables it.
      // The user cannot type into a disabled field, so it must not fail local
      // required validation and block every save. Its kept value is still
      // submitted; the backend stays authoritative on what actually applies.
      c.setValue('allow_external', true);
      c.setValue('mode', 'unrestricted');
      expect(c.isRequired('batch_size'), isTrue);
      expect(c.isEnabled('batch_size'), isFalse);
      expect(c.validateText('batch_size', ''), isNull);
    });

    test('server errors surface inline and clear on markSaved', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);
      c.applyServerErrors({'max_rows': 'Not allowed by policy'});
      expect(c.validateText('max_rows', '20'), 'Not allowed by policy');
      c.markSaved();
      expect(c.serverError('max_rows'), isNull);
    });

    test('a rejection does not land on a field corrected during the write', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);
      // Snapshot the edit counters the way a submit does, then keep editing.
      final submittedVersions = c.editVersions;
      c.setValue('max_rows', 31);
      c.setSecretValue('api_key', 'new-key');

      c.applyServerErrors({
        'max_rows': 'Rejected 30',
        'endpoint': 'Rejected endpoint',
        'api_key': 'Rejected old key',
      }, submittedVersions);

      // Only the untouched field carries the reason. A stale rejection on a
      // corrected value would block the retry of a value the backend never saw.
      expect(c.serverError('max_rows'), isNull);
      expect(c.serverError('api_key'), isNull);
      expect(c.serverError('endpoint'), 'Rejected endpoint');
      expect(c.validateText('max_rows', '31'), isNull);

      // Without a captured snapshot the original behaviour is unchanged: the
      // caller is explicitly applying reasons to current state.
      c.applyServerErrors({'max_rows': 'Still rejected'});
      expect(c.serverError('max_rows'), 'Still rejected');
    });

    test('typed-value validation gives enums the text path defensiveness', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);
      expect(c.validateValue('mode'), isNull);

      // The backend's reason wins over local validity and is carried verbatim.
      c.applyServerErrors({'mode': 'Mode is not allowed by policy'});
      expect(c.validateValue('mode'), 'Mode is not allowed by policy');

      // A corrected choice drops that stale reason, as with a text field.
      c.setValue('mode', 'unrestricted');
      expect(c.validateValue('mode'), isNull);

      // The controller value, not the displayed selection, is what gets saved.
      c.setValue('mode', 'removed_choice');
      expect(c.validateValue('mode'), 'Choose a valid option');
    });

    test('typed-value validation cannot fail a form on an uneditable field', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: [
        {
          'key': 'gate',
          'type': 'boolean',
          'default': false,
        },
        {
          'key': 'hidden_choice',
          'type': 'enum',
          'default': 'basic',
          'options': [
            {'value': 'basic', 'label': 'Basic'},
          ],
          'visible_when': {'field': 'gate', 'op': 'eq', 'value': true},
        },
        {
          'key': 'policy_choice',
          'type': 'enum',
          'default': 'basic',
          'options': [
            {'value': 'basic', 'label': 'Basic'},
          ],
          'locked_by': ['global_policy'],
        },
      ]);
      c.setValue('hidden_choice', 'removed_choice');
      expect(c.isVisible('hidden_choice'), isFalse);
      expect(c.validateValue('hidden_choice'), isNull);

      // A policy lock cannot be corrected locally, so it must not block the
      // save — but a backend rejection still surfaces on that exact field.
      expect(c.validateValue('policy_choice'), isNull);
      c.applyServerErrors({'policy_choice': 'Locked by global policy'});
      expect(c.validateValue('policy_choice'), 'Locked by global policy');
    });

    test('locked/read-only fields reject local edits', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: [
        {
          'key': 'locked',
          'type': 'string',
          'default': 'policy',
          'locked': true,
          'locked_reason': 'global_policy',
          'apply': 'never',
        },
      ]);
      expect(c.value('locked'), 'policy');
      c.setValue('locked', 'changed');
      expect(c.value('locked'), 'policy');
      expect(c.hasChanges, isFalse);
    });

    test('snapshot returns all typed values plus dirty state', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);
      c.setValue('max_rows', 30);
      c.setText('hosts', 'host1, host2');
      final snapshot = c.snapshot;
      expect(snapshot.values['max_rows'], 30);
      expect(snapshot.values['hosts'], ['host1', 'host2']);
      expect(snapshot.dirtyKeys, {'max_rows', 'hosts'});
      expect(snapshot.isDirty, isTrue);
    });
  });

  group('backend-resolved fields (authoritative flags, local fallback)', () {
    SettingsFormController fromResolved() =>
        SettingsFormController.fromDescriptor(
          fieldJson: _v2Fields,
          values: {
            'max_rows': 20,
            'mode': 'extended',
            'endpoint': 'https://example.com',
          },
          resolvedFields:
              (_fixture('settings_resolved.json')['fields'] as List<dynamic>),
        );

    test('resolved visibility/required/timing win over local conditions', () {
      final c = fromResolved();
      // The descriptor would reveal this secret once allow_external is on; the
      // backend resolved it as hidden, so the client must not show it.
      c.setValue('allow_external', true);
      expect(c.isVisible('smtp_password'), isFalse);

      expect(c.isRequired('mode'), isTrue);
      expect(c.applyTiming('mode'), SettingsApplyTiming.restart);
      expect(c.isValid('mode'), isFalse);
      expect(settingsSourceLabel(c.source('mode')), 'Global policy');
      expect(settingsSourceLabel(c.source('max_rows')), 'Manifest default');
      expect(settingsSourceLabel(c.source('endpoint')), 'Derived (read-only)');
      expect(settingsSourceLabel(null), '');
      expect(settingsSourceLabel('future_source'), 'Unknown source (future_source)');
    });

    test('absent resolved flags fall back to the small evaluator', () {
      final c = SettingsFormController.fromDescriptor(
        fieldJson: _v2Fields,
        resolvedFields: [
          {'key': 'max_rows', 'source': 'manifest_default'},
        ],
      );
      expect(c.isVisible('smtp_password'), isFalse);
      c.setValue('allow_external', true);
      expect(c.isVisible('smtp_password'), isTrue);
      expect(c.isRequired('batch_size'), isTrue);
      expect(c.applyTiming('max_rows'), SettingsApplyTiming.immediate);
      expect(c.source('max_rows'), 'manifest_default');
      expect(c.isLocked('max_rows'), isFalse);
    });

    test('policy-locked and derived fields reject local edits', () {
      final c = fromResolved();
      expect(c.isLocked('mode'), isTrue);
      expect(c.isReadOnly('mode'), isTrue);
      c.setValue('mode', 'unrestricted');
      c.setText('mode', 'unrestricted');
      expect(c.value('mode'), 'extended');
      expect(c.isReadOnly('endpoint'), isTrue);
      c.setText('endpoint', 'http://changed');
      expect(c.value('endpoint'), 'https://example.com');
      expect(c.hasChanges, isFalse);
    });

    test('a resolved secret value can never enter client state or a payload', () {
      final c = fromResolved();
      expect(c.isSecretSet('smtp_password'), isTrue);
      expect(c.value('smtp_password'), isNull);
      expect(c.secretDraft('smtp_password'), isNull);
      c.setSecretValue('api_key', 'fresh');
      final payload = jsonEncode(c.snapshot.toPayload());
      expect(payload, isNot(contains('MUST-NEVER-PREFILL-OR-RENDER')));
      expect(payload, contains('fresh'));
    });

    test('malformed resolved entries degrade instead of throwing', () {
      final c = SettingsFormController.fromDescriptor(
        fieldJson: _v2Fields,
        resolvedFields: ['not-a-map', {'key': 7, 'visible': 'yes', 'locked': 0}],
      );
      expect(c.isVisible('max_rows'), isTrue);
      expect(c.isRequired('endpoint'), isTrue);
      expect(c.hasChanges, isFalse);
    });
  });

  group('resolved field problems (backend-owned reasons)', () {
    test('problems and warnings are parsed verbatim, unknown shapes skipped', () {
      final read = _fixture('settings_problems.json');
      final fields = (read['fields'] as List<dynamic>)
          .map(SettingsResolvedField.fromJson)
          .toList();

      final endpoint = fields.firstWhere((f) => f.key == 'endpoint');
      expect(endpoint.valid, isFalse);
      expect(endpoint.problems, [
        'Endpoint must use https.',
        'Host is blocked by policy.',
        'unexplained_code',
      ]);
      // A scalar `problems` is not a list of reasons: never fabricate one.
      expect(fields.firstWhere((f) => f.key == 'max_rows').problems, isEmpty);
      // `warnings` is the alternate key the contract allows.
      expect(fields.firstWhere((f) => f.key == 'mode').problems, [
        'Mode is no longer supported by this plugin version.',
      ]);
      // Unknown shapes and non-map entries are skipped, not turned into text.
      expect(
          SettingsResolvedField.fromJson({
            'key': 'x',
            'problems': [
              {'message': 7},
              {'code': 5},
              const [],
              'ok',
            ],
          }).problems,
          ['ok']);
    });

    test('reasons explain without blocking a save or leaking a secret', () {
      final read = _fixture('settings_problems.json');
      final c = SettingsFormController.fromDescriptor(
        fieldJson: _v2Fields,
        resolvedFields: read['fields'] as List<dynamic>,
        configRevision: SettingsFormController.configRevisionFromRead(read),
      );

      expect(c.fieldProblems('endpoint'), [
        'Endpoint must use https.',
        'Host is blocked by policy.',
        'unexplained_code',
      ]);
      expect(c.fieldProblems('mode'), [
        'Mode is no longer supported by this plugin version.',
      ]);
      expect(c.fieldProblems('max_rows'), isEmpty);

      // A read-time problem is an explanation, not a write rejection: an
      // editable field can still be corrected and saved; the backend revalidates.
      expect(c.isBackendOwned('endpoint'), isFalse);
      expect(c.validateText('endpoint', 'https://fixed.example.com'), isNull);

      // A secret is never prefilled, and problem text cannot carry it onto the
      // wire even when the backend attached a problem list to the field.
      expect(c.value('smtp_password'), isNull);
      expect(jsonEncode(c.snapshot.toPayload()),
          isNot(contains('SECRET-PROBLEM-MUST-NOT-RENDER')));
    });
  });

  group('an untouched value is never written as an explicit clear', () {
    test('a writable field with no local value is omitted from the payload', () {
      // CAPABILITY_PLUGIN_API.md §7.2: an omitted key means "unchanged", an
      // explicit null means "clear". Descriptor fields with no default and no
      // resolved value hold null locally, but that is *absence of a local
      // value*, not a request to clear a value the backend may own (a manifest
      // default or a policy value the client never received). Echoing it back
      // would either fail the atomic save or silently erase that value.
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);
      expect(c.value('batch_size'), isNull);
      expect(c.value('endpoint'), isNull);
      expect(c.hasChanges, isFalse);

      final payload = c.snapshot.toPayload()['values'] as Map<String, dynamic>;
      expect(payload, isNot(containsPair('batch_size', null)));
      expect(payload, isNot(containsPair('endpoint', null)));
      // Fields that do carry a value are still sent, as before.
      expect(payload['max_rows'], 20);
      expect(payload['mode'], 'extended');
    });

    test('an explicit clear of a previously set value is still sent as null', () {
      // The distinction is dirtiness: the user erasing a box that started with
      // a value is an intentional clear and must reach the backend.
      final c = SettingsFormController.fromDescriptor(
        fieldJson: [
          {'key': 'note', 'type': 'string', 'default': 'keep'},
        ],
      );
      expect(c.snapshot.toPayload()['values'], {'note': 'keep'});

      c.setText('note', '');
      expect(c.value('note'), isNull);
      expect(c.isDirty('note'), isTrue);
      expect(c.snapshot.toPayload()['values'], containsPair('note', null));
    });

    test('typing and erasing a field that started empty changes nothing', () {
      final c = SettingsFormController.fromDescriptor(
        fieldJson: [
          {'key': 'note', 'type': 'string'},
        ],
      );
      c.setText('note', 'typed');
      expect(c.isDirty('note'), isTrue);
      c.setText('note', '');
      expect(c.isDirty('note'), isFalse);
      expect(c.snapshot.toPayload()['values'], isEmpty);
    });
  });

  group('backend-owned values are never written back', () {
    test('toPayload omits locked, derived and never-apply fields', () {
      final c = SettingsFormController.fromDescriptor(
        fieldJson: [
          {'key': 'normal', 'type': 'string', 'default': 'ok'},
          {'key': 'locked', 'type': 'string', 'default': 'policy', 'locked': true},
          {'key': 'derived', 'type': 'string'}, // no value: backend owns it
          {'key': 'readonly', 'type': 'string', 'apply': 'never'},
        ],
        resolvedFields: [
          {'key': 'derived', 'source': 'derived'},
          {'key': 'readonly', 'source': 'manifest_default', 'apply': 'never'},
        ],
      );

      // The client never holds a value for a derived field. Sending that null
      // back would be read as "clear" by the settings PUT, erasing a value the
      // backend owns — so it must not be in the payload at all.
      expect(c.value('derived'), isNull);
      c.setValue('normal', 'changed');

      final payload = c.snapshot.toPayload();
      expect(payload['values'], {'normal': 'changed'});
      expect(payload['values'], isNot(containsPair('derived', null)));
      expect(payload['values'], isNot(contains('locked')));
      expect(payload['values'], isNot(contains('readonly')));
    });

    test('a derived field is read-only even without an explicit lock', () {
      final c = SettingsFormController.fromDescriptor(
        fieldJson: [
          {'key': 'derived', 'type': 'string', 'default': 'backend-only'},
        ],
        resolvedFields: [
          {'key': 'derived', 'source': 'derived', 'apply': 'immediate'},
        ],
      );

      expect(c.isReadOnly('derived'), isTrue);
      c.setValue('derived', 'fabricated');
      c.setText('derived', 'fabricated');
      expect(c.value('derived'), 'backend-only');
      expect(c.hasChanges, isFalse);
      expect(c.snapshot.toPayload()['values'], isEmpty);
    });

    test('backend-owned secrets reject edits and never enter secretWrites', () {
      // `setValue` guards backend-owned fields, but the secret entry points
      // must too: a policy lock may tighten a secret after other values have
      // been edited, and a PUT must never carry a write for a field the client
      // does not own (that would silently loosen or clear a locked secret).
      final c = SettingsFormController.fromDescriptor(
        fieldJson: [
          {'key': 'normal', 'type': 'string', 'default': 'ok'},
          {
            'key': 'locked_token',
            'type': 'secret',
            'locked': true,
            'locked_reason': 'global_policy',
          },
          {'key': 'derived_token', 'type': 'password'},
          {'key': 'never_token', 'type': 'secret', 'apply': 'never'},
        ],
        resolvedFields: [
          {'key': 'locked_token', 'is_set': true},
          {'key': 'derived_token', 'is_set': true, 'source': 'derived'},
          {'key': 'never_token', 'is_set': true},
        ],
      );

      expect(c.isReadOnly('locked_token'), isTrue);
      expect(c.isReadOnly('derived_token'), isTrue);
      expect(c.isReadOnly('never_token'), isTrue);

      for (final key in ['locked_token', 'derived_token', 'never_token']) {
        c.setSecretValue(key, 'loosened');
        c.clearSecret(key);
        expect(c.secretDraft(key), isNull, reason: key);
        expect(c.hasSecretClear(key), isFalse, reason: key);
      }

      c.setValue('normal', 'changed');
      final snapshot = c.snapshot;
      expect(snapshot.secretWrites, isEmpty);
      expect(snapshot.dirtyKeys, {'normal'});
      expect(snapshot.toPayload(), isNot(contains('secrets')));
      expect(snapshot.toPayload()['values'], {'normal': 'changed'});
    });

    test('an unknown field type is read-only and never written back', () {
      // A newer descriptor type is rendered as read-only JSON with an
      // unsupported badge. The client cannot interpret it, so it must not echo
      // the value back in a PUT: an atomic rejection of that field would block
      // every other field's save, and re-serialising a type it does not know
      // risks corrupting backend-owned data.
      final c = SettingsFormController.fromDescriptor(
        fieldJson: [
          {'key': 'normal', 'type': 'string', 'default': 'ok'},
          {
            'key': 'mystery',
            'type': 'vector',
            'default': {'x': 1},
            'apply': 'immediate', // even an editable timing cannot make it writable
          },
        ],
      );

      expect(c.spec('mystery')!.type, SettingsFieldType.unknown);
      expect(c.isReadOnly('mystery'), isTrue);
      // The value is still kept for the read-only "value preserved" display.
      expect(c.value('mystery'), {'x': 1});
      c.setValue('mystery', 'fabricated');
      expect(c.value('mystery'), {'x': 1});
      expect(c.hasChanges, isFalse);

      c.setValue('normal', 'changed');
      final payload = c.snapshot.toPayload();
      expect(payload['values'], {'normal': 'changed'});
      expect(payload['values'], isNot(contains('mystery')));
    });
  });

  group('descriptor-declared policy locks (locked_by)', () {
    test('a locked_by field is read-only and never written back', () {
      // The v2 field descriptor declares `locked_by` (CAPABILITY_PLUGIN_API.md
      // §5) without an explicit `locked` flag. A resolved read echoing
      // `locked: false` must not silently loosen that declaration: policy may
      // tighten a value but never loosen it.
      final c = SettingsFormController.fromDescriptor(
        fieldJson: _lockedFields,
        resolvedFields: _lockedResolved,
        values: {'endpoint': 'https://example.com'},
      );

      final locked = c.spec('max_rows')!;
      expect(locked.lockedBy, ['global_policy']);
      expect(c.isLocked('max_rows'), isTrue);
      expect(c.isBackendOwned('max_rows'), isTrue);
      expect(c.isReadOnly('max_rows'), isTrue);
      c.setValue('max_rows', 50);
      c.setText('max_rows', '50');
      expect(c.value('max_rows'), 20);
      expect(c.hasChanges, isFalse);

      // A policy-locked secret is write-only in both directions: no local edit
      // or clear, and no `secrets` entry on the wire.
      expect(c.isSecretSet('smtp_password'), isTrue);
      expect(c.isLocked('smtp_password'), isTrue);
      c.setSecretValue('smtp_password', 'loosened');
      c.clearSecret('smtp_password');
      expect(c.secretDraft('smtp_password'), isNull);
      expect(c.hasSecretClear('smtp_password'), isFalse);

      c.setValue('endpoint', 'https://changed.example.com');
      final payload = c.snapshot.toPayload();
      expect(payload['values'], {'endpoint': 'https://changed.example.com'});
      expect(payload['values'], isNot(contains('max_rows')));
      expect(payload, isNot(contains('secrets')));
    });

    test('an uneditable policy-locked field cannot block a valid submit', () {
      // A required field the user cannot correct must not fail the whole
      // all-or-nothing form; the backend stays authoritative on its value.
      final c = SettingsFormController.fromDescriptor(
        fieldJson: [
          {'key': 'normal', 'type': 'string', 'default': 'ok'},
          {
            'key': 'policy_only',
            'type': 'string',
            'required': true,
            'locked_by': ['global_policy'],
          },
          {
            'key': 'policy_secret',
            'type': 'secret',
            'required': true,
            'locked_by': ['global_policy'],
          },
        ],
      );

      expect(c.validateText('policy_only', ''), isNull);
      expect(c.validateSecret('policy_secret', ''), isNull);
      expect(c.validateText('normal', 'ok'), isNull);
    });
  });

  group('preserved unknown fields', () {
    test('unknown_fields are reported by name, never as invented values', () {
      final read = _fixture('settings_resolved.json');
      expect(SettingsFormController.unknownFieldsFromRead(read),
          ['legacy_flag']);
      expect(SettingsFormController.unknownFieldsFromRead('not-a-map'), isEmpty);
      expect(SettingsFormController.unknownFieldsFromRead({}), isEmpty);
      expect(
          SettingsFormController.unknownFieldsFromRead(
              {'unknown_fields': 7}), isEmpty);
      expect(
          SettingsFormController.unknownFieldsFromRead(
              {'unknown_fields': ['a', 2, 'b']}), ['a', '2', 'b']);

      final c = SettingsFormController.fromDescriptor(
        fieldJson: _v2Fields,
        unknownFields: SettingsFormController.unknownFieldsFromRead(read),
      );
      expect(c.preservedFieldNames, ['legacy_flag']);
      // A preserved key is not a descriptor field: no value, no dirty flag and
      // nothing written back on save. The backend keeps the value; the client
      // only reports that it exists.
      expect(c.value('legacy_flag'), isNull);
      expect(c.spec('legacy_flag'), isNull);
      expect(c.snapshot.toPayload()['values'], isNot(contains('legacy_flag')));
    });
  });

  group('deprecated field declarations', () {
    test('deprecated and replaced_by are read verbatim, malformed values ignored',
        () {
      final specs = _deprecatedFields.map(SettingsFieldSpec.fromJson).toList();
      final legacy = specs.firstWhere((f) => f.key == 'legacy_mode');
      expect(legacy.deprecated, isTrue);
      expect(legacy.replacedBy, 'mode');

      // The flag arrives as a JSON string, which the shared wire-flag reader
      // still honours. A non-string replacement is not a key: dropping it is
      // safer than fabricating "42" as the field that replaces this one.
      final stringy = specs.firstWhere((f) => f.key == 'legacy_note');
      expect(stringy.deprecated, isTrue);
      expect(stringy.replacedBy, isNull);

      // An ordinary field carries neither declaration, so nothing is invented.
      final current = specs.firstWhere((f) => f.key == 'mode');
      expect(current.deprecated, isFalse);
      expect(current.replacedBy, isNull);
    });

    test('deprecation is informational: the field stays writable and is submitted',
        () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _deprecatedFields);
      expect(c.isReadOnly('legacy_mode'), isFalse);
      expect(c.isLocked('legacy_mode'), isFalse);

      c.setValue('legacy_mode', 'changed');
      expect(c.isDirty('legacy_mode'), isTrue);
      final payload = c.snapshot.toPayload();
      expect(payload['values']['legacy_mode'], 'changed');
    });
  });

  group('revision-safe writes', () {
    test('config_revision from a resolved read becomes expected_revision', () {
      final read = _fixture('settings_resolved.json');
      final revision = SettingsFormController.configRevisionFromRead(read);
      expect(revision, 9);

      final c = SettingsFormController.fromDescriptor(
        fieldJson: _v2Fields,
        values: {'max_rows': 20},
        configRevision: revision,
      );
      c.setValue('max_rows', 30);

      expect(c.configRevision, 9);
      expect(c.snapshot.expectedRevision, 9);
      final payload = c.snapshot.toPayload();
      expect(payload['expected_revision'], 9);
      expect(payload['values']['max_rows'], 30);
      // The revision is a write guard, never a settings field that could be
      // validated, dirtied or echoed back as a value.
      expect(payload['values'].keys, isNot(contains('expected_revision')));
      expect(c.isDirty('expected_revision'), isFalse);
    });

    test('absent or malformed revisions are omitted, never fabricated', () {
      expect(SettingsFormController.configRevisionFromRead('not-a-map'), isNull);
      expect(SettingsFormController.configRevisionFromRead(const {}), isNull);
      expect(
          SettingsFormController.configRevisionFromRead(
              {'config_revision': 'not-a-number'}),
          isNull);
      expect(
          SettingsFormController.configRevisionFromRead({'config_revision': 7}),
          7);
      expect(
          SettingsFormController.configRevisionFromRead({'config_revision': '7'}),
          7);

      final c = SettingsFormController.fromDescriptor(
        fieldJson: _v2Fields,
        configRevision: 'not-a-number',
      );
      expect(c.configRevision, isNull);
      expect(c.snapshot.toPayload().containsKey('expected_revision'), isFalse);
    });
  });

  group('every declared field type parses, encodes and validates', () {
    test('number/path/directory/string_list/array parse to their declared types',
        () {
      final fields = _typeFields.map(SettingsFieldSpec.fromJson).toList();
      expect(fields.map((f) => f.type), [
        SettingsFieldType.number,
        SettingsFieldType.path,
        SettingsFieldType.directory,
        SettingsFieldType.stringList,
        SettingsFieldType.array,
      ]);
      expect(_typeSpec('ratio').min, 0);
      expect(_typeSpec('ratio').max, 1);
      expect(_typeSpec('working_dir').pattern, '^/');
      expect(_typeSpec('working_dir').minLength, 2);
      expect(_typeSpec('cache_dir').required, isTrue);
      expect(_typeSpec('cache_dir').maxLength, 120);
      expect(_typeSpec('tags').minItems, 1);
      expect(_typeSpec('tags').maxItems, 3);
      expect(_typeSpec('weights').minItems, 1);
    });

    test('number min/max, path/directory pattern and length, and item counts',
        () {
      final ratio = _typeSpec('ratio');
      expect(SettingsValidator.validate(ratio, 0.5), isNull);
      expect(SettingsValidator.validate(ratio, -0.1), 'Must be at least 0');
      expect(SettingsValidator.validate(ratio, 1.1), 'Must be at most 1');
      expect(SettingsValidator.validate(ratio, 'abc'), 'Enter a number');

      final workingDir = _typeSpec('working_dir');
      expect(SettingsValidator.validate(workingDir, 'relative'), 'Invalid format');
      expect(SettingsValidator.validate(workingDir, '/'),
          'Must be at least 2 characters');
      expect(SettingsValidator.validate(workingDir, '/tmp'), isNull);

      final cacheDir = _typeSpec('cache_dir');
      expect(SettingsValidator.validate(cacheDir, ''), 'Required');
      expect(SettingsValidator.validate(cacheDir, 'x' * 121),
          'Must be at most 120 characters');
      expect(SettingsValidator.validate(cacheDir, '/var/cache'), isNull);

      expect(SettingsValidator.validate(_typeSpec('tags'), <dynamic>[]),
          'Select at least 1 items');
      expect(
          SettingsValidator.validate(
              _typeSpec('tags'), <dynamic>['a', 'b', 'c', 'd']),
          'Select at most 3 items');
      expect(SettingsValidator.validate(_typeSpec('weights'), <dynamic>[]),
          'Select at least 1 items');
    });

    test('codec round-trips number, string_list and array as typed values', () {
      expect(SettingsValueCodec.decode(_typeSpec('ratio'), '0.75').value, 0.75);
      expect(SettingsValueCodec.decode(_typeSpec('ratio'), 'nope').error,
          'Enter a number');
      expect(SettingsValueCodec.encode(_typeSpec('ratio'), 0.75), '0.75');

      expect(SettingsValueCodec.decode(_typeSpec('tags'), 'a, b').value,
          ['a', 'b']);
      expect(SettingsValueCodec.encode(_typeSpec('tags'), const ['a', 'b']),
          'a, b');

      expect(SettingsValueCodec.decode(_typeSpec('weights'), '[1,2]').value,
          [1, 2]);
      expect(SettingsValueCodec.decode(_typeSpec('weights'), '{}').error,
          contains('JSON list'));
      expect(SettingsValueCodec.encode(_typeSpec('weights'), const [1, 2]),
          '[1,2]');

      // The controller starts from the declared defaults as typed values.
      final c = SettingsFormController.fromDescriptor(fieldJson: _typeFields);
      expect(c.value('ratio'), 0.5);
      expect(c.value('tags'), ['a']);
      expect(c.value('weights'), [1, 2]);
      expect(c.hasChanges, isFalse);
    });
  });

  group('backend field errors (atomic rejection, exact field)', () {
    test('the settings_invalid body becomes keyed inline reasons, never values',
        () {
      final error = SettingsSaveException.fromResponse(
          _fixture('settings_invalid.json'));

      expect(error.message, contains('settings_invalid'));
      expect(error.hasFieldErrors, isTrue);
      expect(error.fieldErrors['working_dir'],
          'Working directory must be inside an allowed root.');
      expect(error.fieldErrors['max_rows'], 'Max rows must be at most 10.');
      expect(error.fieldErrors['smtp_password'],
          'Secret values must be at least 8 characters.');
      // The rejection shape carries no value, so a secret cannot leak back in.
      expect(jsonEncode(error.fieldErrors),
          isNot(contains('MUST-NEVER-BE-SHOWN')));
      expect(error.toString(), contains('SettingsSaveException'));
    });

    test('malformed and non-field errors degrade, never fabricate a field', () {
      expect(SettingsSaveException.fromResponse('nope').fieldErrors, isEmpty);
      expect(SettingsSaveException.fromResponse({
        'detail': 'Plain backend message',
      }).message, 'Plain backend message');
      expect(SettingsSaveException.fromResponse({
        'detail': {'code': 'revision_conflict', 'changed_fields': ['max_rows']},
      }).fieldErrors, isEmpty);
      expect(SettingsSaveException.fromResponse({
        'detail': {
          'fields': [
            {'message': 'no key'},
            {'key': 'max_rows'},
            {'key': 'max_rows', 'message': 'first'},
            {'key': 'max_rows', 'message': 'second'},
          ],
        },
      }).fieldErrors, {'max_rows': 'first; second'});
    });

    test('editing a rejected field clears only its own server error', () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);
      c.applyServerErrors({
        'max_rows': 'Not allowed by policy',
        'endpoint': 'Host is blocked',
      });
      expect(c.validateText('max_rows', '20'), 'Not allowed by policy');
      expect(c.validateText('endpoint', 'https://example.com'),
          'Host is blocked');

      c.setValue('max_rows', 30);
      expect(c.validateText('max_rows', '30'), isNull);
      expect(c.validateText('endpoint', 'https://example.com'),
          'Host is blocked');

      // A rejected secret behaves the same: editing drops the stale reason.
      c.applyServerErrors({'api_key': 'Too short'});
      expect(c.validateSecret('api_key', 'x'), 'Too short');
      c.setSecretValue('api_key', 'long-enough-key');
      expect(c.validateSecret('api_key', 'long-enough-key'), isNull);

      c.markSaved();
      expect(c.serverError('endpoint'), isNull);
    });
  });

  group('revision conflicts (concurrent edit, no silent overwrite)', () {
    test('409 carries the fresh revision and changed field names, never values',
        () {
      final error =
          SettingsSaveException.fromResponse(_fixture('settings_conflict.json'));
      expect(error, isA<SettingsRevisionConflict>());
      final conflict = error as SettingsRevisionConflict;
      expect(conflict.currentRevision, 8);
      expect(conflict.hasCurrentRevision, isTrue);
      expect(conflict.changedFields, ['max_rows', 'allow_external']);
      // A conflict carries no field reasons and never a value — a rejected
      // secret stays write-only on this path too.
      expect(conflict.fieldErrors, isEmpty);
      expect(conflict.toString(), contains('revision_conflict'));

      // Even a body that smuggles a value alongside the names carries only the
      // names forward: a secret can never round-trip through a conflict.
      final withValue = SettingsSaveException.fromResponse({
        'detail': {
          'code': 'revision_conflict',
          'current_revision': 8,
          'changed_fields': ['smtp_password'],
          'values': {'smtp_password': 'MUST-NEVER-BE-SHOWN'},
        },
      }) as SettingsRevisionConflict;
      expect(jsonEncode(withValue.changedFields),
          isNot(contains('MUST-NEVER-BE-SHOWN')));
    });

    test('malformed conflicts degrade honestly, never fabricate a revision',
        () {
      final missing = SettingsSaveException.fromResponse({
        'detail': {
          'code': 'revision_conflict',
          'current_revision': 'not-a-number',
          'changed_fields': 'max_rows',
        },
      }) as SettingsRevisionConflict;
      expect(missing.currentRevision, isNull);
      expect(missing.hasCurrentRevision, isFalse);
      expect(missing.changedFields, isEmpty);

      final absent = SettingsSaveException.fromResponse({
        'detail': {'code': 'revision_conflict'},
      }) as SettingsRevisionConflict;
      expect(absent.currentRevision, isNull);
      expect(absent.changedFields, isEmpty);

      // A different failure code must not be mistaken for a conflict.
      final invalid = SettingsSaveException.fromResponse({
        'detail': {'code': 'settings_invalid', 'current_revision': 8},
      });
      expect(invalid, isNot(isA<SettingsRevisionConflict>()));
    });

    test('explicit rebase changes only the write guard, keeping unsaved edits',
        () {
      final c = SettingsFormController.fromDescriptor(
        fieldJson: _v2Fields,
        values: {'max_rows': 20},
        configRevision: 7,
      );
      c.setValue('max_rows', 30);
      c.setSecretValue('api_key', 'fresh');
      expect(c.snapshot.expectedRevision, 7);

      c.rebaseExpectedRevision(8);
      expect(c.expectedRevision, 8);
      final payload = c.snapshot.toPayload();
      expect(payload['expected_revision'], 8);
      // The retry keeps the user's edits against the server's current revision.
      expect(payload['values']['max_rows'], 30);
      expect(payload['secrets'], {'api_key': 'fresh'});
      expect(c.dirtyKeys, containsAll(['max_rows', 'api_key']));
      // The original read revision stays honest for inspection.
      expect(c.configRevision, 7);
    });
  });

  group('empty structured text stays a typed collection', () {
    test('decode empties to the declared JSON shape, never a null', () {
      // CAPABILITY_PLUGIN_API.md §7.2: explicit null is a *clear* and is only
      // meaningful for nullable or secret fields. Emptying a list/object editor
      // means "an empty list/object", not "clear this field" — the old config
      // dialog's _parseConfigValue sent [] / {} for exactly this case.
      expect(SettingsValueCodec.decode(_spec('exclude_dirs'), '').value,
          isEmpty);
      expect(SettingsValueCodec.decode(_spec('exclude_dirs'), '').value,
          isA<List>());
      expect(SettingsValueCodec.decode(_spec('headers'), '').value, isEmpty);
      expect(SettingsValueCodec.decode(_spec('headers'), '').value, isA<Map>());
      expect(SettingsValueCodec.decode(_typeSpec('weights'), '').value,
          isA<List>());
      // Comma-separated list types are arrays on the wire too.
      for (final key in ['hosts', 'tags']) {
        final spec = key == 'hosts' ? _spec('hosts') : _typeSpec('tags');
        final decoded = SettingsValueCodec.decode(spec, '');
        expect(decoded.error, isNull);
        expect(decoded.value, isA<List>());
        expect(decoded.value, isEmpty);
      }
    });

    test('erasing a list still enforces min_items and writes an empty array',
        () {
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);
      // min_items is a descriptor constraint on the collection; a blank editor
      // must not short-circuit it as if the field were simply absent.
      expect(c.validateText('exclude_dirs', ''), 'Select at least 1 items');

      final cNoMin = SettingsFormController.fromDescriptor(fieldJson: [
        {
          'key': 'hosts',
          'type': 'host_list',
          'default': ['localhost'],
        },
      ]);
      cNoMin.setText('hosts', '');
      expect(cNoMin.value('hosts'), isEmpty);
      expect(cNoMin.value('hosts'), isA<List>());
      expect(cNoMin.isDirty('hosts'), isTrue);
      final payload = cNoMin.snapshot.toPayload()['values'] as Map<String, dynamic>;
      expect(payload['hosts'], isEmpty);
      expect(payload['hosts'], isA<List>());
    });
  });

  group('an enum with no declared choices is never written as free text', () {
    test('it is unsupported, read-only and keeps its value for display', () {
      final spec = SettingsFieldSpec.fromJson(_noOptionEnumFields.first);
      expect(spec.type, SettingsFieldType.enumType);
      expect(spec.options, isEmpty);
      expect(spec.isUnsupported, isTrue);
      expect(spec.isReadOnly, isTrue);

      final c =
          SettingsFormController.fromDescriptor(fieldJson: _noOptionEnumFields);
      // The stored value is kept for the read-only explanation, never
      // normalised into a fabricated choice and never dirtied by an edit.
      expect(c.value('mode'), 'basic');
      expect(c.isBackendOwned('mode'), isTrue);
      c.setValue('mode', 'totally-arbitrary');
      expect(c.value('mode'), 'basic');
      expect(c.isDirty('mode'), isFalse);
      // An uneditable field cannot block the form via its own constraints.
      expect(c.validateText('mode', 'totally-arbitrary'), isNull);
    });

    test('it never reaches the PUT while ordinary fields still do', () {
      final c =
          SettingsFormController.fromDescriptor(fieldJson: _noOptionEnumFields);
      c.setValue('endpoint', 'https://changed.example.com');
      final payload = c.snapshot.toPayload()['values'] as Map<String, dynamic>;
      expect(payload, {'endpoint': 'https://changed.example.com'});
      expect(payload, isNot(contains('mode')));
    });

    test('an enum that does declare choices stays an editable dropdown field',
        () {
      final spec = SettingsFieldSpec.fromJson(
          _v2Fields.firstWhere((f) => (f as Map)['key'] == 'mode'));
      expect(spec.isUnsupported, isFalse);
      final c = SettingsFormController.fromDescriptor(fieldJson: _v2Fields);
      expect(c.isReadOnly('mode'), isFalse);
      c.setValue('mode', 'basic');
      expect(c.snapshot.toPayload()['values'], containsPair('mode', 'basic'));
    });
  });
}
