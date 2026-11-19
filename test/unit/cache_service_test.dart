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
}
