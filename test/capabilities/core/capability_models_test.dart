import 'package:cognithor_frontend/capabilities/models/capability_state.dart';
import 'package:cognithor_frontend/capabilities/models/field_schema.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CapabilityFieldType.fromWire', () {
    test('maps password to secret and keeps the canonical vocabulary', () {
      expect(CapabilityFieldType.fromWire('password'), CapabilityFieldType.secret);
      expect(CapabilityFieldType.fromWire('secret'), CapabilityFieldType.secret);
      expect(CapabilityFieldType.fromWire('string'), CapabilityFieldType.string);
      expect(CapabilityFieldType.fromWire('integer'), CapabilityFieldType.integer);
      expect(CapabilityFieldType.fromWire('boolean'), CapabilityFieldType.boolean);
      expect(CapabilityFieldType.fromWire('enum'), CapabilityFieldType.enumeration);
      expect(
          CapabilityFieldType.fromWire('host_list'), CapabilityFieldType.hostList);
      expect(
          CapabilityFieldType.fromWire('string_list'),
          CapabilityFieldType.stringList);
    });

    test('unknown wire types become unknown instead of being coerced', () {
      expect(CapabilityFieldType.fromWire('something_new'),
          CapabilityFieldType.unknown);
    });
  });

  group('CapabilityApplyTiming.fromWire', () {
    test('maps documented timings and degrades safely', () {
      expect(CapabilityApplyTiming.fromWire('immediate'),
          CapabilityApplyTiming.immediate);
      expect(CapabilityApplyTiming.fromWire('next_turn'),
          CapabilityApplyTiming.nextTurn);
      expect(CapabilityApplyTiming.fromWire('restart'),
          CapabilityApplyTiming.restart);
      expect(CapabilityApplyTiming.fromWire('enable'),
          CapabilityApplyTiming.enable);
      expect(CapabilityApplyTiming.fromWire('never'), CapabilityApplyTiming.never);
      expect(
          CapabilityApplyTiming.fromWire('later'), CapabilityApplyTiming.unknown);
    });
  });

  group('FieldSchema.fromJson', () {
    test('tolerates scalar echoes from unvalidated manifests', () {
      final field = FieldSchema.fromJson(<String, dynamic>{
        'name': 3,
        'type': 'password',
        'label': 123,
        'required': 'yes',
        'enum': 'send',
      });

      expect(field.key, '3');
      expect(field.type, CapabilityFieldType.secret);
      expect(field.secret, isTrue);
      expect(field.label, '123');
      expect(field.required, isTrue);
      expect(field.options.single.value, 'send');
    });

    test('preserves unrecognised keys in unknownFields', () {
      final field = FieldSchema.fromJson(<String, dynamic>{
        'key': 'mode',
        'type': 'enum',
        'brand_new_constraint': <String, dynamic>{'min': 1},
      });

      expect(field.unknownFields['brand_new_constraint'], isNotNull);
      expect(field.unknownFields.containsKey('key'), isFalse);
    });

    test('a secret never carries a default value in the canonical schema', () {
      // The v1 backend does not validate config_schema, so it can echo a
      // plaintext `default` on a `password` field. Secrets are write-only: the
      // canonical field must not expose that value to a renderer, and must not
      // smuggle it back in through unknownFields.
      final source = <String, dynamic>{
        'name': 'smtp_password',
        'type': 'password',
        'default': 'plaintext-secret',
      };
      final field = FieldSchema.fromJson(source);

      expect(field.type, CapabilityFieldType.secret);
      expect(field.secret, isTrue);
      expect(field.defaultValue, isNull,
          reason: 'a secret default must never reach a settings renderer');
      expect(field.unknownFields.containsKey('default'), isFalse);
      expect(source['default'], 'plaintext-secret',
          reason: 'the caller-owned source map is not mutated');
    });

    test('an explicit secret flag suppresses a default on any field type', () {
      final field = FieldSchema.fromJson(<String, dynamic>{
        'key': 'token',
        'type': 'string',
        'secret': true,
        'default': 'plaintext-token',
      });

      expect(field.secret, isTrue);
      expect(field.defaultValue, isNull);
    });

    test('parses state conditions for a renderer to explain', () {
      final field = FieldSchema.fromJson(<String, dynamic>{
        'key': 'smtp_password',
        'type': 'secret',
        'visible_when': <String, dynamic>{
          'field': 'allow_external',
          'op': 'eq',
          'value': true,
        },
        'required_when': <String, dynamic>{'state': ['enabled']},
      });

      expect(field.visibleWhen?.field, 'allow_external');
      expect(field.visibleWhen?.op, 'eq');
      expect(field.requiredWhen?.stateValues, ['enabled']);
    });

    test('normalises v2 option objects and numeric constraints', () {
      final field = FieldSchema.fromJson(<String, dynamic>{
        'key': 'max_rows',
        'type': 'integer',
        'options': [
          <String, dynamic>{'value': 10, 'label': 'Ten'},
          <String, dynamic>{'value': 20, 'label': 'Twenty'},
        ],
        'min': 1,
        'max': '50',
        'order': '7',
      });

      expect(field.options.first.label, 'Ten');
      expect(field.options.first.value, 10);
      expect(field.min, 1);
      expect(field.max, 50);
      expect(field.order, 7);
    });
  });

  group('CapabilityState wire names', () {
    test('round-trips distinct lifecycle states', () {
      for (final state in CapabilityState.values) {
        expect(CapabilityState.fromWire(state.wireName), state);
      }
      expect(CapabilityState.fromWire('disabled'),
          CapabilityState.installedDisabled);
      expect(CapabilityState.fromWire('never_heard_of'),
          CapabilityState.unknown);
    });
  });
}
