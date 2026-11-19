/// Failure-path coverage for [BackendConnectionService]'s 401 recovery that
/// the existing recovery tests stop short of.
///
/// `backend_service_test.dart` locks a successful re-login, missing saved
/// credentials and a rejected `/token`, while `backend_service_health_test.dart`
/// adds a failed post-recovery `/users/me` probe. Two `_tryRecover` branches
/// remain unhit: a 200 `/token` whose body has no `access_token`, and a
/// transport exception while issuing the recovery request. Both must fail
/// closed — keep the stale client token, skip the follow-up probe, leave the
/// service disconnected with `'Authentication failed'` — rather than throw or
/// silently mark the connection healthy. All storage and HTTP are in-memory
/// fakes; no plugin channel or socket is used.
library;

import 'dart:async';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class TestBackendService extends BackendConnectionService {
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
  late TestBackendService service;

  const rootBody = <String, dynamic>{
    'message': 'Cognithor backend',
    'status': 'ok',
    'version': '2.0.0',
    'timestamp': '2026-11-19T00:00:00Z',
  };

  setUp(() {
    fake = FakeHttp();
    service = TestBackendService();
  });

  /// Connects anonymously, seeds credentials and installs an ApiClient with a
  /// stale token wired to the service's `onUnauthorized` recovery callback.
  Future<ApiClient> connectedClient() async {
    await service.saveCredentials('admin', 'pw');
    fake.jsonGet('', rootBody);
    await withFakeHttp(
      fake,
      () => service.tryConnect('http://backend.test:4464'),
    );
    final api = ApiClient();
    api.setBaseUrl('http://backend.test:4464');
    api.setToken('old-jwt');
    service.setApiClient(api);
    return api;
  }

  /// Fires `onUnauthorized` and waits for the failure notification from the
  /// callback's `_tryRecover().then(...)` chain.
  Future<void> recoverAndSettle(ApiClient api) async {
    final done = Completer<void>();
    service.addListener(() {
      if (!done.isCompleted && service.error == 'Authentication failed') {
        done.complete();
      }
    });

    withFakeHttp(fake, () => api.onUnauthorized!.call());
    await done.future.timeout(const Duration(seconds: 2));
  }

  test('a 200 token response with no access_token fails closed', () async {
    final api = await connectedClient();
    // A 200 with the wrong shape (e.g. a proxy's JSON envelope) must not be
    // mistaken for a token: _tryRecover returns false at the `newToken == null`
    // guard, before saving anything or probing /users/me.
    fake.jsonPost('/token', {'detail': 'no token here'});

    await recoverAndSettle(api);

    expect(fake.callCount('POST', '/token'), 1);
    expect(fake.callCount('GET', '/users/me'), 0);
    expect(service.token, isNull);
    expect(api.token, 'old-jwt');
    expect(service.store.containsKey('token'), isFalse);
    expect(service.status, ConnectionStatus.disconnected);
    expect(service.error, 'Authentication failed');
  });

  test('a transport error during the recovery request fails gracefully',
      () async {
    final api = await connectedClient();
    fake.handle('POST', '/token', (_) async {
      throw StateError('recovery socket closed');
    });

    await recoverAndSettle(api);

    expect(fake.callCount('POST', '/token'), 1);
    expect(fake.callCount('GET', '/users/me'), 0);
    expect(service.token, isNull);
    expect(api.token, 'old-jwt');
    expect(service.store.containsKey('token'), isFalse);
    expect(service.status, ConnectionStatus.disconnected);
    expect(service.error, 'Authentication failed');
  });
}
