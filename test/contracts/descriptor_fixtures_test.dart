import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/no_app_ids.dart';
import 'src/descriptor_fixtures.dart';

void main() {
  File fixture(String name) {
    final root = findPackageRoot(Directory.current);
    return File(
      '${root.path}${Platform.pathSeparator}test'
      '${Platform.pathSeparator}fixtures'
      '${Platform.pathSeparator}$name',
    );
  }

  Map<String, dynamic> load(String name) =>
      loadDescriptorFixture(fixture(name));

  Map<String, dynamic> field(Map<String, dynamic> descriptor, String key) =>
      installationFields(descriptor).firstWhere((f) => f['key'] == key);

  group('synthetic descriptor fixtures', () {
    test('all three fixtures are present, shaped and versioned', () {
      final v1 = load('plugin_v1.json');
      final v2 = load('plugin_v2_dynamic.json');
      final v3 = load('plugin_v3_unsupported.json');

      // v1 is an unadapted manifest: no schema_version, has app_id + configs.
      expect(v1.containsKey('schema_version'), isFalse);
      expect(stringOf(v1, 'app_id'), matches(RegExp(r'^[a-z][a-z0-9_]{1,64}$')));
      expect(objectList(v1['config_schema'], 'config_schema'), isNotEmpty);
      expect(objectList(v1['parameters'], 'parameters'), isNotEmpty);

      expect(v2['schema_version'], 2);
      expect(stringOf(v2['plugin'], 'id'), isNotEmpty);
      expect(installationFields(v2), isNotEmpty);

      expect(v3['schema_version'], 3);
      expect(surfaces(v3), isNotEmpty);
      expect(actions(v3), isNotEmpty);
    });

    test('a missing fixture fails loudly instead of passing vacuously', () {
      expect(
        () => loadDescriptorFixture(fixture('__does_not_exist__.json')),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Missing descriptor fixture'),
          ),
        ),
      );
    });

    test('v1 -> v2 adaptation keeps identity and config keys', () {
      final v1 = load('plugin_v1.json');
      final v2 = load('plugin_v2_dynamic.json');

      // app_id -> plugin.id; config_schema names survive as v2 field keys.
      expect(v2['plugin']['id'], stringOf(v1, 'app_id'));
      expect(
        v2FieldKeys(v2),
        containsAll(v1ConfigKeys(v1)),
        reason: 'adaptation must not drop v1 configuration fields',
      );
    });

    test('a new v2 field renders from advertised types with no frontend code', () {
      final v1 = load('plugin_v1.json');
      final v2 = load('plugin_v2_dynamic.json');

      final added = v2FieldKeys(v2)
          .where((key) => !v1ConfigKeys(v1).contains(key))
          .toList();
      expect(added, isNotEmpty);
      expect(added, contains('thread_view'));
      for (final key in added) {
        final f = field(v2, key);
        expect(
          HostContract.advertised.fieldTypes,
          contains(f['type']),
          reason: 'new field $key must use a type the host already renders',
        );
        expect(
          HostContract.advertised.applyTimings,
          contains(f['apply']),
          reason: 'new field $key must declare when it applies',
        );
      }
    });

    test('secret field is write-only and never carries a value', () {
      final v2 = load('plugin_v2_dynamic.json');
      final secret = field(v2, 'smtp_password');

      expect(secret['type'], 'secret');
      expect(secret['write_only'], isTrue);
      expect(
        secretsWithValues(v2),
        isEmpty,
        reason: 'a descriptor must not echo a secret default or value',
      );
      expect(secret.containsKey('default'), isFalse);
      expect(secret.containsKey('value'), isFalse);
    });

    test('conditional field references a known field and an allowed op', () {
      final v2 = load('plugin_v2_dynamic.json');
      final condition = field(v2, 'smtp_password')['visible_when']
          as Map<String, dynamic>;

      expect(HostContract.advertised.conditionOps, contains(condition['op']));
      expect(
        v2FieldKeys(v2),
        contains(condition['field']),
        reason: 'a condition referencing an unknown field is a descriptor error',
      );
      expect(condition['op'], 'eq');
      expect(condition['field'], 'allow_external');
    });

    test('v2 surface and action types are fully supported by the host', () {
      final v2 = load('plugin_v2_dynamic.json');
      expect(
        unsupportedContributions(v2, HostContract.advertised),
        isEmpty,
        reason: 'this descriptor must render with zero central app code',
      );
    });

    test('v3 future descriptor parses but is flagged unsupported, not crashed', () {
      final v3 = load('plugin_v3_unsupported.json');
      final unsupported = unsupportedContributions(v3, HostContract.advertised);

      expect(unsupported, isNotEmpty);
      expect(unsupported, contains('descriptor schema_version 3'));
      expect(unsupported, contains("field 'layout' type 'unknown_widget'"));
      expect(unsupported, contains("surface 'world_map' type 'map'"));
      expect(unsupported, contains("action 'teleport' type 'teleport'"));

      expect(HostContract.advertised.descriptorVersions, isNot(contains(3)));
      expect(HostContract.advertised.fieldTypes,
          isNot(contains('unknown_widget')));
      expect(HostContract.advertised.surfaceTypes, isNot(contains('map')));
      expect(HostContract.advertised.actionTypes, isNot(contains('teleport')));
    });

    test('drift in a surface type fails loudly', () {
      final decoded = jsonDecode(fixture('plugin_v2_dynamic.json').readAsStringSync())
          as Map<String, dynamic>;
      final ui = decoded['ui'] as Map<String, dynamic>;
      final surfacesList = ui['surfaces'] as List;
      (surfacesList.first as Map<String, dynamic>)['type'] = 'map';

      final unsupported = unsupportedContributions(decoded, HostContract.advertised);
      expect(unsupported, contains("surface 'mailbox' type 'map'"));
    });

    test('drift that gives a secret a default fails loudly', () {
      final decoded = jsonDecode(fixture('plugin_v2_dynamic.json').readAsStringSync())
          as Map<String, dynamic>;
      final fields = (decoded['installation_settings'] as Map<String, dynamic>)['fields']
          as List;
      final secret = fields.firstWhere(
        (f) => (f as Map<String, dynamic>)['key'] == 'smtp_password',
      ) as Map<String, dynamic>;
      secret['default'] = 'hunter2';

      expect(secretsWithValues(decoded), contains('smtp_password'));
    });
  });
}
