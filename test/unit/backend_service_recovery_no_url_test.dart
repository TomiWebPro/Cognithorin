/// Locks the fail-closed guard in [_BackendConnectionService.tryRecover]: a 401
/// recovery callback must not issue any request when credentials are saved but
/// the service was never connected (so it has no `_currentUrl`).
///
/// `backend_service_test.dart` covers the *credentials-missing* half of the
/// guard (URL present), and `backend_service_recovery_failures_test.dart` covers
/// 200-without-token and transport errors — but its `connectedClient()` helper
/// always calls `tryConnect()` first, so the `_currentUrl == null` half is never
/// exercised. This test drives the fire-and-forget `onUnauthorized` recovery
/// chain via the notifier gate used elsewhere, with in-memory storage and HTTP.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';
import '../helpers/notify_gate.dart';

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
  late _TestBackendService service;

  setUp(() {
    fake = FakeHttp();
    service = _TestBackendService();
  });

  test('saved credentials without a current URL fail closed on 401 recovery',
      () async {
    await service.saveCredentials('admin', 'pw');
    final api = ApiClient();
    api.setToken('stale-jwt');
    // Deliberately do NOT call tryConnect: _currentUrl stays null even though
    // credentials are present. The 200 token route is armed to prove no call.
    fake.jsonPost('/token', {'access_token': 'should-not-be-requested'});
    service.setApiClient(api);

    final settled = waitForNotifier(
      service,
      () => service.status == ConnectionStatus.disconnected &&
          service.error == 'Authentication failed',
    );

    withFakeHttp(fake, () => api.onUnauthorized!.call());
    await settled;

    expect(fake.callCount('POST', '/token'), 0);
    expect(fake.requests, isEmpty);
    // The stale API-client token and the service's own token are untouched.
    expect(api.token, 'stale-jwt');
    expect(service.token, isNull);
    expect(service.store.containsKey('token'), isFalse);
    expect(service.status, ConnectionStatus.disconnected);
    expect(service.error, 'Authentication failed');
  });
}
