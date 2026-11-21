/// Locks the transport-failure behaviour of [AuthService] on the two auth
/// endpoints that matter most during onboarding and the identity probe:
/// `POST /token` (login) and `GET /users/me` (getUserInfo).
///
/// Both methods only catch [ApiException] (an HTTP-level rejection). The http
/// package reports an unreachable/slow backend differently — as an
/// [http.ClientException] (socket/DNS/connection) or a [dart:async
/// TimeoutException] from `ApiClient`'s `.timeout(_timeout)` wrapper. Those
/// are *not* ApiExceptions, so in this branch they escape uncaught:
///
///   * a transport failure during login throws out of `login()` instead of
///     returning `false`, with no token installed;
///   * a transport failure during the identity probe throws out of
///     `getUserInfo()` instead of returning `null`.
///
/// This is a known app bug (UX-REVIEW.md, "AuthService transport failures
/// escape login and the identity probe"). A fix already exists on the sibling
/// `build/fe-api` branch (commits `6b71eb2` and `c412d69`), which adds
/// `on TimeoutException` / `on http.ClientException` branches returning
/// `false`/`null`, and is awaiting merge into this branch. These tests lock the
/// current observable contract so the fix is forced to make the two methods
/// honour their documented "failure value on any network error" behaviour.
/// When it lands, flip the four `throwsA` expectations to `false`/`null`.
library;

import 'dart:async';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient client;
  late AuthService auth;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
    auth = AuthService(client);
  });

  group('login transport failures escape (known bug)', () {
    test('a ClientException propagates and leaves the client unauthenticated',
        () async {
      fake.handle(
        'POST',
        '/token',
        (_) async => throw http.ClientException('socket closed'),
      );

      await expectLater(
        withFakeHttp(fake, () => auth.login('admin', 'pw')),
        throwsA(isA<http.ClientException>()),
      );

      // No partial auth state is installed even though the call threw.
      expect(client.token, isNull);
      expect(auth.isLoggedIn, isFalse);
    });

    test('a TimeoutException propagates and leaves the client unauthenticated',
        () async {
      fake.handle(
        'POST',
        '/token',
        (_) async => throw TimeoutException('backend timed out'),
      );

      await expectLater(
        withFakeHttp(fake, () => auth.login('admin', 'pw')),
        throwsA(isA<TimeoutException>()),
      );

      expect(client.token, isNull);
      expect(auth.isLoggedIn, isFalse);
    });
  });

  group('getUserInfo transport failures escape (known bug)', () {
    test('a ClientException propagates instead of returning null', () async {
      fake.handle(
        'GET',
        '/users/me',
        (_) async => throw http.ClientException('no route to host'),
      );

      await expectLater(
        withFakeHttp(fake, () => auth.getUserInfo()),
        throwsA(isA<http.ClientException>()),
      );
    });

    test('a TimeoutException propagates instead of returning null', () async {
      fake.handle(
        'GET',
        '/users/me',
        (_) async => throw TimeoutException('probe timed out'),
      );

      await expectLater(
        withFakeHttp(fake, () => auth.getUserInfo()),
        throwsA(isA<TimeoutException>()),
      );
    });
  });

  group('HTTP-level rejections are still collapsed to failure values', () {
    test('a 401 from login is swallowed and reported as false', () async {
      fake.jsonPost(
        '/token',
        {'detail': 'Bad credentials'},
        statusCode: 401,
      );

      final result = await withFakeHttp(
        fake,
        () => auth.login('admin', 'bad'),
      );

      expect(result, isFalse);
      expect(client.token, isNull);
    });

    test('a 500 from getUserInfo is swallowed and reported as null', () async {
      fake.jsonGet('/users/me', {'detail': 'no'}, statusCode: 500);

      final result = await withFakeHttp(fake, () => auth.getUserInfo());

      expect(result, isNull);
    });
  });
}
