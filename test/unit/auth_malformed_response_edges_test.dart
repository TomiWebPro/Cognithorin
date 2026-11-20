/// Locks what happens when the two auth endpoints answer 200 with a body that
/// is *well-formed JSON but the wrong shape/type* — the edges just past the
/// transport failures already covered in `auth_service_transport_failure_test.dart`.
///
/// Three distinct observable contracts are exercised here:
///
///   * `AuthService.login` casts `access_token as String?` but only catches
///     `ApiException`, so a numeric/boolean/list/object token escapes as an
///     uncaught `TypeError` (with no token installed on the client);
///   * `AuthService.getUserInfo` only catches `ApiException` too, so a 200 body
///     that is not a JSON object makes `ApiClient.get`'s `as Map<String,dynamic>`
///     cast escape as a `TypeError` instead of returning `null`;
///   * `BackendConnectionService.login` performs the same token cast *inside* a
///     broad `catch (_)`, so the identical malformed payload is swallowed into
///     a `null` return with no token persisted — no error reaches the caller.
///
/// These are known app bugs (UX-REVIEW.md, "Malformed auth response bodies have
/// inconsistent cast edges"). Fixing them must update these tripwires, not
/// delete them: the point is to force the three methods to honour their
/// documented failure values (`false` / `null` / `null`) for *any* bad body.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/auth_service.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// In-memory secure-storage backend, mirroring the fake used by the other
/// BackendConnectionService unit tests (kept local so this file stands alone).
class _TestBackendService extends BackendConnectionService {
  final Map<String, String> store = {};

  @override
  Future<void> saveCredentials(String username, String password) async {
    store['username'] = username;
    store['password'] = password;
  }

  @override
  Future<(String?, String?)> loadCredentials() async =>
      (store['username'], store['password']);

  @override
  Future<void> saveToken(String token) async => store['token'] = token;

  @override
  Future<String?> loadToken() async => store['token'];

  @override
  Future<void> clearCredentials() async {
    store.remove('username');
    store.remove('password');
    store.remove('token');
  }
}

void main() {
  late FakeHttp fake;
  late ApiClient client;
  late AuthService auth;
  late _TestBackendService backend;

  const rootBody = <String, dynamic>{
    'message': 'Cognithor backend',
    'status': 'ok',
    'version': '2.0.0',
    'timestamp': '2026-11-19T00:00:00Z',
  };

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
    auth = AuthService(client);
    backend = _TestBackendService();
  });

  tearDown(() => backend.stopMonitoring());

  /// Establishes a connected backend session so `BackendConnectionService.login`
  /// has a URL to POST to (login is a no-op when `_currentUrl` is null).
  Future<void> connectBackend() async {
    fake.jsonGet('', rootBody);
    await withFakeHttp(
      fake,
      () => backend.tryConnect('http://backend.test:4464'),
    );
  }

  group('AuthService.login — wrong-typed access_token escapes (known bug)', () {
    // Every non-String runtime type makes `response['access_token'] as String?`
    // throw. The `on ApiException` clause does not catch an Error, so it
    // propagates out of login() with the client left unauthenticated.
    for (final entry in <String, Object>{
      'number': 123,
      'boolean': true,
      'list': <String>['x'],
      'object': <String, dynamic>{'token': 'x'},
    }.entries) {
      test('when access_token has the ${entry.key} type, login throws TypeError '
          'and installs no token', () async {
        fake.jsonPost('/token', {'access_token': entry.value});

        await expectLater(
          withFakeHttp(fake, () => auth.login('admin', 'pw')),
          throwsA(isA<TypeError>()),
        );

        expect(client.token, isNull);
        expect(auth.isLoggedIn, isFalse);
        expect(fake.callCount('POST', '/token'), 1);
      });
    }

    test('contrast: a null token still returns false (no throw)', () async {
      fake.jsonPost('/token', {'access_token': null});

      final result = await withFakeHttp(
        fake,
        () => auth.login('admin', 'pw'),
      );

      expect(result, isFalse);
      expect(client.token, isNull);
    });
  });

  group('AuthService.getUserInfo — non-object 200 body escapes (known bug)', () {
    // ApiClient.get casts the decoded body to Map<String, dynamic>. A JSON
    // array/number/string satisfies HTTP 200 but fails that cast, and the Error
    // is not an ApiException, so it escapes getUserInfo() instead of null.
    for (final entry in <String, Object>{
      // FakeHttp writes String bodies verbatim, so this literal is itself a
      // JSON string token — jsonDecode yields a Dart String, not a Map.
      'json string': '"admin"',
      'json number': 42,
      'json array': <dynamic>[1, 2],
    }.entries) {
      test('when the identity body is ${entry.key}-typed, getUserInfo throws '
          'TypeError', () async {
        fake.jsonGet('/users/me', entry.value);

        await expectLater(
          withFakeHttp(fake, () => auth.getUserInfo()),
          throwsA(isA<TypeError>()),
        );
      });
    }

    test('contrast: an HTTP 401 with a non-object body still returns null',
        () async {
      fake.jsonGet('/users/me', <dynamic>[1, 2], statusCode: 401);
      var unauthorizedCalls = 0;
      client.onUnauthorized = () => unauthorizedCalls++;

      final result = await withFakeHttp(fake, () => auth.getUserInfo());

      expect(result, isNull);
      expect(unauthorizedCalls, 1);
    });
  });

  group('BackendConnectionService.login — wrong-typed token swallowed', () {
    for (final entry in <String, Object>{
      'number': 123,
      'list': <String>['x'],
    }.entries) {
      test('when access_token has the ${entry.key} type, login returns null and '
          'persists nothing (known bug)', () async {
        await connectBackend();
        fake.jsonPost('/token', {'access_token': entry.value});

        final token = await withFakeHttp(
          fake,
          () => backend.login('admin', 'pw'),
        );

        expect(token, isNull);
        expect(backend.store.containsKey('token'), isFalse);
        expect(backend.status, ConnectionStatus.connected);
        expect(fake.callCount('POST', '/token'), 1);
      });
    }
  });

  test('the same malformed token throws from AuthService.login but is '
      'swallowed by BackendConnectionService.login', () async {
    await connectBackend();
    fake.jsonPost('/token', {'access_token': 123});

    await expectLater(
      withFakeHttp(fake, () => auth.login('admin', 'pw')),
      throwsA(isA<TypeError>()),
    );
    expect(client.token, isNull);

    final backendToken = await withFakeHttp(
      fake,
      () => backend.login('admin', 'pw'),
    );
    expect(backendToken, isNull);
    expect(backend.store.containsKey('token'), isFalse);
  });
}
