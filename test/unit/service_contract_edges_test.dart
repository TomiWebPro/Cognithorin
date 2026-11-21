/// Hermetic contract edges for the service layer that the existing suites
/// leave unasserted even though every line is covered:
///   * a 4xx/5xx body carrying `{"detail": ""}` produces an ApiException with
///     an EMPTY message — `??` only guards null, not the empty string — on
///     both the map (`get`) and list (`getList`) paths;
///   * getList raises a clear shape ApiException for a single object on both
///     the plaintext and the encrypted path — the graceful `[data]` wrap is
///     gone, so "encryption disabled" and encrypted backends behave the same;
///   * StatsService drops an empty periods list but still emits an empty
///     agent_id — the two optional filters use different emptiness rules.
///
/// All traffic goes through [FakeHttp]; no socket, plugin channel or real
/// timer is touched.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/stats_service.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Builds a raw streamed response so the tests control the reason phrase —
/// the fallback that MUST NOT be used when `detail` is an empty string.
http.StreamedResponse _raw(
  int status,
  Object body, {
  String? reasonPhrase,
}) =>
    http.StreamedResponse(
      http.ByteStream.fromBytes(
        utf8.encode(body is String ? body : jsonEncode(body)),
      ),
      status,
      reasonPhrase: reasonPhrase,
      headers: const {'content-type': 'application/json'},
    );

void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
  });

  group('ApiClient error messages', () {
    /// The existing fallback tests cover a non-string `detail` (list) and an
    /// absent `detail`; neither uses `''`, which is a non-null String and so
    /// takes the first arm of `??`. A blank server detail therefore surfaces
    /// as a blank snackbar/banner message instead of the reason phrase.
    test('an empty detail is used verbatim on the map path', () async {
      fake.handle(
        'GET',
        '/blank-detail',
        (_) async => _raw(500, {'detail': ''}, reasonPhrase: 'Server Error'),
      );

      await expectLater(
        withFakeHttp(fake, () => client.get('/blank-detail')),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 500)
              .having((e) => e.message, 'message', ''),
        ),
      );
    });

    /// `_handleListResponse` duplicates the message-building block, so lock
    /// the empty-detail contract there too — a refactor that fixes only one
    /// of the two copies would otherwise go unnoticed.
    test('an empty detail is used verbatim on the list path', () async {
      fake.handle(
        'GET',
        '/blank-detail-list',
        (_) async => _raw(500, {'detail': ''}, reasonPhrase: 'Server Error'),
      );

      await expectLater(
        withFakeHttp(fake, () => client.getList('/blank-detail-list')),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 500)
              .having((e) => e.message, 'message', ''),
        ),
      );
    });
  });

  group('ApiClient getList single-object normalization', () {
    /// A single object on a token-less client is a backend shape change, so
    /// `_handleListResponse` raises a clear ApiException at this choke point
    /// instead of an opaque TypeError from the `as` cast.
    test('a plaintext single object on a token-less client throws ApiException',
        () async {
      fake.jsonGet('/one', {'agent_id': 'solo'});

      Object? caught;
      try {
        await withFakeHttp(fake, () => client.getList('/one'));
      } catch (e) {
        caught = e;
      }

      expect(caught, isA<ApiException>());
      expect((caught as ApiException).statusCode, 200);
      expect(caught.message, contains('Expected a JSON array'));
    });

    /// Direct contrast: the identical logical payload is rejected the same
    /// way once a key is derived and the response is an AES envelope.
    test('the same single object is rejected once a key is derived', () async {
      client.setToken('jwt-secret');
      final encrypted = EncryptionService.encrypt(
        jsonEncode({'agent_id': 'solo'}),
        client.derivedKey!,
      );
      fake.jsonGet('/one-encrypted', encrypted);

      await expectLater(
        withFakeHttp(fake, () => client.getList('/one-encrypted')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 200)
            .having((e) => e.message, 'message',
                contains('Expected a JSON array from /one-encrypted'))),
      );
    });
  });

  group('StatsService optional filter emptiness', () {
    late StatsService service;
    setUp(() => service = StatsService(client));

    /// `periods` is admitted only when non-empty, but `agentId` is admitted
    /// whenever it is non-null. Passing an empty id to mean "all agents"
    /// therefore still sends an empty filter that the backend may reject —
    /// the opposite of the empty-periods behaviour locked in service_urls_test.
    test('an empty agent_id is emitted while an empty periods list is dropped',
        () async {
      fake.jsonGet('/stats/tokens', {});
      fake.jsonGet('/stats/timing', {});

      await withFakeHttp(fake, () async {
        await service.getTokenUsage(periods: const [], agentId: '');
        await service.getTiming(periods: const [], agentId: '');
      });

      expect(fake.requests[0].url.queryParameters, {'agent_id': ''});
      expect(fake.requests[1].url.queryParameters, {'agent_id': ''});
      expect(
        fake.requests[0].url.queryParameters.containsKey('periods'),
        isFalse,
      );
      // Uri serializes the empty value as a bare `?agent_id` key.
      expect(fake.requests[0].url.query, 'agent_id');
    });
  });
}
