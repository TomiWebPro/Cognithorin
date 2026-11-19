import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/agent_service.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/services/data_preloader.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// The service classes are unit-tested with a bare [ApiClient] (no token), so
/// every request there is plaintext. In production, though, every CRUD call
/// runs *after* login with a token installed — [ApiClient] then encrypts the
/// request body and decrypts the response before the service ever sees it.
///
/// That composition — service + authenticated client — had no test at all:
/// encryption was exercised only against raw client calls, and services only
/// against a plaintext client. These tests lock the real, combined contract:
/// services stay oblivious to encryption, send ciphertext on the wire, and
/// still receive correctly parsed records. All HTTP stays in-memory via
/// [FakeHttp], so the batch is hermetic and fast.
void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
    client.setToken('service.roundtrip.jwt');
  });

  /// Build the `{"iv": ..., "data": ...}` map a backend returns for an
  /// authenticated endpoint, encrypting [value] with the client's derived key.
  Map<String, String> encrypted(Object value) => EncryptionService.encrypt(
        jsonEncode(value),
        client.derivedKey!,
      );

  http.Request requestAt(int index) => fake.requests[index] as http.Request;

  /// Decrypt a recorded encrypted request body back to its plaintext map.
  Map<String, dynamic> plaintextBodyAt(int index) =>
      jsonDecode(EncryptionService.decrypt(
        jsonDecode(requestAt(index).body) as Map<String, dynamic>,
        client.derivedKey!,
      )) as Map<String, dynamic>;

  Map<String, dynamic> agentJson({
    String id = 'a1',
    String name = 'Alpha',
    String status = 'active',
  }) =>
      {
        'id': 1,
        'agent_id': id,
        'name': name,
        'context_window': 8192,
        'status': status,
      };

  group('service writes are encrypted on the wire', () {
    test('AgentService.updateAgent encrypts the PUT body and decrypts the '
        'returned record', () async {
      fake.jsonPut(
        '/agents/a1',
        encrypted(agentJson(name: 'Renamed', status: 'paused')),
      );
      final service = AgentService(client);

      final agent = await withFakeHttp(
        fake,
        () => service.updateAgent('a1', {
          'name': 'Renamed',
          'status': 'paused',
        }),
      );

      final sent = requestAt(0);
      expect(sent.method, 'PUT');
      expect(sent.url.path, '/agents/a1');
      expect(sent.headers['Authorization'], 'Bearer service.roundtrip.jwt');
      // The wire carries only iv/data — the plaintext field names never leak.
      final wire = jsonDecode(sent.body) as Map<String, dynamic>;
      expect(wire.keys, {'iv', 'data'});
      expect(sent.body, isNot(contains('Renamed')));
      expect(plaintextBodyAt(0), {'name': 'Renamed', 'status': 'paused'});

      // The service still receives a normal, parsed AgentRecord.
      expect(agent, isA<AgentRecord>());
      expect(agent.agentId, 'a1');
      expect(agent.name, 'Renamed');
      expect(agent.status, 'paused');
    });

    test('AppService.setAppConfig encrypts the wrapped config and decrypts '
        'the link record', () async {
      fake.jsonPut('/agents/a1/apps/notes/config', encrypted({
        'id': 2,
        'agent_id': 'a1',
        'app_id': 'notes',
        'is_enabled': true,
        'config': '{"token":"abc"}',
      }));
      final service = AppService(client);

      final link = await withFakeHttp(
        fake,
        () => service.setAppConfig('a1', 'notes', {'token': 'abc'}),
      );

      expect(requestAt(0).url.path, '/agents/a1/apps/notes/config');
      expect(plaintextBodyAt(0), {'config': {'token': 'abc'}});
      expect(link.appId, 'notes');
      expect(link.isEnabled, isTrue);
      expect(link.config, '{"token":"abc"}');
    });

    test('a bodyless authenticated POST (testModel) sends no body but still '
        'decrypts its result', () async {
      fake.jsonPost('/providers/openai/test-model/gpt-x', encrypted({
        'available': true,
        'latency_ms': 42,
      }));
      final service = ProviderService(client);

      final result = await withFakeHttp(
        fake,
        () => service.testModel('openai', 'gpt-x'),
      );

      final sent = requestAt(0);
      expect(sent.method, 'POST');
      expect(sent.url.path, '/providers/openai/test-model/gpt-x');
      expect(sent.headers['Authorization'], 'Bearer service.roundtrip.jwt');
      // No body was supplied, so none is encrypted or sent.
      expect(sent.body, isEmpty);
      expect(result, {'available': true, 'latency_ms': 42});
    });
  });

  group('service reads decrypt authenticated responses', () {
    test('AgentService.getAgents decrypts an encrypted list into records',
        () async {
      fake.jsonGet('/agents', encrypted([
        agentJson(id: 'a1'),
        agentJson(id: 'a2', name: 'Beta', status: 'paused'),
      ]));
      final service = AgentService(client);

      final agents = await withFakeHttp(fake, () => service.getAgents());

      expect(fake.callCount('GET', '/agents'), 1);
      expect(agents.map((a) => a.agentId), ['a1', 'a2']);
      expect(agents[0].name, 'Alpha');
      expect(agents[1].status, 'paused');
      expect(agents[0].contextWindow, 8192);
    });

    test('a plaintext error with a token set still surfaces ApiException '
        'through the service', () async {
      // With a token set `_decryptResponse` tries to decrypt first; a plain
      // error body has no iv/data so that attempt throws, and the client falls
      // back to `_handleResponse`. The service must propagate the resulting
      // ApiException (with the server's message) rather than a cast error.
      fake.jsonGet('/agents/missing', {'detail': 'not found'}, statusCode: 404);
      final service = AgentService(client);

      await expectLater(
        withFakeHttp(fake, () => service.getAgent('missing')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 404)
            .having((e) => e.message, 'message', 'not found')),
      );
    });
  });

  group('prefetch under an authenticated client', () {
    test('DataPreloader caches records decrypted from authenticated GETs',
        () async {
      final cache = DataCache.instance;
      cache.invalidateAll();
      addTearDown(cache.invalidateAll);

      fake.jsonGet('/providers', encrypted([
        {'name': 'Acme', 'base_url': 'https://api.acme.test'},
      ]));
      fake.jsonGet('/agents', encrypted([
        {'agent_id': 'a1', 'name': 'Alpha'},
      ]));
      fake.jsonGet('/apps/all', encrypted([
        {'app_id': 'clock', 'name': 'Clock'},
      ]));
      final preloader = DataPreloader(client);

      await withFakeHttp(fake, () => preloader.preloadSettingsData());

      final providers = cache.get<List<ProviderRecord>>('settings:providers');
      final agents = cache.get<List<AgentRecord>>('settings:agents');
      final apps = cache.get<List<AppRecord>>('settings:apps');
      expect(providers, hasLength(1));
      expect(providers!.single.name, 'Acme');
      expect(agents, hasLength(1));
      expect(agents!.single.agentId, 'a1');
      expect(apps, hasLength(1));
      expect(apps!.single.appId, 'clock');
      // All three list reads went through the encrypted getList path.
      expect(fake.callCount('GET', '/providers'), 1);
      expect(fake.callCount('GET', '/agents'), 1);
      expect(fake.callCount('GET', '/apps/all'), 1);
    });
  });
}
