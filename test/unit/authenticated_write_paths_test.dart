/// Locks the *authenticated write* contract of [ApiClient] and the services
/// built on it. Two blind spots in the existing suite motivated this batch:
///
///   * Every auth/recovery test drives GET only (`get` / `getList`). `onUnauthorized`
///     — the trigger for BackendConnectionService's token recovery — was never
///     proven to fire when a *write* (post, put, delete or postRaw) receives a
///     401. All four route through `_decryptResponse` (whose decrypt try/catch
///     falls back to `_handleResponse`) or straight to `_handleResponse`, so —
///     unlike the documented `getList` asymmetry (UX-REVIEW.md, "Authenticated
///     `getList` drops errors and disables 401 recovery") — recovery survives.
///     Locking the write side makes that contrast explicit and forces any fix
///     to keep writes working.
///   * `service_encrypted_roundtrip_test.dart` locks updateAgent/setAppConfig/
///     testModel under a token, while `service_crud_test.dart` locks create and
///     delete verbs with a *plaintext* client. No test drove a body-bearing
///     create or a delete under an authenticated (encrypting) client — the real
///     production path after login.
///
/// All traffic goes through [FakeHttp]; no socket, plugin channel, real timer
/// or golden is involved.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/agent_service.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// A backend error response: JSON with a `detail` but none of the `iv`/`data`
/// fields an encrypted payload carries. With a token set this forces the
/// decrypt attempt in `_decryptResponse` to fail and fall through to
/// `_handleResponse` — the exact path that must still fire recovery.
http.StreamedResponse plainError(int status, String detail) =>
    http.StreamedResponse(
      http.ByteStream.fromBytes(utf8.encode(jsonEncode({'detail': detail}))),
      status,
      headers: const {'content-type': 'application/json'},
    );

void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
    // A set token gives the client a derived key, routing writes through the
    // encrypt/decrypt branches and enabling the onUnauthorized callback path.
    client.setToken('write.path.jwt');
  });

  http.Request requestAt(int index) => fake.requests[index] as http.Request;
  Map<String, dynamic> lastBody() =>
      jsonDecode(requestAt(fake.requests.length - 1).body)
          as Map<String, dynamic>;

  /// The `{"iv": ..., "data": ...}` envelope a backend returns for an
  /// authenticated endpoint, encrypted with the client's derived key.
  Map<String, String> encrypted(Object value) => EncryptionService.encrypt(
        jsonEncode(value),
        client.derivedKey!,
      );

  /// Decrypt a recorded, encrypted request body back to its plaintext map.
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

  group('authenticated writes fire 401 recovery', () {
    test('post: a plaintext 401 still calls onUnauthorized and surfaces the '
        'detail', () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      fake.handle(
        'POST',
        '/secure401',
        (_) async => plainError(401, 'token expired'),
      );

      await expectLater(
        withFakeHttp(
          fake,
          () => client.post('/secure401', body: {'name': 'Renamed'}),
        ),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)
            .having((e) => e.message, 'message', 'token expired')),
      );

      expect(unauthorizedCalls, 1);
    });

    test('put: a 401 fires recovery just like post', () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      fake.handle(
        'PUT',
        '/secure-put-401',
        (_) async => plainError(401, 'expired'),
      );

      await expectLater(
        withFakeHttp(
          fake,
          () => client.put('/secure-put-401', body: {'status': 'paused'}),
        ),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)),
      );

      expect(unauthorizedCalls, 1);
    });

    test('delete: a 401 fires recovery', () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      fake.handle(
        'DELETE',
        '/secure-delete-401',
        (_) async => plainError(401, 'expired'),
      );

      await expectLater(
        withFakeHttp(fake, () => client.delete('/secure-delete-401')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)),
      );

      expect(unauthorizedCalls, 1);
    });

    test('postRaw: stays plaintext (no bearer header) and never fires recovery',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      fake.handle(
        'POST',
        '/raw-401',
        (_) async => plainError(401, 'bad token'),
      );

      await expectLater(
        withFakeHttp(
          fake,
          () => client.postRaw('/raw-401', body: {'password': 'secret'}),
        ),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)
            .having((e) => e.message, 'message', 'bad token')),
      );

      // postRaw never encrypts nor attaches the bearer token, and as the
      // plain *login* tier it deliberately skips recovery: a 401 here means
      // "bad credentials", not an expired session, so kicking off the
      // connection layer's silent re-login would be wrong.
      expect(requestAt(0).headers.containsKey('Authorization'), isFalse);
      expect(lastBody(), {'password': 'secret'});
      expect(unauthorizedCalls, 0);
    });
  });

  group('authenticated writes keep non-401 error semantics', () {
    test('a 500 on post yields ApiException with the detail and no recovery',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      fake.handle(
        'POST',
        '/post500',
        (_) async => plainError(500, 'database down'),
      );

      await expectLater(
        withFakeHttp(
          fake,
          () => client.post('/post500', body: {'x': 1}),
        ),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 500)
            .having((e) => e.message, 'message', 'database down')),
      );

      expect(unauthorizedCalls, 0);
    });

    test('a successful authenticated delete decrypts its response', () async {
      fake.jsonDelete('/secure-delete', body: encrypted({'deleted': true}));

      final result = await withFakeHttp(fake, () => client.delete('/secure-delete'));

      expect(result, {'deleted': true});
      expect(requestAt(0).headers['Authorization'], 'Bearer write.path.jwt');
      expect(requestAt(0).body, isEmpty);
    });
  });

  group('service writes under an authenticated client', () {
    test('createAgent encrypts the body and parses the created record',
        () async {
      fake.jsonPost('/agents', encrypted(agentJson(name: 'Created')));
      final service = AgentService(client);

      final agent = await withFakeHttp(
        fake,
        () => service.createAgent({'name': 'Created', 'context_window': 4096}),
      );

      expect(requestAt(0).method, 'POST');
      expect(requestAt(0).url.path, '/agents');
      expect(requestAt(0).headers['Authorization'], 'Bearer write.path.jwt');
      expect(jsonDecode(requestAt(0).body).keys, {'iv', 'data'});
      expect(plaintextBodyAt(0), {'name': 'Created', 'context_window': 4096});
      expect(agent, isA<AgentRecord>());
      expect(agent.name, 'Created');
      expect(agent.agentId, 'a1');
    });

    test('createProvider encrypts the full record and parses the result',
        () async {
      final providerJson = {
        'id': 3,
        'name': 'Acme',
        'base_url': 'https://api.acme.test',
        'models': {'gpt-x': 'gpt-x'},
        'active_models': {'gpt-x': true},
        'auth_type': 'bearer',
      };
      fake.jsonPost('/providers', encrypted(providerJson));
      final service = ProviderService(client);
      final record = ProviderRecord(
        name: 'Acme',
        baseUrl: 'https://api.acme.test',
        apiKey: 'sk-secret',
        models: {'gpt-x': 'gpt-x'},
        activeModels: {'gpt-x': true},
      );

      final created = await withFakeHttp(
        fake,
        () => service.createProvider(record),
      );

      expect(requestAt(0).method, 'POST');
      expect(requestAt(0).url.path, '/providers');
      expect(requestAt(0).headers['Authorization'], 'Bearer write.path.jwt');
      final wire = jsonDecode(requestAt(0).body) as Map<String, dynamic>;
      expect(wire.keys, {'iv', 'data'});
      expect(requestAt(0).body, isNot(contains('sk-secret')));
      final sent = plaintextBodyAt(0);
      expect(sent['name'], 'Acme');
      expect(sent['api_key'], 'sk-secret');
      expect(created, isA<ProviderRecord>());
      expect(created.name, 'Acme');
      expect(created.baseUrl, 'https://api.acme.test');
      expect(created.activeModels, {'gpt-x': true});
    });

    test('installApp encrypts the body and parses the link record', () async {
      fake.jsonPost(
        '/agents/a1/apps',
        encrypted({
          'id': 7,
          'agent_id': 'a1',
          'app_id': 'notes',
          'is_enabled': true,
          'config': '{"tz":"UTC"}',
        }),
      );
      final service = AppService(client);

      final link = await withFakeHttp(
        fake,
        () => service.installApp('a1', 'notes', config: '{"tz":"UTC"}'),
      );

      expect(requestAt(0).method, 'POST');
      expect(requestAt(0).url.path, '/agents/a1/apps');
      expect(requestAt(0).headers['Authorization'], 'Bearer write.path.jwt');
      expect(plaintextBodyAt(0), {
        'app_id': 'notes',
        'config': '{"tz":"UTC"}',
      });
      expect(link, isA<AgentAppRecord>());
      expect(link.agentId, 'a1');
      expect(link.appId, 'notes');
      expect(link.config, '{"tz":"UTC"}');
    });

    test('deleteAgent sends an authenticated, bodyless DELETE', () async {
      fake.jsonDelete('/agents/a9', body: encrypted({'deleted': true}));
      final service = AgentService(client);

      await withFakeHttp(fake, () => service.deleteAgent('a9'));

      expect(requestAt(0).method, 'DELETE');
      expect(requestAt(0).url.path, '/agents/a9');
      expect(requestAt(0).headers['Authorization'], 'Bearer write.path.jwt');
      expect(requestAt(0).body, isEmpty);
    });

    test('testProvider posts an encrypted empty body under a token', () async {
      fake.jsonPost('/providers/openai/test', encrypted({'available': true}));
      final service = ProviderService(client);

      final result = await withFakeHttp(
        fake,
        () => service.testProvider('openai'),
      );

      expect(requestAt(0).method, 'POST');
      expect(requestAt(0).url.path, '/providers/openai/test');
      expect(requestAt(0).headers['Authorization'], 'Bearer write.path.jwt');
      expect(plaintextBodyAt(0), {});
      expect(result, {'available': true});
    });
  });
}
