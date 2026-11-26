/// Needs-configuration is still a backend gap: this backend has no validation,
/// no revisions and cannot block enablement. The browser may only report what
/// is observable — a declared-required field with no stored value and no
/// default — and must say plainly that nothing is enforced. These tests pin
/// that line: honest observation, no invented backend state, no echoed values.
library;

import 'dart:convert';

import 'package:cognithor_frontend/capabilities/browser/config_readiness.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AppRecord appWithSchema(Object? configSchema, {String? manifestOverride}) =>
      AppRecord(
        appId: 'weather',
        name: 'Weather',
        manifest: manifestOverride ??
            (configSchema == null
                ? null
                : jsonEncode({'config_schema': configSchema})),
      );

  AgentAppRecord installed({String? config}) => AgentAppRecord(
        agentId: 'a1',
        appId: 'weather',
        config: config,
      );

  group('inspectConfigReadiness', () {
    test('a declared-required field with no stored value and no default is '
        'reported, with the backend gap stated', () {
      final readiness = inspectConfigReadiness(
        appWithSchema([
          {'name': 'api_key', 'type': 'string', 'required': true},
          {'name': 'max_rows', 'type': 'integer', 'required': false},
        ]),
        installed(),
      );

      expect(readiness.schemaReadable, isTrue);
      expect(readiness.declaredRequiredFields, 1);
      expect(readiness.needsAttention, isTrue);
      expect(readiness.missingFields, ['api_key']);
      expect(readiness.label, contains('api_key'));
      expect(readiness.explanation,
          contains(ConfigReadiness.missingConfigNotice));
      expect(readiness.explanation, contains('does not validate'));
    });

    test('a stored value or a declared default satisfies the field', () {
      final stored = inspectConfigReadiness(
        appWithSchema([
          {'name': 'api_key', 'type': 'string', 'required': true},
        ]),
        installed(config: jsonEncode({'api_key': 'live-value'})),
      );
      final defaulted = inspectConfigReadiness(
        appWithSchema([
          {'name': 'api_key', 'type': 'string', 'required': true, 'default': 'x'},
        ]),
        installed(),
      );

      expect(stored.needsAttention, isFalse);
      expect(defaulted.needsAttention, isFalse);
      // Neither explanation may echo a stored value — secrets never cross.
      expect(stored.explanation, isNot(contains('live-value')));
    });

    test('descriptor-shaped keys and stringified required flags are read', () {
      final readiness = inspectConfigReadiness(
        appWithSchema([
          {'key': 'token', 'type': 'secret', 'required': 'true'},
        ]),
        installed(),
      );

      expect(readiness.declaredRequiredFields, 1);
      expect(readiness.missingFields, ['token']);
    });

    test('no declaration is not a needs-configuration state', () {
      final noManifest = inspectConfigReadiness(appWithSchema(null), installed());
      final noFields = inspectConfigReadiness(appWithSchema([]), installed());
      final optionalOnly = inspectConfigReadiness(
        appWithSchema([
          {'name': 'max_rows', 'type': 'integer', 'required': false},
        ]),
        installed(),
      );

      for (final readiness in [noManifest, noFields, optionalOnly]) {
        expect(readiness.needsAttention, isFalse);
        expect(readiness.missingFields, isEmpty);
      }
      expect(noManifest.schemaReadable, isFalse);
      expect(noFields.schemaReadable, isTrue);
      expect(noFields.declaredRequiredFields, 0);
    });

    test('a malformed manifest or schema makes no claim', () {
      final badJson = inspectConfigReadiness(
        appWithSchema(null, manifestOverride: '{not json'),
        installed(),
      );
      final nonList = inspectConfigReadiness(
        appWithSchema(null, manifestOverride: jsonEncode({'config_schema': 7})),
        installed(),
      );

      for (final readiness in [badJson, nonList]) {
        expect(readiness.schemaReadable, isFalse);
        expect(readiness.needsAttention, isFalse);
        expect(readiness.label, isEmpty);
      }
    });

    test('a broken stored config degrades to no stored value without throwing',
        () {
      final readiness = inspectConfigReadiness(
        appWithSchema([
          {'name': 'api_key', 'type': 'string', 'required': true},
        ]),
        installed(config: '{not json'),
      );

      expect(readiness.schemaReadable, isTrue);
      expect(readiness.missingFields, ['api_key']);
    });

    test('malformed entries are skipped, not coerced into false needs', () {
      final readiness = inspectConfigReadiness(
        appWithSchema([
          'not a field',
          {'name': '', 'type': 'string', 'required': true},
          {'name': 'ok', 'type': 'string', 'required': true},
          {'name': 'ok', 'type': 'string', 'required': true},
        ]),
        installed(),
      );

      expect(readiness.declaredRequiredFields, 3);
      expect(readiness.missingFields, ['ok']);
    });
  });
}
