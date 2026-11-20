/// Hermetic coverage for a gap called out in `UX-REVIEW.md`
/// ("Authenticated `getList` drops errors and disables 401 recovery"): the
/// existing 401 test in `api_client_wire_test.dart` runs with no token, so it
/// only exercises the plaintext branch. Every real list endpoint, however, is
/// called *with* a token once onboarding completes, and the backend only
/// encrypts 2xx/3xx responses (`api_service/middleware.py`): error bodies are
/// plaintext `{"detail": ...}`.
///
/// This file locks that token-set asymmetry exactly as it behaves today:
///   * `get` (map path) wraps decryption in try/catch and falls back to
///     `_handleResponse`, so a token-set 401 still becomes an `ApiException`
///     and still fires `onUnauthorized`;
///   * `getList` decrypts *before* looking at the status code, so a plaintext
///     error body throws out of `EncryptionService.decrypt` as an opaque cast
///     error, hides the server message, and never fires `onUnauthorized` —
///     disabling silent token recovery for every list endpoint.
///
/// The broken cases are deliberate tripwires (see the UX-REVIEW entry). When
/// the fix lands, flip them to expect `ApiException` + an `onUnauthorized` call
/// and keep the correctly-behaving contrast cases as regression anchors.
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
    client.onUnauthorized = () => unauthorizedCalls++;
  });

  /// Mirrors the backend's plaintext `{"detail": ...}` error shape.
  http.StreamedResponse errorBody(int status, Object body) =>
      FakeHttp.json(status, body);

  Future<T> run<T>(Future<T> Function() body) =>
      withFakeHttp(fake, body);

  group('token-set list endpoints with a plaintext error body (tripwire)', () {
    test('a 401 on getList throws an opaque decrypt error, not ApiException, '
        'and never fires onUnauthorized', () async {
      client.setToken('jwt-expired');
      fake.handle(
        'GET',
        '/agents',
        (_) async => errorBody(401, {'detail': 'expired'}),
      );

      Object? caught;
      try {
        await run(() => client.getList('/agents'));
      } catch (e) {
        caught = e;
      }

      // Tripwire: `EncryptionService.decrypt` casts the missing "iv" key to
      // String, so a TypeError escapes before any status handling runs.
      expect(caught, isA<TypeError>());
      expect(caught, isNot(isA<ApiException>()));
      // The server's message is lost: no ApiException carries 'expired'.
      expect(caught.toString(), isNot(contains('expired')));
      // Silent token recovery is dead: the 401 callback is never reached.
      expect(unauthorizedCalls, 0);
    });

    test('a 500 on getList likewise hides the detail and skips recovery',
        () async {
      client.setToken('jwt-ok');
      fake.handle(
        'GET',
        '/providers',
        (_) async => errorBody(500, {'detail': 'db exploded'}),
      );

      Object? caught;
      try {
        await run(() => client.getList('/providers'));
      } catch (e) {
        caught = e;
      }

      expect(caught, isA<TypeError>());
      expect(caught, isNot(isA<ApiException>()));
      expect(caught.toString(), isNot(contains('db exploded')));
      expect(unauthorizedCalls, 0);
    });

    test('an encrypted payload on an error status is returned as data with no '
        'error and no recovery', () async {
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

      final result = await run(() => client.getList('/apps/all'));

      // Status codes are never inspected on the decrypt path: a 401 carrying
      // a valid AES payload is silently accepted (a single object is wrapped
      // in a list by getList).
      expect(result, [
        {'detail': 'nope'},
      ]);
      expect(unauthorizedCalls, 0);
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
