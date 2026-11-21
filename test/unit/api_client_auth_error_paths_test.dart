/// Locks the *authenticated* error path of [ApiClient].
///
/// Every existing error test ran with no token, so it went through the
/// plaintext `_handleResponse` / `_handleListResponse` fallbacks. Once
/// `setToken` is called `_derivedKey` is non-null and the two request kinds
/// used to diverge:
///
///   * `get` (map) decrypts inside `_decryptResponse`, whose try/catch falls
///     back to `_handleResponse`. A plaintext `{'detail': ...}` error body is
///     therefore still turned into an `ApiException`, and a 401 still fires
///     `onUnauthorized` (so automatic token recovery works).
///   * `getList` used to decrypt *before* looking at the status code and had
///     no try/catch. A plaintext error body threw a [TypeError] and
///     `onUnauthorized` was never fired — token recovery was dead for every
///     list endpoint when the token expired (UX-REVIEW.md, "Authenticated
///     `getList` drops errors and disables 401 recovery").
///
/// The merged client checks the status code before decrypting and falls back
/// to `_handleListResponse` for non-envelope bodies, so both paths now turn
/// a plaintext error into an `ApiException` and fire `onUnauthorized` on a
/// 401. These tests lock that symmetric contract.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// A backend error response: JSON with a `detail` but none of the `iv`/`data`
/// fields an encrypted payload would carry. `FakeHttp.json` cannot express a
/// non-200 status with a custom reason phrase, so build the response directly.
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
    // The whole point of this file: a set token gives the client a derived key,
    // which routes both request kinds through their decrypt-first branches.
    client.setToken('jwt-abc');
  });

  group('authenticated map (get) error path — safe fallback', () {
    test('a 500 plaintext error still yields an ApiException with the detail',
        () async {
      fake.handle('GET', '/map500', (_) async => plainError(500, 'boom'));

      await expectLater(
        withFakeHttp(fake, () => client.get('/map500')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 500)
            .having((e) => e.message, 'message', 'boom')),
      );
    });

    test('a 401 plaintext error fires onUnauthorized so recovery can run',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      fake.handle('GET', '/map401', (_) async => plainError(401, 'expired'));

      await expectLater(
        withFakeHttp(fake, () => client.get('/map401')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)),
      );

      expect(unauthorizedCalls, 1);
    });
  });

  group('authenticated list (getList) error path — symmetric with get', () {
    test('a 500 plaintext error yields an ApiException with the detail',
        () async {
      fake.handle('GET', '/list500', (_) async => plainError(500, 'boom'));

      await expectLater(
        withFakeHttp(fake, () => client.getList('/list500')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 500)
            .having((e) => e.message, 'message', 'boom')),
      );
    });

    test('a 401 plaintext error fires onUnauthorized so recovery can run',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      fake.handle('GET', '/list401', (_) async => plainError(401, 'expired'));

      await expectLater(
        withFakeHttp(fake, () => client.getList('/list401')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)
            .having((e) => e.message, 'message', 'expired')),
      );

      // The same 401 fires recovery here just like on the map path above, so
      // BackendConnectionService learns the token expired.
      expect(unauthorizedCalls, 1);
    });
  });
}
