/// Hermetic coverage for two narrow `ApiClient` surfaces the existing wire
/// tests leave only indirectly exercised:
///   * a plaintext 2xx body while a token is installed — `get` falls back to
///     plaintext and `getList` does the same when the body is a JSON array,
///     while a single object raises a clear shape `ApiException` (the merged
///     status-gate fix for the "decode before checking the body shape" family
///     of bug documented in `UX-REVIEW.md`);
///   * `postForm` on the anonymous path — form content type and URL-escaped
///     fields must hold *without* inventing a bearer header (the existing
///     wire test only asserts the authenticated variant).
///
/// All HTTP stays in-process via [FakeHttp]; no socket or plugin is touched.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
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

  http.Request lastRequest() => fake.requests.last as http.Request;

  group('plaintext 2xx bodies with a token installed', () {
    test('getList reads a plaintext list without decrypting', () async {
      client.setToken('jwt-secret');
      fake.jsonGet('/agents', [
        {'agent_id': 'a1'},
      ]);

      // A plaintext body is not an AES envelope, so getList falls back to
      // status handling and returns the plain list — the same plaintext the
      // backend ships for error bodies and encryption-excluded routes.
      final result = await withFakeHttp(fake, () => client.getList('/agents'));

      expect(result, [
        {'agent_id': 'a1'},
      ]);
    });

    test('getList rejects a plaintext single object with a shape error',
        () async {
      client.setToken('jwt-secret');
      fake.jsonGet('/one', {'agent_id': 'a1'});

      Object? caught;
      try {
        await withFakeHttp(fake, () => client.getList('/one'));
      } catch (e) {
        caught = e;
      }

      // Every list endpoint returns a JSON array: a single object is a
      // backend shape change, so the client raises a clear ApiException at
      // the list choke point instead of an opaque TypeError.
      expect(caught, isA<ApiException>());
      expect((caught as ApiException).statusCode, 200);
      expect(caught.message, contains('Expected a JSON array'));
    });

    test('an empty 2xx body still yields an empty list while authenticated',
        () async {
      client.setToken('jwt-secret');
      fake.handle(
        'GET',
        '/empty',
        (_) async => http.StreamedResponse(
          http.ByteStream.fromBytes(<int>[]),
          200,
        ),
      );

      final result = await withFakeHttp(fake, () => client.getList('/empty'));

      // body.isEmpty short-circuits decryption, so the safe branch still runs.
      expect(result, isEmpty);
    });

    test('contrast: get reads the same plaintext map without throwing',
        () async {
      client.setToken('jwt-secret');
      fake.jsonGet('/plain', {'ok': true});

      final result = await withFakeHttp(fake, () => client.get('/plain'));

      // `_decryptResponse` wraps decryption in try/catch and falls back to the
      // plaintext body — the asymmetry this group locks.
      expect(result, {'ok': true});
    });
  });

  group('anonymous postForm wire contract', () {
    test('sends form-encoded, URL-escaped fields and no bearer header',
        () async {
      fake.jsonPost('/form', {'ok': true});

      await withFakeHttp(
        fake,
        () => client.postForm('/form', fields: {
          'username': 'admin',
          'display name': 'Ada Lovelace',
        }),
      );

      final request = lastRequest();
      expect(request.headers['Content-Type'],
          'application/x-www-form-urlencoded');
      expect(request.headers.containsKey('Authorization'), isFalse);
      expect(request.body, contains('username=admin'));
      // Spaces are escaped as '+' (form-style), not left as raw characters.
      expect(request.body, contains('display+name=Ada+Lovelace'));
      expect(request.body, isNot(contains('{')));
    });
  });
}
