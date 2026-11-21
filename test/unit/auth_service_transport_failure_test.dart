/// Locks the transport-failure behaviour of [AuthService] on the two auth
/// endpoints that matter most during onboarding and the identity probe:
/// `POST /token` (login) and `GET /users/me` (getUserInfo).
///
/// The http package reports an unreachable/slow backend as an
/// [http.ClientException] (socket/DNS/connection) or a [dart:async
/// TimeoutException] from `ApiClient`'s `.timeout(_timeout)` wrapper. The
/// merged `authenticate()`/`getUserInfo()` catch both alongside ApiException
/// and honour their documented failure values instead of letting them escape:
///
///   * a transport failure during login reports `false` (via `null` from
///     `authenticate`), with no token installed;
///   * a transport failure during the identity probe reports `null`.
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

  group('login transport failures report false', () {
    test('a ClientException is swallowed and leaves the client unauthenticated',
        () async {
      fake.handle(
        'POST',
        '/token',
        (_) async => throw http.ClientException('socket closed'),
      );

      final result = await withFakeHttp(
        fake,
        () => auth.login('admin', 'pw'),
      );

      // No partial auth state is installed even though the call failed.
      expect(result, isFalse);
      expect(client.token, isNull);
      expect(auth.isLoggedIn, isFalse);
    });

    test('a TimeoutException is swallowed and leaves the client unauthenticated',
        () async {
      fake.handle(
        'POST',
        '/token',
        (_) async => throw TimeoutException('backend timed out'),
      );

      final result = await withFakeHttp(
        fake,
        () => auth.login('admin', 'pw'),
      );

      expect(result, isFalse);
      expect(client.token, isNull);
      expect(auth.isLoggedIn, isFalse);
    });
  });

  group('getUserInfo transport failures report null', () {
    test('a ClientException returns null instead of propagating', () async {
      fake.handle(
        'GET',
        '/users/me',
        (_) async => throw http.ClientException('no route to host'),
      );

      final result = await withFakeHttp(fake, () => auth.getUserInfo());

      expect(result, isNull);
    });

    test('a TimeoutException returns null instead of propagating', () async {
      fake.handle(
        'GET',
        '/users/me',
        (_) async => throw TimeoutException('probe timed out'),
      );

      final result = await withFakeHttp(fake, () => auth.getUserInfo());

      expect(result, isNull);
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
