import 'dart:convert';

import 'package:cognithor_frontend/capabilities/models/capability_adapter.dart';
import 'package:cognithor_frontend/capabilities/models/capability_descriptor.dart';
import 'package:cognithor_frontend/capabilities/models/capability_state.dart';
import 'package:cognithor_frontend/capabilities/models/field_schema.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CapabilityAdapter.adaptAppRecord (v1 manifest)', () {
    test('adapts a flat config_schema and maps password to secret', () {
      final manifest = <String, dynamic>{
        'app_id': 'example_mail',
        'name': 'Example Mail',
        'description': 'Addressed messages.',
        'version': '1.2.0',
        'author': 'dept/mem',
        'icon': '✉',
        'parameters': [
          <String, dynamic>{
            'name': 'op',
            'type': 'string',
            'required': false,
            'enum': ['send', 'inbox', 'sent'],
          },
        ],
        'outputs': [
          <String, dynamic>{'name': 'success', 'type': 'boolean', 'required': true},
        ],
        'config_schema': [
          <String, dynamic>{
            'name': 'smtp_password',
            'type': 'password',
            'label': 'SMTP password',
            'required': true,
          },
          <String, dynamic>{
            'name': 'max_rows',
            'type': 'integer',
            'label': 'Max rows',
            'required': false,
            'default': 20,
          },
        ],
      };
      final record = AppRecord(
        appId: 'example_mail',
        name: 'Example Mail',
        manifest: jsonEncode(manifest),
      );

      final d = CapabilityAdapter.adaptAppRecord(record);

      expect(d.schemaVersion, 1, reason: 'v1 manifests are schema version 1');
      expect(d.plugin.id, 'example_mail');
      expect(d.plugin.name, 'Example Mail');
      expect(d.plugin.version, '1.2.0');
      expect(d.tool.parameters.single.options.map((o) => o.value),
          ['send', 'inbox', 'sent']);
      expect(d.tool.outputs.single.key, 'success');

      expect(d.installationFields, hasLength(2));
      final password = d.installationFields.firstWhere(
        (f) => f.key == 'smtp_password',
      );
      expect(password.type, CapabilityFieldType.secret);
      expect(password.secret, isTrue);
      expect(password.rawType, 'password',
          reason: 'the original wire type is preserved for re-interpretation');
      final rows = d.installationFields.firstWhere((f) => f.key == 'max_rows');
      expect(rows.defaultValue, 20);
    });

    test('effective fingerprint tracks authoritative record fields while the '
        'raw manifest fingerprint does not', () {
      const manifest =
          '{"app_id":"same_app","name":"Same App","config_schema":[]}';
      final original = CapabilityAdapter.adaptAppRecord(AppRecord(
        appId: 'same_app',
        name: 'Same App',
        isAvailable: true,
        manifest: manifest,
      ));
      final disabled = CapabilityAdapter.adaptAppRecord(AppRecord(
        appId: 'same_app',
        name: 'Same App',
        isAvailable: false,
        manifest: manifest,
      ));

      expect(disabled.rawManifestFingerprint, original.rawManifestFingerprint,
          reason: 'the manifest column itself did not change');
      expect(disabled.effectiveFingerprint,
          isNot(original.effectiveFingerprint),
          reason: 'is_available is authoritative record state');
    });

    test('keeps unknown top-level fields and the raw manifest', () {
      final manifest = <String, dynamic>{
        'app_id': 'future_app',
        'name': 'Future App',
        'config_schema': [],
        'future_flag': <String, dynamic>{'nested': true},
      };
      final source = jsonEncode(manifest);
      final d = CapabilityAdapter.adaptAppRecord(
        AppRecord(appId: 'future_app', name: 'Future App', manifest: source),
      );

      expect(d.unknownFields['future_flag'], isNotNull);
      expect(d.rawManifest['future_flag'], isNotNull);
      expect(d.rawManifestSource, source);
      expect(d.rawManifestFingerprint,
          CapabilityAdapter.fingerprint(source));
    });

    test('an authoritative global disable cannot be masked by a stale manifest '
        'flag', () {
      // `is_available` is an AppRecord column written by PUT /apps/{app_id},
      // not descriptor metadata. The v1 manifest column is unvalidated JSON
      // and can keep an old copy; trusting it would leave a globally disabled
      // app looking enabled and hide the change from cache invalidation.
      final manifest = jsonEncode(<String, dynamic>{
        'app_id': 'stale_flag_app',
        'name': 'Stale Flag App',
        'is_available': true,
        'config_schema': const [],
      });
      final disabled = CapabilityAdapter.adaptAppRecord(AppRecord(
        appId: 'stale_flag_app',
        name: 'Stale Flag App',
        isAvailable: false,
        manifest: manifest,
      ));
      final enabled = CapabilityAdapter.adaptAppRecord(AppRecord(
        appId: 'stale_flag_app',
        name: 'Stale Flag App',
        isAvailable: true,
        manifest: manifest,
      ));

      expect(disabled.isAvailable, isFalse,
          reason: 'the authoritative column wins over the stale manifest copy');
      expect(enabled.isAvailable, isTrue);
      expect(disabled.effectiveFingerprint,
          isNot(enabled.effectiveFingerprint),
          reason: 'a global disable must invalidate a cached snapshot');
      expect(disabled.rawManifest['is_available'], true,
          reason: 'the unvalidated manifest is preserved verbatim');
    });

    test('a malformed manifest degrades to AppRecord identity without throwing',
        () {
      final d = CapabilityAdapter.adaptAppRecord(AppRecord(
        appId: 'odd_app',
        name: 'Odd App',
        manifest: '{not valid json',
      ));

      expect(d.plugin.id, 'odd_app');
      expect(d.plugin.name, 'Odd App');
      expect(d.installationFields, isEmpty);
      expect(d.rawManifestSource, '{not valid json');
    });

    test('a scalar config_schema yields no fields instead of a crash', () {
      final d = CapabilityAdapter.adaptAppRecord(AppRecord(
        appId: 'odd_app',
        name: 'Odd App',
        manifest: jsonEncode(<String, dynamic>{
          'app_id': 'odd_app',
          'config_schema': 'not-a-list',
        }),
      ));

      expect(d.installationFields, isEmpty);
    });

    test('an unvalidated stale app_id cannot override the authoritative record id',
        () {
      // The backend joins catalog rows to installations by AppRecord.app_id,
      // but the v1 manifest column is unvalidated JSON and can carry a stale
      // app_id. Trusting the manifest would fork one catalog row into two
      // capabilities; the canonical identity must use the authoritative key.
      final manifest = jsonEncode(<String, dynamic>{
        'app_id': 'stale_manifest_id',
        'name': 'Real App',
        'config_schema': const [],
      });
      final d = CapabilityAdapter.adaptAppRecord(AppRecord(
        appId: 'real_id',
        name: 'Real App',
        manifest: manifest,
      ));

      expect(d.plugin.id, 'real_id');
      expect(d.rawManifestSource, manifest,
          reason: 'the unvalidated manifest is preserved verbatim');
      expect(d.rawManifest['app_id'], 'stale_manifest_id',
          reason: 'a later host can still re-interpret the original source');
    });
  });

  group('CapabilityAdapter.adaptAppRecord (v2-shaped descriptor)', () {
    test('reads nested descriptor sections', () {
      final manifest = <String, dynamic>{
        'schema_version': 2,
        'plugin': <String, dynamic>{
          'id': 'example_mail',
          'name': 'Example Mail',
          'version': '1.2.0',
          'min_host': '1.0.0',
        },
        'installation_settings': <String, dynamic>{
          'fields': [
            <String, dynamic>{
              'key': 'max_rows',
              'type': 'integer',
              'apply': 'next_turn',
            },
          ],
        },
        'agent_settings': <String, dynamic>{
          'sections': [
            <String, dynamic>{
              'id': 'notifications',
              'label': 'Mail notifications',
              'fields': [
                <String, dynamic>{'key': 'notify', 'type': 'boolean'},
              ],
            },
          ],
        },
        'permissions': [
          <String, dynamic>{'id': 'net.smtp', 'label': 'SMTP', 'default': false},
        ],
        'ui': <String, dynamic>{
          'surfaces': [
            <String, dynamic>{
              'id': 'mailbox',
              'type': 'messages',
              'label': 'Mail',
              'order': 20,
              'visible_when': <String, dynamic>{'state': ['enabled']},
              'data': <String, dynamic>{'op': 'inbox'},
            },
          ],
          'actions': [
            <String, dynamic>{
              'id': 'send',
              'type': 'message',
              'label': 'Send',
              'params': [
                <String, dynamic>{
                  'key': 'to',
                  'type': 'string',
                  'required': true,
                },
              ],
            },
          ],
        },
        'lifecycle': <String, dynamic>{
          'auto_enable': false,
          'disable_behavior': 'archive_tabs',
        },
        'events': ['message.sent', 'message.received'],
      };

      final d = CapabilityAdapter.adaptAppRecord(AppRecord(
        appId: 'example_mail',
        name: 'Example Mail',
        manifest: jsonEncode(manifest),
      ));

      expect(d.schemaVersion, 2);
      expect(d.unsupported, isFalse);
      expect(d.plugin.minHost, '1.0.0');
      expect(d.installationFields.single.apply, CapabilityApplyTiming.nextTurn);
      expect(d.agentSettingsSections.single.id, 'notifications');
      expect(d.agentSettingsSections.single.appId, 'example_mail');
      expect(d.permissions.single.id, 'net.smtp');
      expect(d.surfaces.single.visibleStates, ['enabled']);
      expect(d.surfaces.single.data['op'], 'inbox');
      expect(d.actions.single.params.single.required, isTrue);
      expect(d.lifecycle.disableBehavior, 'archive_tabs');
      expect(d.events, ['message.sent', 'message.received']);
    });

    test('a schema version above the host ceiling is flagged unsupported', () {
      final d = CapabilityAdapter.adaptAppRecord(AppRecord(
        appId: 'v3_app',
        name: 'V3 App',
        manifest: jsonEncode(<String, dynamic>{
          'schema_version': 3,
          'plugin': {'id': 'v3_app', 'name': 'V3 App'},
        }),
      ));

      expect(d.unsupported, isTrue);
    });
  });

  group('CapabilityAdapter.adaptAgentAppRecord', () {
    test('decodes config JSON and does not fabricate a revision', () {
      final installation = CapabilityAdapter.adaptAgentAppRecord(
        AgentAppRecord(
          agentId: 'agent-1',
          appId: 'example_mail',
          isEnabled: true,
          config: jsonEncode(<String, dynamic>{'max_rows': 30}),
        ),
      );

      expect(installation.agentId, 'agent-1');
      expect(installation.appId, 'example_mail');
      expect(installation.isEnabled, isTrue);
      expect(installation.config['max_rows'], 30);
      expect(installation.configRevision, isNull,
          reason: 'v1 exposes no config_revision');
    });

    test('a malformed config string degrades to an empty map', () {
      final installation = CapabilityAdapter.adaptAgentAppRecord(
        AgentAppRecord(
          agentId: 'agent-1',
          appId: 'example_mail',
          config: '[broken',
        ),
      );

      expect(installation.config, isEmpty);
      expect(installation.rawConfigString, '[broken');
    });
  });

  group('CapabilityAdapter.redactSecrets', () {
    CapabilityDescriptor descriptorWithSecret() =>
        CapabilityAdapter.adaptAppRecord(AppRecord(
          appId: 'notify',
          name: 'Notify',
          manifest: jsonEncode(<String, dynamic>{
            'app_id': 'notify',
            'name': 'Notify',
            'config_schema': [
              <String, dynamic>{
                'name': 'api_key',
                'type': 'password',
                'required': true,
              },
              <String, dynamic>{'name': 'max_rows', 'type': 'integer'},
            ],
          }),
        ));

    test('strips the secret value and raw JSON but keeps truthful set state', () {
      final rawConfig = jsonEncode(<String, dynamic>{
        'api_key': 'super-secret-value',
        'max_rows': 20,
      });
      final installation = CapabilityAdapter.adaptAgentAppRecord(AgentAppRecord(
        agentId: 'agent-1',
        appId: 'notify',
        isEnabled: true,
        config: rawConfig,
      ));

      final safe = CapabilityAdapter.redactSecrets(
        installation,
        descriptorWithSecret(),
      );

      expect(safe.config.containsKey('api_key'), isFalse,
          reason: 'a write-only secret must not reach a settings renderer');
      expect(safe.config['max_rows'], 20,
          reason: 'non-secret configuration is preserved');
      expect(safe.rawConfigString, isNull,
          reason: 'the raw JSON string could embed the same plaintext secret');
      expect(safe.setSecretKeys, {'api_key'});
      expect(safe.agentId, 'agent-1');
      expect(safe.isEnabled, isTrue);

      expect(installation.config['api_key'], 'super-secret-value',
          reason: 'the caller-owned installation is not mutated');
      expect(installation.rawConfigString, rawConfig);
    });

    test('an absent secret yields no key and no fabricated value', () {
      final installation = CapabilityAdapter.adaptAgentAppRecord(AgentAppRecord(
        agentId: 'agent-1',
        appId: 'notify',
        config: jsonEncode(<String, dynamic>{'max_rows': 20}),
      ));

      final safe = CapabilityAdapter.redactSecrets(
        installation,
        descriptorWithSecret(),
      );

      expect(safe.setSecretKeys, isEmpty);
      expect(safe.config.containsKey('api_key'), isFalse);
    });

    test('is a no-op when the descriptor declares no secret fields', () {
      final installation = CapabilityAdapter.adaptAgentAppRecord(AgentAppRecord(
        agentId: 'agent-1',
        appId: 'notify',
        config: jsonEncode(<String, dynamic>{'max_rows': 20}),
      ));
      final descriptor = CapabilityAdapter.adaptAppRecord(AppRecord(
        appId: 'notify',
        name: 'Notify',
        manifest: jsonEncode(<String, dynamic>{
          'app_id': 'notify',
          'config_schema': [
            <String, dynamic>{'name': 'max_rows', 'type': 'integer'},
          ],
        }),
      ));

      expect(CapabilityAdapter.redactSecrets(installation, descriptor),
          same(installation));
    });
  });

  group('CapabilityAdapter.withholdConfig', () {
    test('withholds config and raw JSON while keeping identity and history', () {
      final rawConfig = jsonEncode(<String, dynamic>{
        'password': 'plaintext',
        'max_rows': 20,
      });
      final installation = CapabilityAdapter.adaptAgentAppRecord(AgentAppRecord(
        agentId: 'agent-1',
        appId: 'vanished',
        isEnabled: true,
        config: rawConfig,
        installedAt: '2026-11-01T00:00:00Z',
        updatedAt: '2026-11-26T00:00:00Z',
      ));

      final safe = CapabilityAdapter.withholdConfig(installation);

      expect(safe.config, isEmpty,
          reason: 'no descriptor exists to tell a secret from a setting');
      expect(safe.rawConfigString, isNull);
      expect(safe.setSecretKeys, isEmpty,
          reason: 'no set/not-set signal is fabricated without a schema');
      expect(safe.appId, 'vanished');
      expect(safe.agentId, 'agent-1');
      expect(safe.isEnabled, isTrue);
      expect(safe.installedAt, '2026-11-01T00:00:00Z');
      expect(safe.updatedAt, '2026-11-26T00:00:00Z');

      expect(installation.config['password'], 'plaintext',
          reason: 'the caller-owned installation is not mutated');
      expect(installation.rawConfigString, rawConfig);
    });
  });

  group('CapabilityAdapter.deriveState', () {
    CapabilityDescriptor descriptorWithRequired() =>
        CapabilityAdapter.adaptAppRecord(AppRecord(
          appId: 'gated_app',
          name: 'Gated App',
          manifest: jsonEncode(<String, dynamic>{
            'app_id': 'gated_app',
            'name': 'Gated App',
            'config_schema': [
              <String, dynamic>{
                'name': 'api_key',
                'type': 'password',
                'required': true,
              },
              <String, dynamic>{
                'name': 'workspace',
                'type': 'string',
                'required': true,
              },
              <String, dynamic>{
                'name': 'max_rows',
                'type': 'integer',
                'required': false,
                'default': 20,
              },
            ],
          }),
        ));

    CapabilityInstallation installation({
      bool enabled = true,
      Map<String, dynamic> config = const {},
    }) =>
        CapabilityAdapter.adaptAgentAppRecord(AgentAppRecord(
          agentId: 'agent-1',
          appId: 'gated_app',
          isEnabled: enabled,
          config: jsonEncode(config),
        ));

    test('not installed means available', () {
      final result = CapabilityAdapter.deriveState(
        descriptor: descriptorWithRequired(),
      );

      expect(result.state, CapabilityState.available);
      expect(result.reason, isNotEmpty);
    });

    test('installed but disabled means installed_disabled', () {
      final result = CapabilityAdapter.deriveState(
        descriptor: descriptorWithRequired(),
        installation: installation(enabled: false),
      );

      expect(result.state, CapabilityState.installedDisabled);
    });

    test('enabled with a missing required field needs configuration', () {
      final result = CapabilityAdapter.deriveState(
        descriptor: descriptorWithRequired(),
        installation: installation(),
      );

      expect(result.state, CapabilityState.needsConfiguration);
      expect(result.reason, contains('workspace'));
      expect(result.reason, isNot(contains('api_key')),
          reason: 'required secrets are write-only and cannot be judged');
    });

    test('a resolved but unset required secret needs configuration', () {
      // With the set/unset signal resolved from config the backend actually
      // returned, a required secret that is absent is a real missing setting.
      // Without that signal (raw install, withheld config) the existing test
      // above correctly refuses to judge a write-only secret.
      final descriptor = descriptorWithRequired();
      final safe = CapabilityAdapter.redactSecrets(
        installation(config: const {'workspace': 'ready'}),
        descriptor,
      );

      final result = CapabilityAdapter.deriveState(
        descriptor: descriptor,
        installation: safe,
      );

      expect(result.state, CapabilityState.needsConfiguration);
      expect(result.reason, contains('api_key'));
    });

    test('an empty required string still needs configuration', () {
      final result = CapabilityAdapter.deriveState(
        descriptor: descriptorWithRequired(),
        installation: installation(config: {'workspace': '   '}),
      );

      expect(result.state, CapabilityState.needsConfiguration);
    });

    test('a declared default does not mask an invalid stored required value',
        () {
      // v1 manifests routinely declare a default on a required field. The
      // effective value is the stored value when present; an explicitly cleared
      // one must not be hidden behind the manifest default. Otherwise a
      // capability with a missing required setting is reported as `enabled`.
      final descriptor = CapabilityAdapter.adaptAppRecord(AppRecord(
        appId: 'gated_app',
        name: 'Gated App',
        manifest: jsonEncode(<String, dynamic>{
          'app_id': 'gated_app',
          'name': 'Gated App',
          'config_schema': [
            <String, dynamic>{
              'name': 'workspace',
              'type': 'string',
              'required': true,
              'default': '/tmp/default-workspace',
            },
          ],
        }),
      ));

      final cleared = CapabilityAdapter.deriveState(
        descriptor: descriptor,
        installation: installation(config: const {'workspace': ''}),
      );
      expect(cleared.state, CapabilityState.needsConfiguration,
          reason: 'an explicitly cleared required value overrides its default');
      expect(cleared.reason, contains('workspace'));

      final absent = CapabilityAdapter.deriveState(
        descriptor: descriptor,
        installation: installation(),
      );
      expect(absent.state, CapabilityState.enabled,
          reason: 'the default satisfies the field when no value is stored');
    });

    test('a satisfied config means enabled', () {
      final result = CapabilityAdapter.deriveState(
        descriptor: descriptorWithRequired(),
        installation: installation(config: {'workspace': '/tmp/work'}),
      );

      expect(result.state, CapabilityState.enabled);
    });

    test('a globally unavailable source is unavailable', () {
      final d = CapabilityAdapter.adaptAppRecord(AppRecord(
        appId: 'gone_app',
        name: 'Gone App',
        isAvailable: false,
        manifest: jsonEncode(<String, dynamic>{
          'app_id': 'gone_app',
          'name': 'Gone App',
          'is_available': false,
        }),
      ));

      final result = CapabilityAdapter.deriveState(descriptor: d);
      expect(result.state, CapabilityState.unavailable);
    });

    test('an unsupported descriptor is unavailable with an explanation', () {
      final d = CapabilityAdapter.adaptAppRecord(AppRecord(
        appId: 'v3_app',
        name: 'V3 App',
        manifest: jsonEncode(<String, dynamic>{
          'schema_version': 3,
          'plugin': {'id': 'v3_app', 'name': 'V3 App'},
        }),
      ));

      final result = CapabilityAdapter.deriveState(descriptor: d);
      expect(result.state, CapabilityState.unavailable);
      expect(result.reason, contains('not supported'));
    });

    group('stored enum values after a manifest update', () {
      CapabilityDescriptor enumDescriptor({
        List<String> choices = const ['compact', 'full'],
        String defaultValue = 'full',
      }) =>
          CapabilityAdapter.adaptAppRecord(AppRecord(
            appId: 'view_app',
            name: 'View App',
            manifest: jsonEncode(<String, dynamic>{
              'app_id': 'view_app',
              'name': 'View App',
              'config_schema': [
                <String, dynamic>{
                  'name': 'view_mode',
                  'type': 'string',
                  'enum': choices,
                  'default': defaultValue,
                },
              ],
            }),
          ));

      CapabilityInstallation enumInstallation(Map<String, dynamic> config) =>
          CapabilityAdapter.adaptAgentAppRecord(AgentAppRecord(
            agentId: 'agent-1',
            appId: 'view_app',
            isEnabled: true,
            config: jsonEncode(config),
          ));

      test('a stored choice removed from the manifest needs configuration', () {
        // The v1 backend keeps arbitrary config JSON and does not revalidate it
        // when a manifest drops an enum choice. The host must not call this
        // capability `enabled` with an invalid effective value.
        final result = CapabilityAdapter.deriveState(
          descriptor: enumDescriptor(),
          installation: enumInstallation(const {'view_mode': 'legacy'}),
        );

        expect(result.state, CapabilityState.needsConfiguration);
        expect(result.reason, contains('view_mode'));
        expect(result.reason, contains('invalid settings'));
      });

      test('a stale default needs configuration when nothing is stored', () {
        final result = CapabilityAdapter.deriveState(
          descriptor: enumDescriptor(defaultValue: 'legacy'),
          installation: enumInstallation(const {}),
        );

        expect(result.state, CapabilityState.needsConfiguration);
        expect(result.reason, contains('view_mode'));
      });

      test('a still-declared choice stays enabled', () {
        final result = CapabilityAdapter.deriveState(
          descriptor: enumDescriptor(),
          installation: enumInstallation(const {'view_mode': 'compact'}),
        );

        expect(result.state, CapabilityState.enabled);
      });

      test('numeric choices stored as strings are not treated as stale', () {
        final descriptor = CapabilityAdapter.adaptAppRecord(AppRecord(
          appId: 'rows_app',
          name: 'Rows App',
          manifest: jsonEncode(<String, dynamic>{
            'app_id': 'rows_app',
            'config_schema': [
              <String, dynamic>{'name': 'rows', 'type': 'enum', 'enum': [10, 20]},
            ],
          }),
        ));
        final installation = CapabilityAdapter.adaptAgentAppRecord(AgentAppRecord(
          agentId: 'agent-1',
          appId: 'rows_app',
          isEnabled: true,
          config: jsonEncode(<String, dynamic>{'rows': '20'}),
        ));

        expect(
          CapabilityAdapter.deriveState(
            descriptor: descriptor,
            installation: installation,
          ).state,
          CapabilityState.enabled,
          reason: 'wire values are loosely typed; a numeric choice may be '
              'stored as a string',
        );
      });

      test('secret fields are never judged by enum choices', () {
        final descriptor = CapabilityAdapter.adaptAppRecord(AppRecord(
          appId: 'secret_app',
          name: 'Secret App',
          manifest: jsonEncode(<String, dynamic>{
            'app_id': 'secret_app',
            'config_schema': [
              <String, dynamic>{
                'name': 'token',
                'type': 'password',
                'enum': ['current'],
              },
            ],
          }),
        ));
        final installation = CapabilityAdapter.adaptAgentAppRecord(AgentAppRecord(
          agentId: 'agent-1',
          appId: 'secret_app',
          isEnabled: true,
          config: jsonEncode(<String, dynamic>{'token': 'legacy'}),
        ));

        expect(
          CapabilityAdapter.deriveState(
            descriptor: descriptor,
            installation: installation,
          ).state,
          CapabilityState.enabled,
          reason: 'secret values are write-only and never returned',
        );
      });
    });

    group('stored values that contradict the declared field type', () {
      CapabilityDescriptor descriptorWith(List<dynamic> schema) =>
          CapabilityAdapter.adaptAppRecord(AppRecord(
            appId: 'typed_app',
            name: 'Typed App',
            manifest: jsonEncode(<String, dynamic>{
              'app_id': 'typed_app',
              'name': 'Typed App',
              'config_schema': schema,
            }),
          ));

      CapabilityInstallation typedInstallation(Map<String, dynamic> config) =>
          CapabilityAdapter.adaptAgentAppRecord(AgentAppRecord(
            agentId: 'agent-1',
            appId: 'typed_app',
            isEnabled: true,
            config: jsonEncode(config),
          ));

      CapabilityState stateFor(
        List<dynamic> schema,
        Map<String, dynamic> config,
      ) =>
          CapabilityAdapter.deriveState(
            descriptor: descriptorWith(schema),
            installation: typedInstallation(config),
          ).state;

      test('a non-numeric value on an integer field needs configuration', () {
        final result = CapabilityAdapter.deriveState(
          descriptor: descriptorWith([
            <String, dynamic>{
              'name': 'max_rows',
              'type': 'integer',
              'default': 20,
            },
          ]),
          installation: typedInstallation(const {'max_rows': 'not-a-number'}),
        );

        expect(result.state, CapabilityState.needsConfiguration);
        expect(result.reason, contains('max_rows'));
        expect(result.reason, contains('invalid settings'));
      });

      test('a numeric string on a numeric field is not treated as invalid', () {
        // The v1 wire is loosely typed: handlers coerce numeric strings. Only a
        // value that cannot represent the declared type at all is a problem.
        expect(
          stateFor([
            <String, dynamic>{'name': 'max_rows', 'type': 'integer'},
          ], const {'max_rows': '20'}),
          CapabilityState.enabled,
        );
      });

      test('a collection stored for a scalar field needs configuration', () {
        // A manifest retype from a JSON/list field to a scalar leaves the old
        // collection in unvalidated v1 config. Coercing it would invent state.
        final result = CapabilityAdapter.deriveState(
          descriptor: descriptorWith([
            <String, dynamic>{'name': 'label', 'type': 'string'},
          ]),
          installation:
              typedInstallation(const {'label': <String, dynamic>{'old': true}}),
        );

        expect(result.state, CapabilityState.needsConfiguration);
        expect(result.reason, contains('label'));
      });

      test('a json field and a secret field are not type-judged', () {
        expect(
          stateFor([
            <String, dynamic>{'name': 'payload', 'type': 'json'},
            <String, dynamic>{'name': 'token', 'type': 'password'},
          ], const {
            'payload': <String, dynamic>{'any': 'shape'},
            'token': <String, dynamic>{'odd': 'shape'},
          }),
          CapabilityState.enabled,
          reason: 'json accepts any shape and secrets are write-only',
        );
      });
    });

    group('stored values outside declared constraints', () {
      CapabilityDescriptor constrained(List<dynamic> schema) =>
          CapabilityAdapter.adaptAppRecord(AppRecord(
            appId: 'bounded_app',
            name: 'Bounded App',
            manifest: jsonEncode(<String, dynamic>{
              'app_id': 'bounded_app',
              'name': 'Bounded App',
              'config_schema': schema,
            }),
          ));

      CapabilityInstallation stored(Map<String, dynamic> config) =>
          CapabilityAdapter.adaptAgentAppRecord(AgentAppRecord(
            agentId: 'agent-1',
            appId: 'bounded_app',
            isEnabled: true,
            config: jsonEncode(config),
          ));

      CapabilityStateResult derive(
        List<dynamic> schema,
        Map<String, dynamic> config,
      ) =>
          CapabilityAdapter.deriveState(
            descriptor: constrained(schema),
            installation: stored(config),
          );

      test('a value outside declared numeric bounds needs configuration', () {
        final schema = <dynamic>[
          <String, dynamic>{
            'name': 'max_rows',
            'type': 'integer',
            'min': 1,
            'max': 50,
            'default': 20,
          },
        ];

        final tooHigh = derive(schema, const {'max_rows': 100});
        expect(tooHigh.state, CapabilityState.needsConfiguration);
        expect(tooHigh.reason, contains('max_rows'));
        expect(tooHigh.reason, contains('invalid settings'));

        final tooLow = derive(schema, const {'max_rows': 0});
        expect(tooLow.state, CapabilityState.needsConfiguration);

        expect(derive(schema, const {'max_rows': 50}).state,
            CapabilityState.enabled);
        expect(derive(schema, const {}).state, CapabilityState.enabled,
            reason: 'the declared default satisfies the bounds');
      });

      test('a numeric string is judged by the same declared bounds', () {
        // The v1 wire is loosely typed, but '100' is out of range whether it
        // arrives as a num or a string. The renderer and the registry must not
        // disagree just because a handler stored the number as text.
        final schema = <dynamic>[
          <String, dynamic>{
            'name': 'max_rows',
            'type': 'integer',
            'max': 50,
          },
        ];
        expect(derive(schema, const {'max_rows': '100'}).state,
            CapabilityState.needsConfiguration);
        expect(derive(schema, const {'max_rows': '20'}).state,
            CapabilityState.enabled);
      });

      test('string length and pattern violations need configuration', () {
        final schema = <dynamic>[
          <String, dynamic>{
            'name': 'endpoint',
            'type': 'string',
            'min_length': 8,
            'pattern': '^https://',
          },
        ];

        final tooShort = derive(schema, const {'endpoint': 'http://x'});
        expect(tooShort.state, CapabilityState.needsConfiguration);
        expect(tooShort.reason, contains('endpoint'));

        final wrongPattern =
            derive(schema, const {'endpoint': 'http://example.com'});
        expect(wrongPattern.state, CapabilityState.needsConfiguration);

        expect(derive(schema, const {'endpoint': 'https://example.com'}).state,
            CapabilityState.enabled);
      });

      test('list item count violations need configuration', () {
        final schema = <dynamic>[
          <String, dynamic>{
            'name': 'hosts',
            'type': 'host_list',
            'min_items': 1,
            'max_items': 2,
          },
        ];

        expect(derive(schema, const {'hosts': <String>[]}).state,
            CapabilityState.needsConfiguration);
        expect(
            derive(schema, const {
              'hosts': ['a', 'b', 'c'],
            }).state,
            CapabilityState.needsConfiguration);
        expect(
            derive(schema, const {
              'hosts': ['a'],
            }).state,
            CapabilityState.enabled);
      });

      test('a violated declared default also needs configuration', () {
        // A manifest update can tighten a bound while leaving the old default
        // behind. With nothing stored, that default is the effective value.
        final schema = <dynamic>[
          <String, dynamic>{
            'name': 'max_rows',
            'type': 'integer',
            'max': 10,
            'default': 100,
          },
        ];
        final result = derive(schema, const {});
        expect(result.state, CapabilityState.needsConfiguration);
        expect(result.reason, contains('max_rows'));
      });

      test('secrets are never judged by declared constraints', () {
        final schema = <dynamic>[
          <String, dynamic>{
            'name': 'token',
            'type': 'password',
            'min_length': 100,
            'pattern': '^never-checked',
          },
        ];
        expect(derive(schema, const {'token': 'short'}).state,
            CapabilityState.enabled,
            reason: 'secret values are write-only and never returned');
      });

      test('a malformed pattern is ignored rather than breaking the load', () {
        final schema = <dynamic>[
          <String, dynamic>{
            'name': 'endpoint',
            'type': 'string',
            'pattern': '[',
          },
        ];
        expect(derive(schema, const {'endpoint': 'anything'}).state,
            CapabilityState.enabled);
      });
    });
  });
}
