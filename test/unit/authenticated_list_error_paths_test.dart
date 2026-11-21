/// Hermetic coverage for the token-set error contract of `getList`.
///
/// The backend only encrypts 2xx/3xx responses (`api_service/middleware.py`):
/// error bodies are plaintext `{"detail": ...}`. The merged `getList` checks
/// the status code before decrypting and falls back to `_handleListResponse`
/// for non-envelope bodies, so a plaintext error on a token-set list endpoint
/// becomes a clean [ApiException] carrying the server message and fires
/// `onUnauthorized` on a 401 — symmetric with the map path.
///
/// All HTTP stays in-process via [FakeHttp]; no socket or plugin is touched.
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
  });

  /// Mirrors the backend's plaintext `{"detail": ...}` error shape.
  http.StreamedResponse errorBody(int status, Object body) =>
      FakeHttp.json(status, body);

  Future<T> run<T>(Future<T> Function() body) =>
      withFakeHttp(fake, body);

  group('token-set list endpoints surface plaintext errors cleanly', () {
    test('a 401 on getList throws ApiException and fires onUnauthorized',
        () async {
      client.setToken('jwt-expired');
      fake.handle(
        'GET',
        '/agents',
        (_) async => errorBody(401, {'detail': 'expired'}),
      );

      await expectLater(
        run(() => client.getList('/agents')),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.message, 'message', 'expired'),
        ),
      );

      // The server's message is preserved and silent token recovery runs,
      // exactly like on the map path below.
      expect(unauthorizedCalls, 1);
    });

    test('a 500 on getList throws ApiException with the detail', () async {
      client.setToken('jwt-ok');
      fake.handle(
        'GET',
        '/providers',
        (_) async => errorBody(500, {'detail': 'db exploded'}),
      );

      await expectLater(
        run(() => client.getList('/providers')),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 500)
              .having((e) => e.message, 'message', 'db exploded'),
        ),
      );

      expect(unauthorizedCalls, 0);
    });

    test('an encrypted payload on an error status still throws', () async {
      client.setToken('jwt-ok');
      final encrypted = EncryptionService.encrypt(
        jsonEncode({'detail': 'nope'}),
        client.derivedKey!,
      );
      fake.handle(
        'GET',
        '/apps/all',
        (_) async => errorBody(401, encrypted),
      );

      // A body that decrypts is still validated against the status gate, so
      // an error status carrying an AES payload throws instead of leaking
      // the decrypted payload as data.
      await expectLater(
        run(() => client.getList('/apps/all')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)),
      );
      expect(unauthorizedCalls, 1);
    });
  });

  group('contrast: paths that handle token-set errors correctly', () {
    test('get (map path) turns a token-set 401 into ApiException and fires '
        'onUnauthorized', () async {
      client.setToken('jwt-expired');
      fake.handle(
        'GET',
        '/users/me',
        (_) async => errorBody(401, {'detail': 'expired'}),
      );

      await expectLater(
        run(() => client.get('/users/me')),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.message, 'message', 'expired'),
        ),
      );
      expect(unauthorizedCalls, 1);
    });

    test('getList with an empty 401 body still fires onUnauthorized', () async {
      client.setToken('jwt-expired');
      fake.handle(
        'GET',
        '/agents',
        (_) async => http.StreamedResponse(
          http.ByteStream.fromBytes(<int>[]),
          401,
          reasonPhrase: 'Unauthorized',
        ),
      );

      await expectLater(
        run(() => client.getList('/agents')),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.message, 'message', 'Unauthorized'),
        ),
      );
      expect(unauthorizedCalls, 1);
    });

    test('getList with no token keeps the plaintext 401 contract intact',
        () async {
      fake.handle(
        'GET',
        '/agents',
        (_) async => errorBody(401, {'detail': 'expired'}),
      );

      await expectLater(
        run(() => client.getList('/agents')),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.message, 'message', 'expired'),
        ),
      );
      expect(unauthorizedCalls, 1);
    });
  });
}
