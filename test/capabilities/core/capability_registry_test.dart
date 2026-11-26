import 'dart:async';
import 'dart:convert';

import 'package:cognithor_frontend/capabilities/capability_registry.dart';
import 'package:cognithor_frontend/capabilities/models/capability_state.dart';
import 'package:cognithor_frontend/services/api_service/capability_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Synthetic source: no socket is opened, and call counts make cache behaviour
/// directly assertable.
class FakeSource implements CapabilitySource {
  List<AppRecord> catalog;
  List<AgentAppRecord> installs;
  int catalogCalls = 0;
  int installCalls = 0;
  String? lastAgentId;

  FakeSource({required this.catalog, required this.installs});

  @override
  Future<List<AppRecord>> loadCatalog() async {
    catalogCalls++;
    return catalog;
  }

  @override
  Future<List<AgentAppRecord>> loadInstallations(String agentId) async {
    installCalls++;
    lastAgentId = agentId;
    return installs;
  }
}

AppRecord catalogApp(
  String id, {
  List<dynamic> configSchema = const [],
  bool isAvailable = true,
}) =>
    AppRecord(
      appId: id,
      name: 'App $id',
      isAvailable: isAvailable,
      manifest: jsonEncode(<String, dynamic>{
        'app_id': id,
        'name': 'App $id',
        'config_schema': configSchema,
      }),
    );

AgentAppRecord installation(
  String appId, {
  required bool enabled,
  Map<String, dynamic> config = const {},
  String agentId = 'agent-1',
}) =>
    AgentAppRecord(
      agentId: agentId,
      appId: appId,
      isEnabled: enabled,
      config: jsonEncode(config),
    );

/// A source whose responses are held open so two callers can ask for a snapshot
/// before the first load has finished. Call counts make duplicate loads visible.
class GatedSource implements CapabilitySource {
  Completer<List<AppRecord>> catalog = Completer<List<AppRecord>>();
  Completer<List<AgentAppRecord>> installs = Completer<List<AgentAppRecord>>();
  int catalogCalls = 0;
  int installsCalls = 0;

  @override
  Future<List<AppRecord>> loadCatalog() {
    catalogCalls++;
    return catalog.future;
  }

  @override
  Future<List<AgentAppRecord>> loadInstallations(String agentId) {
    installsCalls++;
    return installs.future;
  }
}

void main() {
  group('CapabilityRegistry state derivation', () {
    test('derives all documented states from catalog + installations', () async {
      final source = FakeSource(
        catalog: [
          catalogApp('free_app'),
          catalogApp('disabled_app'),
          catalogApp('live_app'),
          catalogApp(
            'gated_app',
            configSchema: [
              <String, dynamic>{
                'name': 'workspace',
                'type': 'string',
                'required': true,
              },
            ],
          ),
          catalogApp('gone_app', isAvailable: false),
        ],
        installs: [
          installation('disabled_app', enabled: false),
          installation('live_app', enabled: true),
          installation('gated_app', enabled: true),
          installation('gone_app', enabled: true),
        ],
      );
      final registry = CapabilityRegistry(source);

      final snapshot = await registry.load('agent-1');

      expect(snapshot.agentId, 'agent-1');
      expect(snapshot.find('free_app')?.state, CapabilityState.available);
      expect(snapshot.find('disabled_app')?.state,
          CapabilityState.installedDisabled);
      expect(snapshot.find('gated_app')?.state,
          CapabilityState.needsConfiguration);
      expect(snapshot.find('live_app')?.state, CapabilityState.enabled);
      expect(snapshot.find('gone_app')?.state, CapabilityState.unavailable);

      for (final entry in snapshot.entries) {
        expect(entry.reason, isNotEmpty,
            reason: 'every state must explain why it applies');
      }
      expect(
        snapshot.entries.map((e) => e.descriptor.plugin.id).toList(),
        ['disabled_app', 'free_app', 'gated_app', 'gone_app', 'live_app'],
        reason: 'entry order is deterministic',
      );
    });

    test('an installed capability missing from the catalog is not silently lost',
        () async {
      final source = FakeSource(
        catalog: const [],
        installs: [
          installation('orphan', enabled: true, config: const {'k': 'v'}),
        ],
      );
      final snapshot = await CapabilityRegistry(source).load('agent-1');

      final entry = snapshot.find('orphan');
      expect(entry, isNotNull);
      expect(entry!.state, CapabilityState.unavailable);
      expect(entry.installation, isNotNull);
      expect(entry.installation!.appId, 'orphan');
      expect(entry.installation!.agentId, 'agent-1');
      expect(entry.installation!.isEnabled, isTrue);
      expect(entry.reason, contains('not present in the catalog'));
      expect(entry.reason, contains('cannot be inspected without the source'));
    });

    test('a stale app_id in an unvalidated manifest does not fork an installed '
        'capability into two entries', () async {
      final source = FakeSource(
        catalog: [
          AppRecord(
            appId: 'real_id',
            name: 'Real App',
            manifest: jsonEncode(<String, dynamic>{
              'app_id': 'stale_manifest_id',
              'name': 'Real App',
              'config_schema': const [],
            }),
          ),
        ],
        installs: [installation('real_id', enabled: true)],
      );
      final snapshot = await CapabilityRegistry(source).load('agent-1');

      expect(snapshot.entries, hasLength(1),
          reason: 'one catalog row and one installation produce one entry');
      expect(snapshot.find('real_id')?.state, CapabilityState.enabled);
      expect(snapshot.find('real_id')?.installation, isNotNull);
      expect(snapshot.find('stale_manifest_id'), isNull,
          reason: 'no phantom available capability from the stale manifest id');
    });

    test('a stored enum choice removed by a manifest update moves the '
        'capability to needs_configuration', () async {
      final source = FakeSource(
        catalog: [
          catalogApp('view_app', configSchema: [
            <String, dynamic>{
              'name': 'view_mode',
              'type': 'string',
              'enum': ['compact', 'full'],
            },
          ]),
        ],
        installs: [
          installation('view_app',
              enabled: true, config: const {'view_mode': 'legacy'}),
        ],
      );

      final entry = await CapabilityRegistry(source).load('agent-1');

      expect(entry.find('view_app')?.state, CapabilityState.needsConfiguration);
      expect(entry.find('view_app')?.reason, contains('view_mode'));
    });

    test('a stored value outside a declared bound is not published as enabled',
        () async {
      final source = FakeSource(
        catalog: [
          catalogApp('bounded_app', configSchema: [
            <String, dynamic>{
              'name': 'max_rows',
              'type': 'integer',
              'min': 1,
              'max': 50,
              'default': 20,
            },
          ]),
        ],
        installs: [
          installation('bounded_app',
              enabled: true, config: const {'max_rows': 500}),
        ],
      );

      final snapshot = await CapabilityRegistry(source).load('agent-1');

      expect(snapshot.find('bounded_app')?.state,
          CapabilityState.needsConfiguration);
      expect(snapshot.find('bounded_app')?.reason, contains('max_rows'));
    });

    test('a foreign agent_id row cannot leak another owner\'s installation',
        () async {
      // GET /agents/{id}/apps is scoped by the route, but the v1 backend does
      // not validate rows and echoes each one's agent_id. A row naming another
      // owner must not put that owner's config into this agent's world — owner
      // isolation is VISION principle #5 / acceptance #10.
      final source = FakeSource(
        catalog: [catalogApp('shared')],
        installs: [
          installation('shared',
              enabled: true,
              agentId: 'agent-1',
              config: const {'k': 'mine'}),
          // Same app id, different owner: the authoritative first row wins.
          installation('shared',
              enabled: true,
              agentId: 'agent-2',
              config: const {'api_key': 'other-owner-secret'}),
          // An install that exists only for another owner must not surface at
          // all (not even as an "unavailable" orphan).
          installation('foreign_only',
              enabled: true,
              agentId: 'agent-2',
              config: const {'password': 'foreign-plaintext'}),
        ],
      );

      final snapshot = await CapabilityRegistry(source).load('agent-1');

      expect(snapshot.find('shared')!.installation!.config, {'k': 'mine'});
      expect(snapshot.find('foreign_only'), isNull);
      for (final entry in snapshot.entries) {
        final install = entry.installation;
        if (install == null) continue;
        expect(install.config.values, isNot(contains('other-owner-secret')));
        expect(install.config.values, isNot(contains('foreign-plaintext')));
        final raw = install.rawConfigString ?? '';
        expect(raw, isNot(contains('other-owner-secret')));
        expect(raw, isNot(contains('foreign-plaintext')));
      }
    });

    test('a row without agent_id is kept when the route already scoped it',
        () async {
      // Some hosts omit the agent_id column even though the route scopes the
      // read. Treating an empty id as foreign would silently drop every
      // legitimate installation on those hosts.
      final source = FakeSource(
        catalog: [catalogApp('local')],
        installs: [installation('local', enabled: true, agentId: '')],
      );

      final snapshot = await CapabilityRegistry(source).load('agent-1');

      expect(snapshot.find('local')?.state, CapabilityState.enabled);
      expect(snapshot.find('local')?.installation?.agentId, '');
    });
  });

  group('CapabilityRegistry cache and revisions', () {
    test('concurrent getSnapshot callers share one authoritative load', () async {
      // The provider hands one registry to every UI area. When two areas ask
      // for the same agent before the first load has finished, both must join
      // the same in-flight load: otherwise the network doubles and the two
      // areas can observe different snapshots of one authoritative world.
      final source = GatedSource();
      final registry = CapabilityRegistry(source);

      final first = registry.getSnapshot('agent-1');
      final second = registry.getSnapshot('agent-1');

      expect(source.catalogCalls, 1,
          reason: 'a second consumer must not start a duplicate catalog load');
      expect(source.installsCalls, 1,
          reason: 'a second consumer must not start a duplicate installs load');

      source.catalog.complete([catalogApp('shared')]);
      source.installs.complete(const []);

      final a = await first;
      final b = await second;
      expect(a, same(b), reason: 'both consumers observe one snapshot instance');
      expect(registry.snapshot('agent-1'), same(a));
      expect(source.catalogCalls, 1);
    });

    test('a failed load does not poison later snapshot requests', () async {
      final source = GatedSource();
      final registry = CapabilityRegistry(source);

      final failed = registry.getSnapshot('agent-1');
      expect(source.catalogCalls, 1);
      source.catalog.completeError(StateError('offline'));
      await expectLater(failed, throwsStateError);

      // The in-flight marker must be cleared on error, so a retry can load
      // authoritative data instead of re-joining the failed future forever.
      source.catalog = Completer<List<AppRecord>>();
      source.installs = Completer<List<AgentAppRecord>>();
      final retry = registry.getSnapshot('agent-1');
      expect(source.catalogCalls, 2);
      source.catalog.complete([catalogApp('shared')]);
      source.installs.complete(const []);
      expect((await retry).find('shared'), isNotNull);
    });

    test('a cached snapshot is reused until invalidated', () async {
      final source = FakeSource(
        catalog: [catalogApp('only_app')],
        installs: const [],
      );
      final registry = CapabilityRegistry(source);

      final first = await registry.getSnapshot('agent-1');
      final second = await registry.getSnapshot('agent-1');

      expect(first, same(second));
      expect(source.catalogCalls, 1);
      expect(source.installCalls, 1);
      expect(registry.isCached('agent-1'), isTrue);
      expect(registry.cachedAgentIds, {'agent-1'});

      registry.invalidate('agent-1');
      expect(registry.isCached('agent-1'), isFalse);

      final third = await registry.getSnapshot('agent-1');
      expect(first, isNot(same(third)));
      expect(source.catalogCalls, 2);
    });

    test('an unchanged refetch keeps the cached snapshot identity', () async {
      final source = FakeSource(
        catalog: [catalogApp('only_app')],
        installs: const [],
      );
      final registry = CapabilityRegistry(source);

      final first = await registry.load('agent-1');
      final second = await registry.load('agent-1');

      expect(source.catalogCalls, 2, reason: 'backend stays authoritative');
      expect(first, same(second), reason: 'the revision did not change');
    });

    test('authoritative changes produce a new revision and snapshot', () async {
      final source = FakeSource(
        catalog: [catalogApp('first_app')],
        installs: const [],
      );
      final registry = CapabilityRegistry(source);

      final before = await registry.load('agent-1');
      source.catalog = [catalogApp('first_app'), catalogApp('second_app')];
      final after = await registry.load('agent-1');

      expect(after.revision.descriptorFingerprint,
          isNot(before.revision.descriptorFingerprint));
      expect(before, isNot(same(after)));
      expect(after.entries, hasLength(before.entries.length + 1));
      expect(registry.snapshot('agent-1'), same(after));
    });

    test('an enabled flag change is reflected in the revision', () async {
      final source = FakeSource(
        catalog: [catalogApp('toggle_app')],
        installs: [installation('toggle_app', enabled: false)],
      );
      final registry = CapabilityRegistry(source);

      final before = await registry.load('agent-1');
      source.installs = [installation('toggle_app', enabled: true)];
      final after = await registry.load('agent-1');

      expect(before.find('toggle_app')?.state,
          CapabilityState.installedDisabled);
      expect(after.find('toggle_app')?.state, CapabilityState.enabled);
      expect(after.revision.descriptorFingerprint,
          isNot(before.revision.descriptorFingerprint));
    });

    test('an authoritative top-level change is reflected even when the manifest '
        'column is unchanged', () async {
      // The adapter fills identity/availability from AppRecord when the v1
      // manifest omits them. The revision must therefore hash those fields too:
      // a global disable (is_available) is backend state, not a local detail.
      final source = FakeSource(
        catalog: [catalogApp('toggle_app')],
        installs: const [],
      );
      final registry = CapabilityRegistry(source);

      final before = await registry.load('agent-1');
      expect(before.find('toggle_app')?.state, CapabilityState.available);

      source.catalog = [catalogApp('toggle_app', isAvailable: false)];
      final after = await registry.load('agent-1');

      expect(after.find('toggle_app')?.state, CapabilityState.unavailable,
          reason: 'the cached snapshot must not hide a global disable');
      expect(after.revision.descriptorFingerprint,
          isNot(before.revision.descriptorFingerprint));
    });

    test('no revision integers are fabricated for a v1 backend', () async {
      final source = FakeSource(
        catalog: [catalogApp('only_app')],
        installs: [installation('only_app', enabled: true)],
      );
      final snapshot = await CapabilityRegistry(source).load('agent-1');

      expect(snapshot.revision.config, 0);
      expect(snapshot.revision.world, 0);
      expect(snapshot.revision.agentSettings, 0);
      expect(snapshot.find('only_app')!.installation!.configRevision, isNull);
    });

    test('secret values never reach entries but still invalidate the revision',
        () async {
      final source = FakeSource(
        catalog: [
          catalogApp('notify', configSchema: [
            <String, dynamic>{'name': 'api_key', 'type': 'password'},
          ]),
        ],
        installs: [
          installation('notify',
              enabled: true, config: const {'api_key': 'secret-one'}),
        ],
      );
      final registry = CapabilityRegistry(source);

      final before = await registry.load('agent-1');
      final beforeEntry = before.find('notify')!;
      expect(beforeEntry.installation!.config.containsKey('api_key'), isFalse);
      expect(beforeEntry.installation!.rawConfigString, isNull);
      expect(beforeEntry.installation!.setSecretKeys, {'api_key'});

      // The raw installation still drives the fingerprint, so an authoritative
      // secret change is not hidden by a redacted cached entry.
      source.installs = [
        installation('notify',
            enabled: true, config: const {'api_key': 'secret-two'}),
      ];
      final after = await registry.load('agent-1');

      expect(after.revision.descriptorFingerprint,
          isNot(before.revision.descriptorFingerprint));
      expect(after.find('notify')!.installation!.config.containsKey('api_key'),
          isFalse);
      expect(after.find('notify')!.installation!.setSecretKeys, {'api_key'});
    });

    test('a required secret that is not set needs configuration', () async {
      // VISION acceptance #15: an app must not be enabled with a missing
      // required setting. The v1 backend echoes config, so the redacted entry
      // has a truthful set/unset signal for declared secret keys — use it
      // instead of publishing an unusable capability into the agent's world.
      final source = FakeSource(
        catalog: [
          catalogApp('notify', configSchema: [
            <String, dynamic>{
              'name': 'api_key',
              'type': 'password',
              'required': true,
            },
          ]),
        ],
        installs: [installation('notify', enabled: true, config: const {})],
      );

      final snapshot = await CapabilityRegistry(source).load('agent-1');

      expect(snapshot.find('notify')?.state, CapabilityState.needsConfiguration);
      expect(snapshot.find('notify')?.reason, contains('api_key'));
    });

    test('a required secret that is set stays enabled and never leaks', () async {
      final source = FakeSource(
        catalog: [
          catalogApp('notify', configSchema: [
            <String, dynamic>{
              'name': 'api_key',
              'type': 'password',
              'required': true,
            },
          ]),
        ],
        installs: [
          installation('notify',
              enabled: true, config: const {'api_key': 'bearer-token'}),
        ],
      );

      final snapshot = await CapabilityRegistry(source).load('agent-1');
      final entry = snapshot.find('notify')!;

      expect(entry.state, CapabilityState.enabled);
      expect(entry.installation!.config.containsKey('api_key'), isFalse);
      expect(entry.installation!.setSecretKeys, {'api_key'});
    });

    test('a vanished source never publishes stored config or its raw JSON',
        () async {
      // The v1 backend echoes config verbatim. With no catalog row there is no
      // descriptor to tell which keys are secrets, so the entire config is
      // withheld from the published snapshot — not just a guessed key list.
      final source = FakeSource(
        catalog: const [],
        installs: [
          installation('vanished',
              enabled: true, config: const {'password': 'plaintext'}),
        ],
      );
      final registry = CapabilityRegistry(source);

      final before = await registry.load('agent-1');
      final entry = before.find('vanished')!;
      expect(entry.state, CapabilityState.unavailable);
      expect(entry.installation!.config, isEmpty);
      expect(entry.installation!.rawConfigString, isNull);
      expect(entry.installation!.setSecretKeys, isEmpty);
      expect(entry.installation!.isEnabled, isTrue,
          reason: 'the installation itself is still visible in the world');

      // The withheld view must not hide an authoritative config change from
      // change detection: only the published entry is restricted.
      source.installs = [
        installation('vanished',
            enabled: true, config: const {'password': 'changed'}),
      ];
      final after = await registry.load('agent-1');
      expect(after.revision.descriptorFingerprint,
          isNot(before.revision.descriptorFingerprint));
      expect(after.find('vanished')!.installation!.config, isEmpty);
    });

    test('an unreadable manifest never publishes its raw config, which may '
        'carry plaintext credentials', () async {
      // The v1 backend echoes AgentAppRecord.config verbatim. Secret redaction
      // identifies keys from the descriptor's installation fields; when a
      // manifest is malformed or absent the adapter rebuilt the descriptor
      // from AppRecord columns alone, so there is no way to tell a credential
      // from an ordinary setting. Publishing the config then would leak a
      // secret the host cannot even name, so the whole config is withheld —
      // exactly as for a vanished catalog source. A readable manifest that
      // simply declares no fields still keeps its config.
      final source = FakeSource(
        catalog: [
          AppRecord(
            appId: 'unreadable',
            name: 'Unreadable manifest',
            manifest: '{not json',
            isAvailable: true,
          ),
        ],
        installs: [
          installation('unreadable',
              enabled: true, config: const {'password': 'plaintext'}),
        ],
      );
      final registry = CapabilityRegistry(source);

      final before = await registry.load('agent-1');
      final entry = before.find('unreadable')!;
      expect(entry.installation!.config, isEmpty);
      expect(entry.installation!.rawConfigString, isNull);
      expect(entry.installation!.setSecretKeys, isEmpty);
      expect(entry.installation!.isEnabled, isTrue);
      expect(entry.reason, contains('withheld'));

      // Withholding the published view must not hide an authoritative config
      // change from change detection.
      source.installs = [
        installation('unreadable',
            enabled: true, config: const {'password': 'changed'}),
      ];
      final after = await registry.load('agent-1');
      expect(after.revision.descriptorFingerprint,
          isNot(before.revision.descriptorFingerprint));
      expect(after.find('unreadable')!.installation!.config, isEmpty);
    });

    test('an empty backend yields an empty snapshot', () async {
      final source = FakeSource(
        catalog: const [],
        installs: const [],
      );
      final snapshot = await CapabilityRegistry(source).load('agent-1');

      expect(snapshot.entries, isEmpty);
      expect(snapshot.revision.descriptorFingerprint, '');
    });
  });

  group('CapabilityRegistry accessors', () {
    test('entry and entriesOfState read only the cached snapshot', () async {
      final source = FakeSource(
        catalog: [catalogApp('a'), catalogApp('b')],
        installs: [installation('a', enabled: false)],
      );
      final registry = CapabilityRegistry(source);
      await registry.load('agent-1');

      expect(registry.entry('agent-1', 'a')?.state,
          CapabilityState.installedDisabled);
      expect(registry.entry('agent-1', 'missing'), isNull);
      expect(registry.entry('other-agent', 'a'), isNull);
      expect(
        registry
            .entriesOfState('agent-1', CapabilityState.available)
            .map((e) => e.descriptor.plugin.id)
            .toList(),
        ['b'],
      );
    });

    test('the exact agent id is passed through to the source', () async {
      final source = FakeSource(
        catalog: const [],
        installs: const [],
      );
      await CapabilityRegistry(source).load('agent with spaces ? &');

      expect(source.lastAgentId, 'agent with spaces ? &');
    });
  });
}
