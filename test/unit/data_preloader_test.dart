import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/services/data_preloader.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late DataCache cache;
  late DataPreloader preloader;

  setUp(() {
    cache = DataCache.instance;
    cache.invalidateAll();
    fake = FakeHttp();
    preloader = DataPreloader(ApiClient());
  });

  tearDown(() => cache.invalidateAll());

  Future<T> run<T>(Future<T> Function() body) => withFakeHttp(fake, body);

  group('DataPreloader.preloadSettingsData', () {
    test('caches providers, agents and apps under their own groups', () async {
      fake.jsonGet('/providers', [
        {'name': 'Acme', 'base_url': 'https://api.acme.test'},
      ]);
      fake.jsonGet('/agents', [
        {'agent_id': 'a1', 'name': 'Alpha'},
      ]);
      fake.jsonGet('/apps/all', [
        {'app_id': 'clock', 'name': 'Clock'},
      ]);

      await run(() => preloader.preloadSettingsData());

      final providers = cache.get<List<ProviderRecord>>('settings:providers');
      expect(providers, hasLength(1));
      expect(providers!.single.name, 'Acme');

      final agents = cache.get<List<AgentRecord>>('settings:agents');
      expect(agents, hasLength(1));
      expect(agents!.single.agentId, 'a1');

      final apps = cache.get<List<AppRecord>>('settings:apps');
      expect(apps, hasLength(1));
      expect(apps!.single.appId, 'clock');

      // getApps(all: true) hits /apps/all, never /apps.
      expect(fake.callCount('GET', '/providers'), 1);
      expect(fake.callCount('GET', '/agents'), 1);
      expect(fake.callCount('GET', '/apps/all'), 1);
      expect(fake.callCount('GET', '/apps'), 0);
    });

    test('a failing endpoint does not abort the other preloads', () async {
      fake.jsonGet('/providers', {'detail': 'boom'}, statusCode: 500);
      fake.jsonGet('/agents', [
        {'agent_id': 'a1', 'name': 'Alpha'},
      ]);
      fake.jsonGet('/apps/all', [
        {'app_id': 'clock', 'name': 'Clock'},
      ]);

      await expectLater(
        run(() => preloader.preloadSettingsData()),
        completes,
      );

      expect(cache.get('settings:providers'), isNull);
      expect(cache.get<List<AgentRecord>>('settings:agents'), hasLength(1));
      expect(cache.get<List<AppRecord>>('settings:apps'), hasLength(1));
    });

    test('all three failures are swallowed and leave the cache empty',
        () async {
      for (final path in ['/providers', '/agents', '/apps/all']) {
        fake.jsonGet(path, {'detail': 'boom'}, statusCode: 500);
      }

      await expectLater(
        run(() => preloader.preloadSettingsData()),
        completes,
      );

      expect(cache.get('settings:providers'), isNull);
      expect(cache.get('settings:agents'), isNull);
      expect(cache.get('settings:apps'), isNull);
    });
  });

  group('DataPreloader.preloadDashboardData', () {
    test('caches parsed runtimes under the runtimes group', () async {
      fake.jsonGet('/agents/runtime', [
        {
          'agent': {'agent_id': 'a1', 'name': 'Alpha'},
          'notes_count': 3,
        },
      ]);

      await run(() => preloader.preloadDashboardData());

      final runtimes =
          cache.get<List<AgentRuntime>>('dashboard:runtimes');
      expect(runtimes, hasLength(1));
      expect(runtimes!.single.agent.name, 'Alpha');
      expect(runtimes.single.notesCount, 3);
      expect(fake.callCount('GET', '/agents/runtime'), 1);
    });

    test('a runtime failure is swallowed and leaves no cached value',
        () async {
      fake.jsonGet('/agents/runtime', {'detail': 'boom'}, statusCode: 500);

      await expectLater(
        run(() => preloader.preloadDashboardData()),
        completes,
      );

      expect(cache.get('dashboard:runtimes'), isNull);
    });
  });
}
