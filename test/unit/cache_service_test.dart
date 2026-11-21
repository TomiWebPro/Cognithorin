import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DataCache cache;

  setUp(() {
    cache = DataCache.instance;
    cache.invalidateAll();
  });

  tearDown(() => cache.invalidateAll());

  group('DataCache basics', () {
    test('get returns null for a missing key', () {
      expect(cache.get<List<String>>('missing'), isNull);
    });

    test('set/get round-trips typed data', () {
      cache.set('k', <String>['a', 'b'], group: 'agents');

      expect(cache.get<List<String>>('k'), ['a', 'b']);
    });

    test('set with an unknown group still caches', () {
      cache.set('k', 42, group: 'unlisted-group');

      expect(cache.get<int>('k'), 42);
    });

    test('get with the wrong type throws a cast error', () {
      cache.set('k', 'a string');

      expect(() => cache.get<int>('k'), throwsA(anything));
    });
  });

  group('DataCache.getOrSet', () {
    test('calls the fetcher once and reuses the cached value', () {
      var fetchCount = 0;
      List<String> fetcher() {
        fetchCount++;
        return ['fresh'];
      }

      expect(cache.getOrSet('k', fetcher, group: 'agents'), ['fresh']);
      expect(cache.getOrSet('k', fetcher, group: 'agents'), ['fresh']);
      expect(fetchCount, 1);
    });

    test('a null fetch result is not treated as a cache hit', () {
      var fetchCount = 0;
      String? fetcher() {
        fetchCount++;
        return null;
      }

      cache.getOrSet<String?>('k', fetcher);
      cache.getOrSet<String?>('k', fetcher);

      expect(fetchCount, 2);
    });
  });

  group('DataCache invalidation', () {
    test('invalidate removes a single key', () {
      cache.set('a', 1);
      cache.set('b', 2);

      cache.invalidate('a');

      expect(cache.get<int>('a'), isNull);
      expect(cache.get<int>('b'), 2);
    });

    test('invalidateGroup only removes prefixed keys', () {
      cache.set('agents:list', ['x'], group: 'agents');
      cache.set('agents:detail:1', 'x', group: 'agents');
      cache.set('providers:list', ['y'], group: 'providers');

      cache.invalidateGroup('agents');

      expect(cache.get('agents:list'), isNull);
      expect(cache.get('agents:detail:1'), isNull);
      expect(cache.get('providers:list'), ['y']);
    });

    test('invalidateAll clears everything', () {
      cache.set('a', 1);
      cache.set('b', 2);

      cache.invalidateAll();

      expect(cache.get('a'), isNull);
      expect(cache.get('b'), isNull);
    });

    test('invalidate on a missing key is a no-op', () {
      expect(() => cache.invalidate('never-set'), returnsNormally);
      expect(() => cache.invalidateGroup('never-set'), returnsNormally);
    });
  });

  /// The invalidation methods exist so that a post-mutation reload actually
  /// reaches the backend again. The tests above only prove `get` is null right
  /// after invalidation; lock the downstream contract that the next
  /// `getOrSet` re-fetches and re-caches, otherwise a stale entry could survive
  /// a mutation unnoticed. These are pure in-memory tests with no clock or
  /// plugin dependency.
  group('DataCache invalidation drives getOrSet re-fetch', () {
    test('invalidate(key) forces the next getOrSet to fetch and re-cache', () {
      var fetchCount = 0;
      List<String> fetcher() {
        fetchCount++;
        return ['v$fetchCount'];
      }

      expect(cache.getOrSet('k', fetcher, group: 'agents'), ['v1']);
      cache.invalidate('k');
      expect(cache.getOrSet('k', fetcher, group: 'agents'), ['v2']);
      expect(fetchCount, 2);

      // The re-fetched value is cached again, so a third read is a hit.
      expect(cache.getOrSet('k', fetcher, group: 'agents'), ['v2']);
      expect(fetchCount, 2);
    });

    test('invalidateGroup re-fetches only keys in that group', () {
      var agentFetches = 0;
      var providerFetches = 0;
      List<String> agents() {
        agentFetches++;
        return ['a$agentFetches'];
      }

      List<String> providers() {
        providerFetches++;
        return ['p$providerFetches'];
      }

      cache.getOrSet('agents:list', agents, group: 'agents');
      cache.getOrSet('providers:list', providers, group: 'providers');

      cache.invalidateGroup('agents');

      expect(cache.getOrSet('agents:list', agents, group: 'agents'), ['a2']);
      expect(
        cache.getOrSet('providers:list', providers, group: 'providers'),
        ['p1'],
      );
      expect(agentFetches, 2);
      expect(providerFetches, 1);
    });

    test('invalidateAll forces every key to re-fetch', () {
      final fetched = <String, int>{};
      String fetcher(String key) {
        fetched[key] = (fetched[key] ?? 0) + 1;
        return '$key-${fetched[key]}';
      }

      expect(cache.getOrSet('a', () => fetcher('a')), 'a-1');
      expect(cache.getOrSet('b', () => fetcher('b')), 'b-1');

      cache.invalidateAll();

      expect(cache.getOrSet('a', () => fetcher('a')), 'a-2');
      expect(cache.getOrSet('b', () => fetcher('b')), 'b-2');
    });
  });

  /// The TTL store's only clock-free seam is [CacheEntry.isExpired]. Lock the
  /// predicate directly so a regression in the `DateTime.now().isAfter(...)`
  /// comparison cannot silently keep stale responses alive (or evict fresh
  /// ones). Times are placed a comfortable second away from "now" to avoid
  /// any scheduling race with the clock read inside `isExpired`.
  ///
  /// The sibling branch in `DataCache.get` (evict an expired entry with
  /// `_cache.remove(key)`) is deliberately not exercised here: `DataCache`
  /// reads `DateTime.now()` directly and exposes no injectable clock, and
  /// `fake_async` only overrides `package:clock`, so driving it would need a
  /// real >=10s wait. That is neither fast nor hermetic; the predicate tests
  /// above are the deterministic proxy for the eviction decision.
  group('CacheEntry expiry semantics', () {
    test('a future expiry is not expired', () {
      final entry = CacheEntry('fresh', DateTime.now().add(const Duration(seconds: 1)));

      expect(entry.data, 'fresh');
      expect(entry.isExpired, isFalse);
    });

    test('a past expiry is expired', () {
      final entry = CacheEntry('stale', DateTime.now().subtract(const Duration(seconds: 1)));

      expect(entry.isExpired, isTrue);
    });

    test('a value cached through DataCache is not prematurely evicted', () {
      // All configured group TTLs are >= 10s, so an entry set now must survive
      // repeated reads within the same test. This guards against a TTL accidentally
      // being configured as zero or negative, which would make cache-first
      // rendering useless.
      cache.set('agents:list', ['a'], group: 'agents');
      cache.set('runtimes:all', ['r'], group: 'runtimes');

      expect(cache.get<List<String>>('agents:list'), ['a']);
      expect(cache.get<List<String>>('runtimes:all'), ['r']);
      expect(cache.get<List<String>>('agents:list'), ['a']);
    });
  });
}
