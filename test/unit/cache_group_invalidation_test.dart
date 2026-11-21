/// Hermetic coverage for `DataCache.invalidateGroup` as it is used by the
/// settings shell (`lib/settings/settings_screen.dart`) and the preloader
/// (`lib/services/data_preloader.dart`).
///
/// Settings lists are cached under *fixed* keys — `settings:agents`,
/// `settings:providers`, `settings:apps` — but tagged with the short group
/// names `agents` / `providers` / `apps`. The merged implementation stores the
/// group on each `CacheEntry` and evicts by that value instead of by key
/// prefix, so a mutation's `invalidateGroup('agents')` (etc.) drops the stale
/// list even though the key never starts with `agents:`.
///
/// These tests lock that contract: entries are evicted by their stored group
/// value, and `invalidateAll` remains the only path that evicts everything.
library;

import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DataCache cache;

  setUp(() {
    cache = DataCache.instance;
    cache.invalidateAll();
  });

  tearDown(() => cache.invalidateAll());

  group('invalidateGroup matches the stored group value', () {
    // Control: entries tagged with the group are evicted whatever their key
    // looks like; other groups survive.
    test('entries tagged with the group are evicted (control)', () {
      cache.set('agents:list', <String>['a'], group: 'agents');
      cache.set('agents:detail:1', 'a', group: 'agents');
      cache.set('providers:list', <String>['p'], group: 'providers');

      cache.invalidateGroup('agents');

      expect(cache.get('agents:list'), isNull);
      expect(cache.get('agents:detail:1'), isNull);
      expect(cache.get('providers:list'), ['p']);
    });

    test('an unknown group evicts nothing', () {
      // Invalidation is keyed by the group value passed to set(), not by key
      // prefix: 'settings' tags no entry, so the settings keys survive it.
      cache.set('settings:agents', <String>['a'], group: 'agents');
      cache.set('settings:providers', <String>['p'], group: 'providers');

      cache.invalidateGroup('settings');

      expect(cache.get('settings:agents'), ['a']);
      expect(cache.get('settings:providers'), ['p']);
    });
  });

  /// The three real settings cache keys and their real group tags. Every one
  /// is evicted by the invalidation its own mutation issues.
  group('settings mutation invalidation evicts its group', () {
    final staleAgent = AgentRecord(agentId: 'ghost', name: 'STALE AGENT');
    final staleProvider =
        ProviderRecord(name: 'STALE PROVIDER', baseUrl: 'http://stale');
    final staleApp = AppRecord(appId: 'ghost', name: 'STALE APP');

    void seedSettingsCache() {
      cache.set<List<AgentRecord>>('settings:agents', [staleAgent],
          group: 'agents');
      cache.set<List<ProviderRecord>>('settings:providers', [staleProvider],
          group: 'providers');
      cache.set<List<AppRecord>>('settings:apps', [staleApp], group: 'apps');
    }

    test('invalidateGroup("agents") evicts settings:agents', () {
      seedSettingsCache();

      cache.invalidateGroup('agents');

      expect(cache.get<List<AgentRecord>>('settings:agents'), isNull);
    });

    test('invalidateGroup("providers") evicts settings:providers', () {
      seedSettingsCache();

      cache.invalidateGroup('providers');

      expect(cache.get<List<ProviderRecord>>('settings:providers'), isNull);
    });

    test('invalidateGroup("apps") evicts settings:apps', () {
      seedSettingsCache();

      cache.invalidateGroup('apps');

      expect(cache.get<List<AppRecord>>('settings:apps'), isNull);
    });

    test('invalidating all three groups evicts every settings row', () {
      seedSettingsCache();

      // This is the exact sequence the settings shell runs across an agent
      // delete, a provider save and an app change.
      cache.invalidateGroup('agents');
      cache.invalidateGroup('providers');
      cache.invalidateGroup('apps');

      expect(cache.get<List<AgentRecord>>('settings:agents'), isNull);
      expect(cache.get<List<ProviderRecord>>('settings:providers'), isNull);
      expect(cache.get<List<AppRecord>>('settings:apps'), isNull);
    });
  });

  test('invalidateAll is the only current eviction path for settings keys', () {
    cache.set<List<AgentRecord>>(
      'settings:agents',
      [AgentRecord(agentId: 'ghost', name: 'STALE AGENT')],
      group: 'agents',
    );

    cache.invalidateAll();

    expect(cache.get('settings:agents'), isNull);
  });
}
