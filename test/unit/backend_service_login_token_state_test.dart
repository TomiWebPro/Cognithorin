/// Locks the onboarding `login()` ownership contract: a standalone
/// [BackendConnectionService.login] persists the token to storage and returns
/// it, but deliberately leaves the service's in-memory `token` and the
/// installed [ApiClient]'s token untouched. The widget layer is responsible
/// for wiring those (`ConnectContent._login` calls `backendService.setToken`
/// and `apiClient.setToken` with the returned value) — see `connect_screen.dart`.
///
/// `backend_service_test.dart` locks the persisted token and the request body
/// but never asserts `service.token` after a successful login, so a regression
/// that changed this division of responsibility would go unnoticed. All
/// storage and HTTP are in-memory fakes; no plugin channel or socket is used.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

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

  const rootBody = <String, dynamic>{
    'message': 'Cognithor backend',
    'status': 'ok',
    'version': '2.0.0',
    'timestamp': '2026-11-19T00:00:00Z',
  };

  setUp(() {
    fake = FakeHttp();
    service = _TestBackendService();
  });

  Future<void> connectAnonymously() async {
    fake.jsonGet('', rootBody);
    await withFakeHttp(
      fake,
      () => service.tryConnect('http://backend.test:4464'),
    );
  }

  test('a successful login persists the token but leaves in-memory state alone',
      () async {
    await connectAnonymously();
    fake.jsonPost('/token', {'access_token': 'fresh-jwt'});

    final token = await withFakeHttp(
      fake,
      () => service.login('admin', 's3cret'),
    );

    expect(token, 'fresh-jwt');
    expect(service.store['token'], 'fresh-jwt');
    // The returned token must be explicitly applied by the caller; login()
    // itself does not promote the service to authenticated.
    expect(service.token, isNull);
    expect(service.status, ConnectionStatus.connected);
    expect(service.error, isNull);
  });

  test('a successful login does not overwrite an installed api client token',
      () async {
    await connectAnonymously();
    final api = ApiClient();
    api.setBaseUrl('http://backend.test:4464');
    api.setToken('stale-jwt');
    service.setApiClient(api);
    fake.jsonPost('/token', {'access_token': 'fresh-jwt'});

    final token = await withFakeHttp(
      fake,
      () => service.login('admin', 's3cret'),
    );

    expect(token, 'fresh-jwt');
    expect(service.store['token'], 'fresh-jwt');
    expect(service.token, isNull);
    // Wiring the new token into the ApiClient is the caller's job; until it
    // sets it, requests would still carry the previous token.
    expect(api.token, 'stale-jwt');
  });
}
