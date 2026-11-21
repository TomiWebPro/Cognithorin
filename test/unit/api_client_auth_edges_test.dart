/// Hermetic coverage for ApiClient behaviour that only appears once a token is
/// set. The existing wire tests exercise error/header paths with no token, so
/// the authenticated fallbacks below were unasserted even though every live
/// request is authenticated:
///   * `_decryptResponse` catches a failed decrypt and falls back to
///     `_handleResponse` — this is what keeps `onUnauthorized` (and therefore
///     BackendConnectionService's token recovery) alive for map endpoints.
///   * replacing a token re-derives the AES key and re-encrypts bodies;
///     clearing it drops encryption and the bearer header again.
///   * error-message fallbacks when `detail` is absent or the wrong type.
///
/// All traffic goes through [FakeHttp]; no socket, plugin channel or real
/// timer is touched. See UX-REVIEW.md for the *list* endpoint counterpart,
/// whose token-set error path is a known app bug and is deliberately not
/// locked here.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Builds a raw streamed response so tests control the reason phrase and
/// content type (FakeJson.json always supplies a JSON content type).
http.StreamedResponse raw(
  int status,
  Object body, {
  String? reasonPhrase,
}) =>
    http.StreamedResponse(
      http.ByteStream.fromBytes(utf8.encode(body is String ? body : jsonEncode(body))),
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

  http.Request lastRequest() => fake.requests.last as http.Request;
  Map<String, dynamic> lastBody() =>
      jsonDecode(lastRequest().body) as Map<String, dynamic>;

  group('authenticated get() error recovery', () {
    test('a 401 plaintext error with a token set still fires onUnauthorized',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      client.setToken('jwt-1');
      fake.handle(
        'GET',
        '/secure401',
        (_) async => raw(401, {'detail': 'token expired'}),
      );

      await expectLater(
        withFakeHttp(fake, () => client.get('/secure401')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)
            .having((e) => e.message, 'message', 'token expired')),
      );

      // A plaintext error cannot be decrypted, but the try/catch in
      // _decryptResponse must fall through to _handleResponse so the 401
      // recovery callback still runs for a real, authenticated request.
      expect(unauthorizedCalls, 1);
    });

    test('a 500 plaintext error with a token set surfaces the server detail',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      client.setToken('jwt-1');
      fake.handle(
        'GET',
        '/secure500',
        (_) async => raw(500, {'detail': 'database down'}),
      );

      await expectLater(
        withFakeHttp(fake, () => client.get('/secure500')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 500)
            .having((e) => e.message, 'message', 'database down')),
      );

      expect(unauthorizedCalls, 0);
    });

    test('a token set on an empty error body still fires onUnauthorized',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      client.setToken('jwt-1');
      fake.handle('GET', '/empty401', (_) async => http.StreamedResponse(
            http.ByteStream.fromBytes(<int>[]),
            401,
          ));

      await expectLater(
        withFakeHttp(fake, () => client.get('/empty401')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)
            .having((e) => e.message, 'message', 'Unknown error')),
      );

      expect(unauthorizedCalls, 1);
    });
  });

  group('error message fallbacks', () {
    test('a non-string detail is stringified instead of falling back',
        () async {
      fake.handle(
        'GET',
        '/list-detail',
        (_) async => raw(
          400,
          {'detail': ['bad', 'request']},
          reasonPhrase: 'Bad Request',
        ),
      );

      // FastAPI serialises request-validation errors as a *list* of
      // `{loc, msg, type}` objects whose messages are joined; a detail list
      // that is not shaped that way stringifies instead of throwing the
      // `as String?` cast that used to hide the real error.
      await expectLater(
        withFakeHttp(fake, () => client.get('/list-detail')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 400)
            .having((e) => e.message, 'message', '[bad, request]')),
      );
    });

    test('a JSON error with no detail and no reason phrase reports Unknown error',
        () async {
      fake.handle(
        'GET',
        '/nodetail',
        (_) async => raw(418, {'message': 'teapot'}),
      );

      await expectLater(
        withFakeHttp(fake, () => client.get('/nodetail')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 418)
            .having((e) => e.message, 'message', 'Unknown error')),
      );
    });
  });

  group('token lifecycle on the wire', () {
    test('replacing the token re-derives the key and encrypts with the new one',
        () async {
      client.setToken('first-token');
      final firstKey = Uint8List.fromList(client.derivedKey!);
      client.setToken('second-token');
      final secondKey = client.derivedKey!;

      expect(secondKey, isNot(firstKey));

      fake.jsonPost('/secure', {'ok': true});
      await withFakeHttp(
        fake,
        () => client.post('/secure', body: {'secret': 'value'}),
      );

      final sent = lastBody();
      expect(sent.keys, {'iv', 'data'});
      // The body decrypts with the current key and not with the old one.
      expect(
        EncryptionService.decrypt(Map<String, dynamic>.from(sent), secondKey),
        '{"secret":"value"}',
      );
      expect(
        () => EncryptionService.decrypt(
          Map<String, dynamic>.from(sent),
          firstKey,
        ),
        throwsA(anything),
      );
    });

    test('clearing the token drops the bearer header and stops encryption',
        () async {
      client.setToken('jwt-1');
      client.setToken(null);
      fake.jsonPost('/plain', {'ok': true});

      await withFakeHttp(
        fake,
        () => client.post('/plain', body: {'secret': 'value'}),
      );

      expect(lastRequest().headers.containsKey('Authorization'), isFalse);
      expect(lastBody(), {'secret': 'value'});
      expect(lastRequest().body, isNot(contains('iv')));
    });

    test('post with no body sends an empty body but keeps the bearer header',
        () async {
      client.setToken('jwt-1');
      fake.jsonPost('/ping', {'ok': true});

      await withFakeHttp(fake, () => client.post('/ping'));

      expect(lastRequest().headers['Authorization'], 'Bearer jwt-1');
      expect(lastRequest().body, isEmpty);
    });
  });

  group('encrypted response fidelity', () {
    test('get preserves nested lists, nulls and booleans after decryption',
        () async {
      client.setToken('jwt-1');
      final payload = {
        'nested': {'a': 1, 'b': 'two'},
        'rows': [1, 'two', null, true],
        'flag': false,
      };
      final encrypted = EncryptionService.encrypt(
        jsonEncode(payload),
        client.derivedKey!,
      );
      fake.jsonGet('/complex', encrypted);

      final result = await withFakeHttp(fake, () => client.get('/complex'));

      expect(result, payload);
    });
  });
}
