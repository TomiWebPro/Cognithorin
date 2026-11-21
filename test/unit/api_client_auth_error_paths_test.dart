/// Locks the *authenticated* error path of [ApiClient] — a critical flow that
/// had zero coverage. Every existing error test ran with no token, so it went
/// through the plaintext `_handleResponse` / `_handleListResponse` fallbacks.
/// Once `setToken` is called `_derivedKey` is non-null and the two request
/// kinds diverge:
///
///   * `get` (map) decrypts inside `_decryptResponse`, whose try/catch falls
///     back to `_handleResponse`. A plaintext `{'detail': ...}` error body is
///     therefore still turned into an `ApiException`, and a 401 still fires
///     `onUnauthorized` (so automatic token recovery works).
///   * `getList` decrypts *before* looking at the status code and has no
///     try/catch. A plaintext error body has no `iv`/`data`, so the null-`iv`
///     cast throws a [TypeError] and `onUnauthorized` is never fired — token
///     recovery is dead for every list endpoint when the token expires.
///
/// This is a known app bug (UX-REVIEW.md, "Authenticated `getList` drops errors
/// and disables 401 recovery"). These tests lock the current observable
/// contract so a fix is forced to make the two paths symmetric again. When it
/// lands, flip the two `getList` assertions to `ApiException` and one
/// unauthorized call, as noted in that entry.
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
      client.onUnauthorized = () => unauthorizedCalls++;
      fake.handle('GET', '/map401', (_) async => plainError(401, 'expired'));

      await expectLater(
        withFakeHttp(fake, () => client.get('/map401')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)),
      );

      expect(unauthorizedCalls, 1);
    });
  });

  group('authenticated list (getList) error path — known broken contract', () {
    test('a 500 plaintext error throws a decrypt cast, not an ApiException',
        () async {
      fake.handle('GET', '/list500', (_) async => plainError(500, 'boom'));

      // Not merely a different message: the error never becomes an
      // ApiException at all. Callers cannot read `statusCode`/`message`, and
      // the type leak is the observable symptom of the missing status check.
      await expectLater(
        withFakeHttp(fake, () => client.getList('/list500')),
        throwsA(isA<TypeError>()),
      );
    });

    test('a 401 plaintext error never fires onUnauthorized (recovery dead)',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = () => unauthorizedCalls++;
      fake.handle('GET', '/list401', (_) async => plainError(401, 'expired'));

      await expectLater(
        withFakeHttp(fake, () => client.getList('/list401')),
        throwsA(isA<TypeError>()),
      );

      // Contrast with the map path above: the same 401 would have triggered
      // recovery there. Here BackendConnectionService never learns the token
      // expired, so every list endpoint stays broken until a manual logout.
      expect(unauthorizedCalls, 0);
    });
  });
}
