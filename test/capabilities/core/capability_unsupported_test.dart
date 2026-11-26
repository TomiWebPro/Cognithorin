import 'dart:convert';
import 'dart:io';

import 'package:cognithor_frontend/capabilities/models/capability_adapter.dart';
import 'package:cognithor_frontend/capabilities/models/capability_descriptor.dart';
import 'package:cognithor_frontend/capabilities/models/capability_state.dart';
import 'package:cognithor_frontend/capabilities/models/field_schema.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// The host must name every contribution it cannot render, not just a future
/// schema version. These cases use the canonical synthetic fixtures plus a v2
/// descriptor that smuggles an unknown type past the version check.
void main() {
  Map<String, dynamic> fixture(String name) {
    final file = File(
      'test${Platform.pathSeparator}fixtures${Platform.pathSeparator}$name',
    );
    if (!file.existsSync()) {
      fail('Missing canonical descriptor fixture: ${file.path}');
    }
    return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  }

  CapabilityDescriptor adapt(Map<String, dynamic> manifest) =>
      CapabilityAdapter.adaptAppRecord(AppRecord(
        appId: (manifest['app_id'] ?? manifest['plugin']?['id'] ?? 'x').toString(),
        name: (manifest['name'] ?? manifest['plugin']?['name'] ?? 'X').toString(),
        manifest: jsonEncode(manifest),
      ));

  group('CapabilityDescriptor.unsupportedContributions', () {
    test('a v1 manifest and a fully supported v2 descriptor render completely',
        () {
      final v1 = adapt(fixture('plugin_v1.json'));
      final v2 = adapt(fixture('plugin_v2_dynamic.json'));

      expect(v1.unsupportedContributions(), isEmpty,
          reason: 'v1 tool output type `list` is not a rendered field');
      expect(v2.unsupportedContributions(), isEmpty);
      expect(v1.unsupported, isFalse);
      expect(v2.unsupported, isFalse);
    });

    test('the v3 fixture is unsupported with each contribution named', () {
      final d = adapt(fixture('plugin_v3_unsupported.json'));

      final contributions = d.unsupportedContributions();
      expect(contributions, contains('descriptor schema_version 3'));
      expect(contributions, contains("field 'layout' type 'unknown_widget'"));
      expect(contributions, contains("surface 'world_map' type 'map'"));
      expect(contributions, contains("action 'teleport' type 'teleport'"));
      expect(
        contributions,
        contains(
          'plugin requires host 2.0.0 or newer '
          '(this host ${CapabilityAdapterSupport.hostVersion})',
        ),
        reason: 'the fixture also requires a newer host contract',
      );

      final derived = CapabilityAdapter.deriveState(descriptor: d);
      expect(derived.state, CapabilityState.unavailable);
      for (final part in contributions) {
        expect(derived.reason, contains(part));
      }
    });

    test('an unknown type in an otherwise supported v2 descriptor is flagged',
        () {
      // A v2 descriptor can add a field the host does not understand. Reporting
      // only the schema version would let the registry call this `enabled`
      // while its renderer silently drops the field.
      final d = adapt(<String, dynamic>{
        'schema_version': 2,
        'plugin': <String, dynamic>{'id': 'future_v2', 'name': 'Future V2'},
        'installation_settings': <String, dynamic>{
          'fields': [
            <String, dynamic>{
              'key': 'layout',
              'type': 'unknown_widget',
              'apply': 'immediate',
            },
          ],
        },
      });

      expect(d.unsupportedContributions(),
          ["field 'layout' type 'unknown_widget'"]);
      expect(d.unsupported, isTrue,
          reason: 'unknown contributions must not be silently dropped');
      expect(
          CapabilityAdapter.deriveState(descriptor: d).state,
          CapabilityState.unavailable);
    });

    test('a declared unknown apply or condition op is flagged, absent apply is not',
        () {
      final d = adapt(<String, dynamic>{
        'schema_version': 2,
        'plugin': <String, dynamic>{'id': 'timing', 'name': 'Timing'},
        'installation_settings': <String, dynamic>{
          'fields': [
            <String, dynamic>{
              'key': 'later_field',
              'type': 'string',
              'apply': 'later',
              'visible_when': <String, dynamic>{
                'field': 'mode',
                'op': 'fuzzy',
                'value': 'x',
              },
            },
            <String, dynamic>{'key': 'plain_field', 'type': 'string'},
          ],
        },
      });

      final contributions = d.unsupportedContributions();
      expect(contributions, contains("field 'later_field' apply 'later'"));
      expect(contributions, contains("condition op 'fuzzy'"));
      expect(contributions, isNot(contains("field 'plain_field' apply ''")));
      expect(contributions, hasLength(2));
    });

    test('unknown condition ops nested under all/any/not are flagged', () {
      // CAPABILITY_PLUGIN_API.md §5.2 nests conditions with all/any/not, and
      // §2 rule 3 forbids silently treating a newer operator as understood.
      // Checking only a top-level `op` would let a descriptor hide an operator
      // the host cannot explain below a boolean node and still render enabled.
      final d = adapt(<String, dynamic>{
        'schema_version': 2,
        'plugin': <String, dynamic>{'id': 'nested_cond', 'name': 'Nested'},
        'installation_settings': <String, dynamic>{
          'fields': [
            <String, dynamic>{
              'key': 'gated',
              'type': 'string',
              'visible_when': <String, dynamic>{
                'all': [
                  <String, dynamic>{
                    'field': 'mode',
                    'op': 'eq',
                    'value': 'extended',
                  },
                  <String, dynamic>{
                    'any': [
                      <String, dynamic>{'state': 'enabled'},
                      <String, dynamic>{
                        'not': <String, dynamic>{
                          'field': 'flag',
                          'op': 'fuzzy',
                          'value': 'maybe',
                        },
                      },
                    ],
                  },
                ],
              },
            },
          ],
        },
      });

      final contributions = d.unsupportedContributions();
      expect(contributions, contains("condition op 'fuzzy'"),
          reason: 'an unknown operator nested under not/any/all must be named');
      expect(contributions, isNot(contains("condition op 'eq'")),
          reason: 'a declared operator the host understands stays supported');
      expect(d.unsupported, isTrue);
      expect(CapabilityAdapter.deriveState(descriptor: d).state,
          CapabilityState.unavailable,
          reason: 'an unexplained nested condition must not be silently enabled');
    });

    test('unknown fields in agent settings and action params are flagged', () {
      // Agent-settings fields and action params become host-rendered forms too.
      // Flagging only installation fields would let an unknown type be silently
      // dropped or coerced by the renderer, which is exactly what unknown-safe
      // forbids (CAPABILITY_PLUGIN_API.md §2 rule 3, §5, §9).
      final d = adapt(<String, dynamic>{
        'schema_version': 2,
        'plugin': <String, dynamic>{'id': 'nested_unknown', 'name': 'Nested'},
        'agent_settings': <String, dynamic>{
          'sections': [
            <String, dynamic>{
              'id': 'future',
              'fields': [
                <String, dynamic>{
                  'key': 'hologram',
                  'type': 'hologram',
                  'apply': 'whenever',
                },
              ],
            },
          ],
        },
        'ui': <String, dynamic>{
          'actions': [
            <String, dynamic>{
              'id': 'beam',
              'type': 'button',
              'params': [
                <String, dynamic>{
                  'key': 'target',
                  'type': 'teleporter',
                  'visible_when': <String, dynamic>{
                    'field': 'mode',
                    'op': 'fuzzy',
                    'value': 'x',
                  },
                },
              ],
            },
          ],
        },
      });

      final contributions = d.unsupportedContributions();
      expect(contributions,
          contains("agent setting future: field 'hologram' type 'hologram'"));
      expect(contributions,
          contains("agent setting future: field 'hologram' apply 'whenever'"));
      expect(contributions,
          contains("action beam param: field 'target' type 'teleporter'"));
      expect(contributions, contains("action beam param: condition op 'fuzzy'"));
      expect(d.unsupported, isTrue);
      expect(CapabilityAdapter.deriveState(descriptor: d).state,
          CapabilityState.unavailable,
          reason: 'an unknown nested contribution must not be silently enabled');
    });

    test('a declared host-version range outside this host is unsupported', () {
      // CAPABILITY_PLUGIN_API.md §12: min_host/max_host are a distinct
      // negotiation dimension. Reporting only schema/field/surface/action
      // support would let a descriptor that requires a newer host be rendered
      // and enabled as if this host understood it.
      final tooNew = adapt(<String, dynamic>{
        'schema_version': 2,
        'plugin': <String, dynamic>{
          'id': 'future_host',
          'name': 'Future Host',
          'min_host': '2.0.0',
        },
      });
      final tooOld = adapt(<String, dynamic>{
        'schema_version': 2,
        'plugin': <String, dynamic>{
          'id': 'old_host',
          'name': 'Old Host',
          'max_host': '0.9.0',
        },
      });

      expect(
        tooNew.unsupportedContributions(),
        contains(
          'plugin requires host 2.0.0 or newer '
          '(this host ${CapabilityAdapterSupport.hostVersion})',
        ),
      );
      expect(
        tooOld.unsupportedContributions(),
        contains(
          'plugin requires host 0.9.0 or older '
          '(this host ${CapabilityAdapterSupport.hostVersion})',
        ),
      );
      expect(CapabilityAdapter.deriveState(descriptor: tooNew).state,
          CapabilityState.unavailable);
      expect(CapabilityAdapter.deriveState(descriptor: tooOld).state,
          CapabilityState.unavailable);
    });

    test('a compatible host range stays supported and bounds are preserved', () {
      final d = adapt(<String, dynamic>{
        'schema_version': 2,
        'plugin': <String, dynamic>{
          'id': 'compatible_host',
          'name': 'Compatible Host',
          'min_host': '1.0.0',
          'max_host': '2.0.0',
        },
      });

      expect(d.plugin.minHost, '1.0.0');
      expect(d.plugin.maxHost, '2.0.0');
      expect(d.unsupportedContributions(), isEmpty,
          reason: 'a declared bound this host satisfies is not unsupported');
      expect(d.unsupported, isFalse);
    });

    test('an unparseable declared host bound is reported, not accepted', () {
      final d = adapt(<String, dynamic>{
        'schema_version': 2,
        'plugin': <String, dynamic>{
          'id': 'malformed_host',
          'name': 'Malformed Host',
          'min_host': 'future',
        },
      });

      expect(d.unsupportedContributions(),
          contains("plugin declares invalid host bound 'future'"));
      expect(d.unsupported, isTrue);
    });

    test('an adapted secret never carries a value in the descriptor', () {
      final d = adapt(fixture('plugin_v2_dynamic.json'));
      final secret = d.installationFields.singleWhere((f) => f.key == 'smtp_password');

      expect(secret.type, CapabilityFieldType.secret);
      expect(secret.defaultValue, isNull);

      final raw = (d.rawManifest['installation_settings'] as Map)['fields']
          as List<Object?>;
      final rawSecret = raw.firstWhere(
            (f) => (f as Map)['key'] == 'smtp_password',
          ) as Map;
      expect(rawSecret.containsKey('value'), isFalse);
      expect(rawSecret.containsKey('default'), isFalse);
    });
  });
}
