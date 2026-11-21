/// Locks the authenticated (post-login) read contract of [StatsService] — the
/// one service whose encrypted path had no direct coverage. Every other
/// service is exercised with a derived key installed in `authenticated_read_
/// paths_test.dart` / `authenticated_settings_reads_test.dart`, but the stats
/// endpoints were only ever driven with a bare client (`service_urls_test.dart`)
/// or observed indirectly through `StatsScreen` rendering
/// (`authenticated_encrypted_flows_test.dart`).
///
/// In production every stats call happens after login, so `ApiClient` decrypts
/// the response before `StatsService` returns it. These tests lock that
/// composition at the service seam: the bearer header and query filters are
/// still sent, the decrypted map reaches the caller verbatim (no coercion),
/// and the four endpoints follow the single-object (map) error path — unlike
/// the `getList` asymmetry the other service batches document.
///
/// All traffic is in-memory via [FakeHttp]; no socket, plugin or real timer.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/stats_service.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient client;
  late StatsService service;

  const token = 'stats.path.jwt';

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
    // A token installs the derived key and the bearer header, routing every
    // response through ApiClient's decrypt-first map path.
    client.setToken(token);
    service = StatsService(client);
  });

  /// The `{"iv": ..., "data": ...}` envelope a backend returns for an
  /// authenticated endpoint, encrypting [value] with the client's derived key.
  Map<String, String> encrypted(Object value) => EncryptionService.encrypt(
        jsonEncode(value),
        client.derivedKey!,
      );

  http.Request requestAt(int index) => fake.requests[index] as http.Request;

  group('authenticated stats reads return the decrypted payload verbatim', () {
    test('getTokenUsage sends bearer + filters and returns the nested map '
        'unchanged', () async {
      final payload = <String, dynamic>{
        'periods': <String, dynamic>{
          '24h': <String, dynamic>{
            'input_tokens': 1500,
            'cost': 0.1234,
            'runs': 7,
          },
        },
        'total': <String, dynamic>{'input_tokens': 2500, 'runs': 9},
      };
      fake.jsonGet('/stats/tokens', encrypted(payload));

      final result = await withFakeHttp(
        fake,
        () => service.getTokenUsage(periods: ['24h', '7d'], agentId: 'a7'),
      );

      expect(fake.callCount('GET', '/stats/tokens'), 1);
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(requestAt(0).url.queryParameters, {
        'periods': '24h,7d',
        'agent_id': 'a7',
      });
      // StatsService does no coercion: the whole decrypted tree is handed
      // back untouched so the widget can parse periods/agents itself.
      expect(result, payload);
    });

    test('getTokenUsageByAgent sends periods only and decrypts its payload',
        () async {
      final payload = <String, dynamic>{
        'agents': <String, dynamic>{
          'a1': <String, dynamic>{'1h': <String, dynamic>{'runs': 2}},
        },
      };
      fake.jsonGet('/stats/tokens/by-agent', encrypted(payload));

      final result = await withFakeHttp(
        fake,
        () => service.getTokenUsageByAgent(periods: ['1h', '24h']),
      );

      expect(requestAt(0).url.path, '/stats/tokens/by-agent');
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(requestAt(0).url.queryParameters, {'periods': '1h,24h'});
      expect(result, payload);
    });

    test('getTiming sends bearer + filters and decrypts its payload', () async {
      final payload = <String, dynamic>{
        'periods': <String, dynamic>{
          'all': <String, dynamic>{
            'total_ms': 1000,
            'generating_ms': 200,
            'runs': 7,
          },
        },
      };
      fake.jsonGet('/stats/timing', encrypted(payload));

      final result = await withFakeHttp(
        fake,
        () => service.getTiming(periods: ['all'], agentId: 'b2'),
      );

      expect(requestAt(0).url.path, '/stats/timing');
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(requestAt(0).url.queryParameters, {
        'periods': 'all',
        'agent_id': 'b2',
      });
      expect(result, payload);
    });

    test('getTimingByAgent sends periods only and decrypts its payload',
        () async {
      final payload = <String, dynamic>{
        'agents': <String, dynamic>{
          'b2': <String, dynamic>{'7d': <String, dynamic>{'total_ms': 50}},
        },
      };
      fake.jsonGet('/stats/timing/by-agent', encrypted(payload));

      final result = await withFakeHttp(
        fake,
        () => service.getTimingByAgent(periods: ['7d']),
      );

      expect(requestAt(0).url.path, '/stats/timing/by-agent');
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(requestAt(0).url.queryParameters, {'periods': '7d'});
      expect(result, payload);
    });

    test('a plaintext 2xx map still reaches the caller with a token installed',
        () async {
      // ApiClient's decrypt helper falls back to the plain response when the
      // body is not an AES envelope; StatsService must compose with that.
      fake.jsonGet('/stats/tokens', {'periods': {}, 'source': 'plaintext'});

      final result = await withFakeHttp(fake, () => service.getTokenUsage());

      expect(result, {'periods': isEmpty, 'source': 'plaintext'});
    });
  });

  group('authenticated stats errors follow the single-object map path', () {
    test('a plaintext 401 fires onUnauthorized and throws ApiException',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      fake.jsonGet('/stats/tokens', {'detail': 'expired'}, statusCode: 401);

      await expectLater(
        withFakeHttp(fake, () => service.getTokenUsage()),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)
            .having((e) => e.message, 'message', 'expired')),
      );

      expect(unauthorizedCalls, 1);
    });

    test('a plaintext 500 throws ApiException with detail and no recovery',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      fake.jsonGet('/stats/timing', {'detail': 'stats down'}, statusCode: 500);

      await expectLater(
        withFakeHttp(fake, () => service.getTiming()),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 500)
            .having((e) => e.message, 'message', 'stats down')),
      );

      expect(unauthorizedCalls, 0);
    });

    test('an encrypted error status throws ApiException and fires recovery',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      fake.jsonGet(
        '/stats/tokens/by-agent',
        encrypted({'detail': 'expired'}),
        statusCode: 401,
      );

      // A body that decrypts is still validated against the status gate, so
      // an error status carrying an AES payload throws instead of leaking
      // the decrypted payload as data — the client-level equivalent is in
      // api_client_single_object_response_edges_test.dart.
      await expectLater(
        withFakeHttp(fake, () => service.getTokenUsageByAgent()),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)),
      );

      expect(unauthorizedCalls, 1);
    });
  });
}
