import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/auth_service.dart';
import 'package:cognithor_frontend/services/api_service/runtime_service.dart';
import 'package:cognithor_frontend/services/api_service/stats_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
  });

  Uri lastUrl() => fake.requests.single.url;

  group('StatsService URL building', () {
    late StatsService service;
    setUp(() => service = StatsService(client));

    test('getTokenUsage joins periods and includes agent_id', () async {
      fake.jsonGet('/stats/tokens', {});

      await withFakeHttp(
        fake,
        () => service.getTokenUsage(periods: ['day', 'week'], agentId: 'a1'),
      );

      expect(lastUrl().path, '/stats/tokens');
      expect(lastUrl().queryParameters, {
        'periods': 'day,week',
        'agent_id': 'a1',
      });
    });

    test('getTokenUsage omits query params when none are supplied', () async {
      fake.jsonGet('/stats/tokens', {});

      await withFakeHttp(fake, () => service.getTokenUsage());

      expect(lastUrl().queryParameters, isEmpty);
    });

    test('getTokenUsageByAgent sends periods but no agent_id', () async {
      fake.jsonGet('/stats/tokens/by-agent', {});

      await withFakeHttp(
        fake,
        () => service.getTokenUsageByAgent(periods: ['month']),
      );

      expect(lastUrl().path, '/stats/tokens/by-agent');
      expect(lastUrl().queryParameters, {'periods': 'month'});
    });

    test('getTiming and getTimingByAgent hit their own endpoints', () async {
      fake.jsonGet('/stats/timing', {});
      fake.jsonGet('/stats/timing/by-agent', {});

      await withFakeHttp(
        fake,
        () async {
          await service.getTiming(periods: ['day'], agentId: 'a2');
          await service.getTimingByAgent();
        },
      );

      expect(fake.requests[0].url.path, '/stats/timing');
      expect(fake.requests[0].url.queryParameters, {
        'periods': 'day',
        'agent_id': 'a2',
      });
      expect(fake.requests[1].url.path, '/stats/timing/by-agent');
      expect(fake.requests[1].url.queryParameters, isEmpty);
    });

    test('getTimingByAgent joins supplied periods with commas', () async {
      fake.jsonGet('/stats/timing/by-agent', {});

      await withFakeHttp(
        fake,
        () => service.getTimingByAgent(periods: ['1h', '24h', '7d']),
      );

      expect(lastUrl().path, '/stats/timing/by-agent');
      expect(lastUrl().queryParameters, {'periods': '1h,24h,7d'});
    });

    test('an empty periods list is treated like no filter on by-agent calls',
        () async {
      fake.jsonGet('/stats/tokens/by-agent', {});
      fake.jsonGet('/stats/timing/by-agent', {});

      await withFakeHttp(fake, () async {
        await service.getTokenUsageByAgent(periods: const []);
        await service.getTimingByAgent(periods: const []);
      });

      // The backend defaults to all six periods when `periods` is absent, so
      // an empty list must not send an empty (or comma-only) filter.
      expect(fake.requests[0].url.queryParameters, isEmpty);
      expect(fake.requests[1].url.queryParameters, isEmpty);
    });

    /// The four `get*` filters are independent, but only the "both" and
    /// "neither" corners of the cross-product were asserted. These cases lock
    /// the mixed corners so a regression cannot leak an empty periods filter
    /// into a per-agent query (or drop agent_id when periods are absent).
    test('getTokenUsage with only agent_id omits the periods filter', () async {
      fake.jsonGet('/stats/tokens', {});

      await withFakeHttp(fake, () => service.getTokenUsage(agentId: 'a9'));

      expect(lastUrl().path, '/stats/tokens');
      expect(lastUrl().queryParameters, {'agent_id': 'a9'});
    });

    test('getTiming with only agent_id omits the periods filter', () async {
      fake.jsonGet('/stats/timing', {});

      await withFakeHttp(fake, () => service.getTiming(agentId: 'a3'));

      expect(lastUrl().path, '/stats/timing');
      expect(lastUrl().queryParameters, {'agent_id': 'a3'});
    });

    test('getTiming with an empty periods list and no agent sends no filter',
        () async {
      fake.jsonGet('/stats/timing', {});

      await withFakeHttp(fake, () => service.getTiming(periods: const []));

      expect(lastUrl().path, '/stats/timing');
      expect(lastUrl().queryParameters, isEmpty);
    });
  });

  group('AuthService login/logout', () {
    late AuthService service;
    setUp(() => service = AuthService(client));

    test('a token response authenticates the client', () async {
      fake.jsonPost('/token', {'access_token': 'jwt-ok'});

      final result = await withFakeHttp(
        fake,
        () => service.login('admin', 'pw'),
      );

      expect(result, isTrue);
      expect(client.token, 'jwt-ok');
      expect(service.isLoggedIn, isTrue);
    });

    test('a response without a token fails without authenticating', () async {
      fake.jsonPost('/token', {'access_token': null});

      final result = await withFakeHttp(
        fake,
        () => service.login('admin', 'bad'),
      );

      expect(result, isFalse);
      expect(client.token, isNull);
      expect(service.isLoggedIn, isFalse);
    });

    test('an ApiException is swallowed and reported as failure', () async {
      fake.jsonPost('/token', {'detail': 'Bad credentials'}, statusCode: 401);

      final result = await withFakeHttp(
        fake,
        () => service.login('admin', 'bad'),
      );

      expect(result, isFalse);
      expect(client.token, isNull);
    });

    test('login sends credentials as plain JSON (no token yet)', () async {
      fake.jsonPost('/token', {'access_token': 'jwt-ok'});

      await withFakeHttp(fake, () => service.login('admin', 'pw'));

      final request = fake.requests.single;
      expect(request.headers.containsKey('Authorization'), isFalse);
      expect(request, isA<http.Request>());
    });

    test('logout clears the token and isLoggedIn reflects it', () async {
      fake.jsonPost('/token', {'access_token': 'jwt-ok'});
      await withFakeHttp(fake, () => service.login('admin', 'pw'));
      expect(service.isLoggedIn, isTrue);

      service.logout();

      expect(client.token, isNull);
      expect(service.isLoggedIn, isFalse);
    });

    test('getUserInfo returns data or null on an API error', () async {
      fake.jsonGet('/users/me', {'username': 'admin'});
      final info = await withFakeHttp(fake, () => service.getUserInfo());
      expect(info, {'username': 'admin'});

      fake.jsonGet('/users/me', {'detail': 'no'}, statusCode: 500);
      final failed = await withFakeHttp(fake, () => service.getUserInfo());
      expect(failed, isNull);
    });
  });

  group('RuntimeService paths and parsing', () {
    late RuntimeService service;
    setUp(() => service = RuntimeService(client));

    test('getAllRuntimes parses a list into AgentRuntime objects', () async {
      fake.jsonGet('/agents/runtime', [
        {
          'agent': {'agent_id': 'a1', 'name': 'Alpha', 'context_window': 8192},
          'notes_count': 3,
          'enabled_apps_count': 2,
        },
      ]);
      // The service backfills alarms from the owner-scoped alarms endpoint.
      fake.jsonGet('/agents/a1/alarms', {'agent_id': 'a1', 'alarms': []});

      final runtimes = await withFakeHttp(fake, () => service.getAllRuntimes());

      final runtimeReq = fake.requests
          .firstWhere((r) => r.url.path == '/agents/runtime');
      expect(runtimeReq.url.path, '/agents/runtime');
      expect(runtimes, hasLength(1));
      expect(runtimes.single.agent.agentId, 'a1');
      expect(runtimes.single.agent.contextWindow, 8192);
      expect(runtimes.single.notesCount, 3);
      expect(runtimes.single.enabledAppsCount, 2);
    });

    test('getAgentRuntime uses the per-agent path', () async {
      fake.jsonGet('/agents/a7/runtime', {
        'agent': {'agent_id': 'a7', 'name': 'Seven'},
      });
      fake.jsonGet('/agents/a7/alarms', {'agent_id': 'a7', 'alarms': []});

      final runtime = await withFakeHttp(fake, () => service.getAgentRuntime('a7'));

      // Two requests go out: the runtime read and its alarms backfill.
      final runtimeReq = fake.requests
          .firstWhere((r) => r.url.path == '/agents/a7/runtime');
      expect(runtimeReq.url.path, '/agents/a7/runtime');
      expect(fake.wasCalled('GET', '/agents/a7/alarms'), isTrue);
      expect(runtime.agent.agentId, 'a7');
    });

    test('getAgentContext normalises missing context and last_updated', () async {
      fake.jsonGet('/agents/a1/context', {'context': 'hello'});

      final result =
          await withFakeHttp(fake, () => service.getAgentContext('a1'));

      expect(lastUrl().path, '/agents/a1/context');
      expect(result, {'context': 'hello', 'last_updated': isNull});
    });

    test('getAgentContext defaults an absent context and passes timestamps',
        () async {
      // An empty payload must not throw on the `as String? ?? ''` fallback.
      fake.jsonGet('/agents/a1/context', <String, dynamic>{});
      final empty =
          await withFakeHttp(fake, () => service.getAgentContext('a1'));
      expect(empty, {'context': '', 'last_updated': isNull});

      fake.jsonGet('/agents/a1/context', {
        'context': 'notes',
        'last_updated': '2026-11-19T00:00:00Z',
      });
      final full =
          await withFakeHttp(fake, () => service.getAgentContext('a1'));
      expect(full, {
        'context': 'notes',
        'last_updated': '2026-11-19T00:00:00Z',
      });
    });
  });
}
