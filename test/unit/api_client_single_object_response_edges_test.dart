/// Hermetic coverage for the *single-object* authenticated response path in
/// `ApiClient._decryptResponse` — the map-path sibling of the already-fixed
/// `getList` gaps in `authenticated_list_error_paths_test.dart`.
///
/// Two behaviours of the merged implementation are locked here, both reachable
/// only once a token is installed (i.e. in every real post-login call):
///
///  1. **Shape**: a successfully decrypted non-object body (a backend contract
///     change making a single-object endpoint answer with an array/scalar)
///     raises a clear `ApiException("Expected a JSON object ...")` instead of
///     leaking the raw AES envelope for model parsers to decode into
///     empty/default records.
///  2. **Status**: a successfully decrypted body on an error status goes
///     through status handling, so an encrypted 401 throws `ApiException`,
///     fires `onUnauthorized` and runs session recovery instead of being
///     handed to the caller as ordinary data.
///
/// All HTTP is in-memory via [FakeHttp]; no socket, plugin or real timer.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient client;
  late int unauthorizedCalls;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
    unauthorizedCalls = 0;
    client.onUnauthorized = (message, token) => unauthorizedCalls++;
    // A token routes every response through the decrypt-first branch under
    // test. This is the state every real endpoint is called in post-login.
    client.setToken('single.object.jwt');
  });

  /// Build a backend `{"iv": ..., "data": ...}` envelope encrypting [value]
  /// with the client's derived key.
  Map<String, String> encrypted(Object? value) => EncryptionService.encrypt(
        jsonEncode(value),
        client.derivedKey!,
      );

  Future<T> run<T>(Future<T> Function() body) => withFakeHttp(fake, body);

  group('a 2xx encrypted non-object body raises a shape error', () {
    test('get with an encrypted JSON array throws a shape ApiException',
        () async {
      final envelope = encrypted([
        {'agent_id': 'a1'},
        {'agent_id': 'a2'},
      ]);
      fake.jsonGet('/agents/solo', envelope);

      // The decrypt succeeds, so the failure is a backend shape change — not
      // a key mismatch — and surfaces as a plain ApiException the caller can
      // read instead of the raw AES envelope.
      await expectLater(
        run(() => client.get('/agents/solo')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 200)
            .having((e) => e.message, 'message',
                'Expected a JSON object but got List<dynamic>')),
      );
    });

    test('get with an encrypted JSON string throws a shape ApiException',
        () async {
      final envelope = encrypted('a plain string');
      fake.jsonGet('/string', envelope);

      await expectLater(
        run(() => client.get('/string')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 200)
            .having((e) => e.message, 'message',
                'Expected a JSON object but got String')),
      );
    });

    test('get with an encrypted JSON null throws a shape ApiException',
        () async {
      final envelope = encrypted(null);
      fake.jsonGet('/null', envelope);

      await expectLater(
        run(() => client.get('/null')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 200)
            .having((e) => e.message, 'message',
                'Expected a JSON object but got Null')),
      );
    });

    test('a shape failure never decodes into a default record', () async {
      final envelope = encrypted([
        {'agent_id': 'a1', 'name': 'REAL NAME'},
      ]);
      fake.jsonGet('/agents/detail', envelope);

      // The shape failure is visible to the caller as an ApiException, so no
      // parser ever sees the envelope and no empty/default entity is
      // silently produced instead of the real agent.
      Object? caught;
      try {
        await run(() => client.get('/agents/detail'));
      } catch (e) {
        caught = e;
      }
      expect(caught, isA<ApiException>());
      expect((caught as ApiException).message,
          contains('Expected a JSON object'));
    });
  });

  group('every single-object verb shares the same shape guard', () {
    test('post, postForm, put and delete all throw on an encrypted array',
        () async {
      final envelope = encrypted([1, 2, 3]);
      fake.jsonPost('/post', envelope);
      fake.jsonPost('/form', envelope);
      fake.jsonPut('/put', envelope);
      fake.jsonDelete('/delete', body: envelope);

      await expectLater(
        run(() => client.post('/post', body: {'k': 'v'})),
        throwsA(isA<ApiException>()),
      );
      await expectLater(
        run(() => client.postForm('/form', fields: {'k': 'v'})),
        throwsA(isA<ApiException>()),
      );
      await expectLater(
        run(() => client.put('/put', body: {'k': 'v'})),
        throwsA(isA<ApiException>()),
      );
      await expectLater(
        run(() => client.delete('/delete')),
        throwsA(isA<ApiException>()),
      );
    });
  });

  group('an encrypted error status on the single-object path throws', () {
    http.StreamedResponse encryptedError(int status, Object plaintext) =>
        FakeHttp.json(status, encrypted(plaintext));

    test('an encrypted 401 throws ApiException and fires recovery', () async {
      fake.handle(
        'GET',
        '/users/me',
        (_) async => encryptedError(401, {'detail': 'session expired'}),
      );

      await expectLater(
        run(() => client.get('/users/me')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)),
      );

      expect(unauthorizedCalls, 1);
    });

    test('an encrypted 500 throws an ApiException', () async {
      fake.handle(
        'GET',
        '/stats',
        (_) async => encryptedError(500, {'detail': 'db exploded'}),
      );

      await expectLater(
        run(() => client.get('/stats')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 500)),
      );
      expect(unauthorizedCalls, 0);
    });

    test('contrast: a plaintext 401 still throws ApiException and fires '
        'onUnauthorized', () async {
      fake.handle(
        'GET',
        '/users/me',
        (_) async => FakeHttp.json(401, {'detail': 'expired'}),
      );

      Object? caught;
      try {
        await run(() => client.get('/users/me'));
      } catch (e) {
        caught = e;
      }

      expect(caught, isA<ApiException>());
      expect((caught as ApiException).statusCode, 401);
      expect(unauthorizedCalls, 1);
    });
  });
}
