import 'dart:convert';

import 'package:cognithor_frontend/capabilities/capability_registry.dart';
import 'package:cognithor_frontend/services/api_service/capability_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Minimal source so the provider tests never open a socket.
class CountingSource implements CapabilitySource {
  final String tag;
  int loads = 0;

  CountingSource(this.tag);

  @override
  Future<List<AppRecord>> loadCatalog() async {
    loads++;
    return [
      AppRecord(
        appId: 'shared_app_$tag',
        name: 'Shared App',
        manifest: jsonEncode(<String, dynamic>{
          'app_id': 'shared_app_$tag',
          'name': 'Shared App',
          'config_schema': const [],
        }),
      ),
    ];
  }

  @override
  Future<List<AgentAppRecord>> loadInstallations(String agentId) async =>
      const [];
}

void main() {
  tearDown(() => CapabilityRegistryProvider.instance.clear());

  group('CapabilityRegistryProvider', () {
    test('refuses to invent a source before configure', () {
      final provider = CapabilityRegistryProvider.instance;

      expect(provider.isConfigured, isFalse);
      expect(() => provider.registry, throwsStateError);
    });

    test('hands out one shared registry that loads through the source once',
        () async {
      final provider = CapabilityRegistryProvider.instance;
      final source = CountingSource('a');
      provider.configure(source);

      expect(provider.isConfigured, isTrue);
      final registry = provider.registry;
      expect(provider.registry, same(registry),
          reason: 'all UI areas must observe one capability view');

      final first = await provider.registry.getSnapshot('agent-1');
      final second = await registry.getSnapshot('agent-1');
      expect(second, same(first));
      expect(source.loads, 1);
      expect(provider.isCached('agent-1'), isTrue);
    });

    test('reconfiguring rotates the source and drops the previous cache',
        () async {
      final provider = CapabilityRegistryProvider.instance;
      final firstSource = CountingSource('a');
      provider.configure(firstSource);
      final oldRegistry = provider.registry;
      final before = await oldRegistry.getSnapshot('agent-1');

      final secondSource = CountingSource('b');
      provider.configure(secondSource);

      expect(provider.isCached('agent-1'), isFalse,
          reason: 'a session/owner change must not reuse a stale snapshot');
      expect(provider.registry, isNot(same(oldRegistry)),
          reason: 'the old registry instance must be replaced');

      final after = await provider.registry.getSnapshot('agent-1');
      expect(firstSource.loads, 1);
      expect(secondSource.loads, 1);
      expect(after.find('shared_app_a'), isNull);
      expect(after.find('shared_app_b'), isNotNull);
      expect(after, isNot(same(before)));
    });

    test('invalidateAll drops snapshots but keeps the configured registry',
        () async {
      final provider = CapabilityRegistryProvider.instance;
      final source = CountingSource('a');
      provider.configure(source);
      final registry = provider.registry;
      await registry.getSnapshot('agent-1');

      provider.invalidateAll();

      expect(provider.isCached('agent-1'), isFalse);
      expect(provider.registry, same(registry));
      expect(provider.isConfigured, isTrue);

      await provider.registry.getSnapshot('agent-1');
      expect(source.loads, 2);
    });

    test('clear forgets the source and every cached snapshot', () async {
      final provider = CapabilityRegistryProvider.instance;
      final source = CountingSource('a');
      provider.configure(source);
      await provider.registry.getSnapshot('agent-1');

      provider.clear();

      expect(provider.isConfigured, isFalse);
      expect(provider.isCached('agent-1'), isFalse);
      expect(() => provider.registry, throwsStateError);
      expect(source.loads, 1, reason: 'clearing must not perform network I/O');
    });
  });
}
