/// Hermetic tripwires for the four *remaining* service-layer list readers that
/// apply a strict `e as Map<String, dynamic>` to independently-versioned
/// backend list payloads.
///
/// Commit `1c622fa` locked this exact cast contract for
/// `RuntimeService.getAllRuntimes` (and the `getAgentContext` scalar casts and
/// the lazy `SettingsService.getUsers` cast view) in
/// `service_response_cast_tripwires_test.dart`. The analogous casts in the
/// agent, app and provider services, however, still had no wrong-runtime-type
/// case at all — only their happy paths were asserted in `service_crud_test.dart`
/// and `authenticated_read_paths_test.dart`. A coercion pass (the `fe-api` work
/// on sibling branches) could therefore quietly change their failure contract
/// without touching a single expectation.
///
/// This branch (`build/fe-test`) still builds against those strict casts: a
/// scalar list element throws a [TypeError] in the service reader itself,
/// before the model factory ever runs. These tests pin that CURRENT contract so
/// a future coercion has to flip an explicit expectation in the same commit
/// that lands the code — exactly like the sibling tripwire batch. All traffic
/// is in-memory via [FakeHttp] inside [withFakeHttp]; no socket, plugin channel
/// or timer is touched.
library;

import 'package:cognithor_frontend/services/api_service/agent_service.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
  });

  Future<T> run<T>(Future<T> Function() body) => withFakeHttp(fake, body);

  group('AgentService.getAgents element cast', () {
    late AgentService service;
    setUp(() => service = AgentService(client));

    test('a non-map list element throws before the model factory runs',
        () async {
      // The service casts each row with `e as Map<String, dynamic>` in its
      // `.map(...).toList()`. A scalar row therefore fails in the service
      // reader itself, independently of AgentRecord.fromJson's own casts.
      fake.jsonGet('/agents', ['not-a-map']);

      await expectLater(
        run(() => service.getAgents()),
        throwsA(isA<TypeError>()),
      );
    });

    test('a bad element after a valid one still throws (eager toList)',
        () async {
      // Locks that the whole list is materialised inside the method: the cast
      // is not short-circuited by an early valid record.
      fake.jsonGet('/agents', [
        {'agent_id': 'a1', 'name': 'Alpha'},
        'not-a-map',
      ]);

      await expectLater(
        run(() => service.getAgents()),
        throwsA(isA<TypeError>()),
      );
    });

    test('contrast: map elements are parsed into agent records', () async {
      fake.jsonGet('/agents', [
        {'agent_id': 'a1', 'name': 'Alpha'},
        {'agent_id': 'a2', 'name': 'Beta'},
      ]);

      final agents = await run(() => service.getAgents());

      expect(fake.callCount('GET', '/agents'), 1);
      expect(agents, hasLength(2));
      expect(agents.map((a) => a.agentId), ['a1', 'a2']);
    });

    test('contrast: an empty list yields no records without throwing',
        () async {
      fake.jsonGet('/agents', <dynamic>[]);

      await expectLater(run(() => service.getAgents()), completion(isEmpty));
    });
  });

  group('AppService.getApps element cast (both paths)', () {
    late AppService service;
    setUp(() => service = AppService(client));

    test('a non-map element throws on the registered-apps path', () async {
      fake.jsonGet('/apps', ['not-a-map']);

      await expectLater(
        run(() => service.getApps()),
        throwsA(isA<TypeError>()),
      );
    });

    test('a non-map element throws on the all-apps path', () async {
      // `all: true` reads a different endpoint but goes through the very same
      // `e as Map` cast, which had no tripwire of its own.
      fake.jsonGet('/apps/all', ['not-a-map']);

      await expectLater(
        run(() => service.getApps(all: true)),
        throwsA(isA<TypeError>()),
      );
    });

    test('contrast: map elements are parsed into app records', () async {
      fake.jsonGet('/apps', [
        {'app_id': 'clock', 'name': 'Clock'},
      ]);

      final apps = await run(() => service.getApps());

      expect(fake.callCount('GET', '/apps'), 1);
      expect(apps.single.appId, 'clock');
    });
  });

  group('AppService.getAgentApps element cast (both paths)', () {
    late AppService service;
    setUp(() => service = AppService(client));

    test('a non-map element throws on the base path', () async {
      fake.jsonGet('/agents/a1/apps', ['not-a-map']);

      await expectLater(
        run(() => service.getAgentApps('a1')),
        throwsA(isA<TypeError>()),
      );
    });

    test('a non-map element throws on the enabled-only path', () async {
      fake.jsonGet('/agents/a1/apps/enabled', ['not-a-map']);

      await expectLater(
        run(() => service.getAgentApps('a1', enabledOnly: true)),
        throwsA(isA<TypeError>()),
      );
    });

    test('contrast: map elements are parsed into agent-app records', () async {
      fake.jsonGet('/agents/a1/apps', [
        {'agent_id': 'a1', 'app_id': 'notes', 'is_enabled': true},
      ]);

      final links = await run(() => service.getAgentApps('a1'));

      expect(fake.callCount('GET', '/agents/a1/apps'), 1);
      expect(links.single.appId, 'notes');
      expect(links.single.isEnabled, isTrue);
    });
  });

  group('ProviderService.getProviders element cast', () {
    late ProviderService service;
    setUp(() => service = ProviderService(client));

    test('a non-map list element throws before the model factory runs',
        () async {
      fake.jsonGet('/providers', ['not-a-map']);

      await expectLater(
        run(() => service.getProviders()),
        throwsA(isA<TypeError>()),
      );
    });

    test('contrast: map elements are parsed into provider records', () async {
      fake.jsonGet('/providers', [
        {'name': 'Acme', 'base_url': 'https://api.acme.test'},
      ]);

      final providers = await run(() => service.getProviders());

      expect(fake.callCount('GET', '/providers'), 1);
      expect(providers.single.name, 'Acme');
      expect(providers.single, isA<ProviderRecord>());
    });
  });
}
