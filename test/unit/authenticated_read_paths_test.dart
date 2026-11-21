/// Locks the *authenticated read* contract of the service layer. The sibling
/// batches cover the two halves around this one but leave the seam itself dark:
///
///   * `service_crud_test.dart` drives every ProviderService / AppService read
///     with a bare (plaintext) client;
///   * `service_encrypted_roundtrip_test.dart` proves only AgentService.getAgents
///     and DataPreloader's list prefetches under a token — the single-object
///     reads (`getProvider`, `getApp`, `getAgentApp`, `getAgentRuntime`,
///     `getAgentContext`) and the other list reads (`getAgentApps`,
///     `getAllRuntimes`) were never exercised with a derived key installed.
///
/// In production every read happens *after* login, so `ApiClient` decrypts the
/// response before the service maps it to a record. These tests lock that
/// composition: services stay oblivious to encryption, send a bearer header,
/// and still receive correctly parsed records.
///
/// The final group locks the merged `getList` error contract at the *service*
/// level, where a real caller would see it: a plaintext error on a list
/// endpoint becomes an `ApiException` and fires `onUnauthorized` on a 401 —
/// symmetric with the single-object path.
///
/// All traffic is in-memory via [FakeHttp]; no socket, plugin or real timer.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/services/api_service/runtime_service.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// A backend error response with a `detail` but none of the `iv`/`data` fields
/// an encrypted payload carries. `FakeHttp.json` cannot set a custom status
/// with an encrypted-free body shape, so build the response directly.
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
    // A set token gives the client a derived key, routing every response
    // through the decrypt-first branches under test.
    client.setToken('read.path.jwt');
  });

  /// Build the `{"iv": ..., "data": ...}` map a backend returns for an
  /// authenticated endpoint, encrypting [value] with the client's derived key.
  Map<String, String> encrypted(Object value) => EncryptionService.encrypt(
        jsonEncode(value),
        client.derivedKey!,
      );

  http.Request requestAt(int index) => fake.requests[index] as http.Request;

  group('authenticated single-object reads decrypt into records', () {
    test('ProviderService.getProvider decrypts one provider and sends the '
        'bearer header', () async {
      fake.jsonGet('/providers/Acme', encrypted({
        'id': 2,
        'name': 'Acme',
        'base_url': 'https://api.acme.test',
        'auth_type': 'header',
        'auth_header_name': 'X-Api-Key',
        'is_active': true,
        'max_retries': 5,
      }));

      final provider =
          await withFakeHttp(fake, () => ProviderService(client).getProvider('Acme'));

      expect(fake.callCount('GET', '/providers/Acme'), 1);
      expect(requestAt(0).headers['Authorization'], 'Bearer read.path.jwt');
      expect(provider, isA<ProviderRecord>());
      expect(provider.id, 2);
      expect(provider.name, 'Acme');
      expect(provider.baseUrl, 'https://api.acme.test');
      expect(provider.authType, 'header');
      expect(provider.authHeaderName, 'X-Api-Key');
      expect(provider.isActive, isTrue);
      expect(provider.maxRetries, 5);
    });

    test('AppService.getApp decrypts one registry record', () async {
      fake.jsonGet('/apps/clock', encrypted({
        'app_id': 'clock',
        'name': 'Clock',
        'version': '2.0.0',
        'is_available': false,
        'timeout_seconds': 90,
        'created_at': '2026-11-20T00:00:00Z',
      }));

      final app =
          await withFakeHttp(fake, () => AppService(client).getApp('clock'));

      expect(fake.callCount('GET', '/apps/clock'), 1);
      expect(app, isA<AppRecord>());
      expect(app.appId, 'clock');
      expect(app.name, 'Clock');
      expect(app.version, '2.0.0');
      expect(app.isAvailable, isFalse);
      expect(app.timeoutSeconds, 90);
      expect(app.createdAt, '2026-11-20T00:00:00Z');
    });

    test('AppService.getAgentApp decrypts the per-agent link record', () async {
      fake.jsonGet('/agents/a1/apps/clock', encrypted({
        'agent_id': 'a1',
        'app_id': 'clock',
        'is_enabled': false,
        'config': '{"tz":"UTC"}',
      }));

      final link = await withFakeHttp(
        fake,
        () => AppService(client).getAgentApp('a1', 'clock'),
      );

      expect(fake.callCount('GET', '/agents/a1/apps/clock'), 1);
      expect(link, isA<AgentAppRecord>());
      expect(link.agentId, 'a1');
      expect(link.appId, 'clock');
      expect(link.isEnabled, isFalse);
      expect(link.config, '{"tz":"UTC"}');
    });

    test('RuntimeService.getAgentRuntime decrypts one runtime with its top-'
        'level counters', () async {
      fake.jsonGet('/agents/a7/runtime', encrypted({
        'agent': {'agent_id': 'a7', 'name': 'Seven'},
        'notes_count': 4,
        'alarms_count': 2,
        'installed_apps_count': 3,
        'context_window': 16384,
      }));

      final runtime = await withFakeHttp(
        fake,
        () => RuntimeService(client).getAgentRuntime('a7'),
      );

      expect(fake.callCount('GET', '/agents/a7/runtime'), 1);
      expect(runtime, isA<AgentRuntime>());
      expect(runtime.agent.agentId, 'a7');
      expect(runtime.agent.name, 'Seven');
      expect(runtime.notesCount, 4);
      expect(runtime.alarmsCount, 2);
      expect(runtime.installedAppsCount, 3);
      // The top-level context_window is independent of the nested agent's.
      expect(runtime.contextWindow, 16384);
      expect(runtime.agent.contextWindow, 4096);
    });

    test('RuntimeService.getAgentContext decrypts and normalises missing '
        'fields', () async {
      final service = RuntimeService(client);

      fake.jsonGet('/agents/a1/context', encrypted({'context': 'hello'}));
      final partial =
          await withFakeHttp(fake, () => service.getAgentContext('a1'));
      expect(fake.callCount('GET', '/agents/a1/context'), 1);
      expect(partial, {'context': 'hello', 'last_updated': isNull});

      fake.jsonGet('/agents/a1/context', encrypted({
        'context': 'notes',
        'last_updated': '2026-11-19T00:00:00Z',
      }));
      final full =
          await withFakeHttp(fake, () => service.getAgentContext('a1'));
      expect(full, {
        'context': 'notes',
        'last_updated': '2026-11-19T00:00:00Z',
      });

      fake.jsonGet('/agents/a1/context', encrypted(<String, dynamic>{}));
      final empty =
          await withFakeHttp(fake, () => service.getAgentContext('a1'));
      expect(empty, {'context': '', 'last_updated': isNull});
    });
  });

  group('authenticated list reads decrypt into record lists', () {
    test('AppService.getAgentApps decrypts both the base and /enabled paths',
        () async {
      final rows = [
        {'agent_id': 'a1', 'app_id': 'clock'},
        {'agent_id': 'a1', 'app_id': 'notes', 'is_enabled': false},
      ];
      fake.jsonGet('/agents/a1/apps', encrypted(rows));
      fake.jsonGet('/agents/a1/apps/enabled', encrypted(rows));

      final service = AppService(client);
      final all = await withFakeHttp(fake, () => service.getAgentApps('a1'));
      final enabled = await withFakeHttp(
        fake,
        () => service.getAgentApps('a1', enabledOnly: true),
      );

      expect(fake.callCount('GET', '/agents/a1/apps'), 1);
      expect(fake.callCount('GET', '/agents/a1/apps/enabled'), 1);
      expect(all.map((r) => r.appId), ['clock', 'notes']);
      expect(all.last.isEnabled, isFalse);
      expect(enabled.map((r) => r.appId), ['clock', 'notes']);
      expect(enabled, everyElement(isA<AgentAppRecord>()));
    });

    test('RuntimeService.getAllRuntimes decrypts an encrypted list', () async {
      fake.jsonGet('/agents/runtime', encrypted([
        {
          'agent': {'agent_id': 'a1', 'name': 'Alpha'},
          'notes_count': 3,
          'diary_count': 2,
        },
        {
          'agent': {'agent_id': 'b2', 'name': 'Bravo', 'status': 'paused'},
          'enabled_apps_count': 5,
        },
      ]));

      final runtimes =
          await withFakeHttp(fake, () => RuntimeService(client).getAllRuntimes());

      expect(fake.callCount('GET', '/agents/runtime'), 1);
      expect(runtimes, hasLength(2));
      expect(runtimes, everyElement(isA<AgentRuntime>()));
      expect(runtimes.map((r) => r.agent.agentId), ['a1', 'b2']);
      expect(runtimes.first.notesCount, 3);
      expect(runtimes.first.diaryCount, 2);
      expect(runtimes.last.agent.status, 'paused');
      expect(runtimes.last.enabledAppsCount, 5);
    });
  });

  group('authenticated read errors are symmetric across request kinds', () {
    test('a plaintext 500 on a single-object read still yields ApiException '
        'with the detail', () async {
      fake.handle(
        'GET',
        '/providers/Acme',
        (_) async => plainError(500, 'boom'),
      );

      await expectLater(
        withFakeHttp(fake, () => ProviderService(client).getProvider('Acme')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 500)
            .having((e) => e.message, 'message', 'boom')),
      );
    });

    test('a plaintext 401 on a single-object read still fires onUnauthorized',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      fake.handle(
        'GET',
        '/apps/clock',
        (_) async => plainError(401, 'expired'),
      );

      await expectLater(
        withFakeHttp(fake, () => AppService(client).getApp('clock')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)),
      );

      expect(unauthorizedCalls, 1);
    });

    test('ProviderService.getProviders surfaces a plaintext 500 as an '
        'ApiException instead of a decrypt error', () async {
      fake.handle(
        'GET',
        '/providers',
        (_) async => plainError(500, 'boom'),
      );

      // getList checks the status before decrypting, so the service sees an
      // ApiException it can surface to the UI.
      await expectLater(
        withFakeHttp(fake, () => ProviderService(client).getProviders()),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 500)
            .having((e) => e.message, 'message', 'boom')),
      );
    });

    test('AppService.getApps on a plaintext 401 fires token recovery',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      fake.handle(
        'GET',
        '/apps/all',
        (_) async => plainError(401, 'expired'),
      );

      await expectLater(
        withFakeHttp(fake, () => AppService(client).getApps(all: true)),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)),
      );

      // The same 401 that fires recovery on getApp above now fires it on a
      // list endpoint too, so the token expiry is visible to
      // BackendConnectionService.
      expect(unauthorizedCalls, 1);
    });
  });
}
