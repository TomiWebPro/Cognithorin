/// Hermetic tripwires for `DataCache.invalidateGroup` as it is actually used by
/// the settings shell (`lib/settings/settings_screen.dart`) and the preloader
/// (`lib/services/data_preloader.dart`).
///
/// Settings lists are cached under *fixed* keys — `settings:agents`,
/// `settings:providers`, `settings:apps` — but tagged with the short group
/// names `agents` / `providers` / `apps`. After a mutation the shell calls
/// `invalidateGroup('agents')` (etc.) expecting the stale list to be dropped.
/// In this branch `invalidateGroup` evicts by the literal key prefix
/// `'$group:'`, which the `settings:*` keys do not have, so those mutations
/// leave the stale rows cached for the rest of the TTL. A freshly mounted
/// `SettingsScreen` hydrates them in `_tryLoadFromCache` before its own fetch
/// resolves.
///
/// A fix exists on the sibling `build/fe-api` branch (commit b9522e7, "fix
/// DataCache group invalidation for endpoint data", already merged into
/// `build/frontend`) which stores the group on each `CacheEntry` and evicts by
/// that value instead of by key prefix. It is awaiting merge into this branch.
/// These tests lock the CURRENT contract; once the fix lands, invert the
/// "survives" expectations to "is evicted". See UX-REVIEW.md entry
/// "Group invalidation misses settings cache keys".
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

  group('invalidateGroup matches the literal key prefix', () {
    // Control: keys literally prefixed with '<group>:' are evicted.
    test('keys that start with the group prefix are evicted (control)', () {
      cache.set('agents:list', <String>['a'], group: 'agents');
      cache.set('agents:detail:1', 'a', group: 'agents');
      cache.set('providers:list', <String>['p'], group: 'providers');

      cache.invalidateGroup('agents');

      expect(cache.get('agents:list'), isNull);
      expect(cache.get('agents:detail:1'), isNull);
      expect(cache.get('providers:list'), ['p']);
    });

    test('the group argument is a prefix, so "settings" evicts settings keys',
        () {
      // This is the only prefix that reaches the settings cache keys today.
      // It documents that invalidation is keyed by the *argument string*, not
      // by the group value passed to set() — the callers pass 'agents' etc.,
      // which is why their invalidation is a no-op (tripwires below).
      cache.set('settings:agents', <String>['a'], group: 'agents');
      cache.set('settings:providers', <String>['p'], group: 'providers');

      cache.invalidateGroup('settings');

      expect(cache.get('settings:agents'), isNull);
      expect(cache.get('settings:providers'), isNull);
    });
  });

  /// The three real settings cache keys and their real group tags. Every one
  /// survives the invalidation its own mutation issues — this is the bug the
  /// fe-api fix corrects.
  group('settings mutation invalidation is a no-op (tripwire)', () {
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

    test('invalidateGroup("agents") leaves settings:agents cached', () {
      seedSettingsCache();

      cache.invalidateGroup('agents');

      expect(cache.get<List<AgentRecord>>('settings:agents'), [staleAgent]);
    });

    test('invalidateGroup("providers") leaves settings:providers cached', () {
      seedSettingsCache();

      cache.invalidateGroup('providers');

      expect(cache.get<List<ProviderRecord>>('settings:providers'),
          [staleProvider]);
    });

    test('invalidateGroup("apps") leaves settings:apps cached', () {
      seedSettingsCache();

      cache.invalidateGroup('apps');

      expect(cache.get<List<AppRecord>>('settings:apps'), [staleApp]);
    });

    test('invalidating all three groups still leaves every settings row', () {
      seedSettingsCache();

      // This is the exact sequence the settings shell runs across an agent
      // delete, a provider save and an app change.
      cache.invalidateGroup('agents');
      cache.invalidateGroup('providers');
      cache.invalidateGroup('apps');

      expect(cache.get<List<AgentRecord>>('settings:agents'), [staleAgent]);
      expect(cache.get<List<ProviderRecord>>('settings:providers'),
          [staleProvider]);
      expect(cache.get<List<AppRecord>>('settings:apps'), [staleApp]);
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
