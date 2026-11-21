/// Locks the onboarding `login()` ownership contract: a standalone
/// [BackendConnectionService.login] keeps the returned JWT in memory only — it
/// is deliberately not written to secure storage (on restart the app re-logins
/// with the stored credentials) — and installs it on the attached [ApiClient]
/// (which re-derives the AES-256-GCM key and syncs the service token through
/// `onTokenChanged`). Callers never read the token back from storage.
/// `backend_service_test.dart` locks the request body but never asserts where
/// the token lands, so a regression that changed this division of
/// responsibility would go unnoticed. All storage and HTTP are in-memory
/// fakes; no plugin channel or socket is used.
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

  test('a successful login returns the token without persisting it', () async {
    await connectAnonymously();
    fake.jsonPost('/token', {'access_token': 'fresh-jwt'});

    final token = await withFakeHttp(
      fake,
      () => service.login('admin', 's3cret'),
    );

    expect(token, 'fresh-jwt');
    // The JWT stays in memory only: nothing is written to storage, so a
    // restart re-logs in with the stored credentials for a fresh token.
    expect(service.store.containsKey('token'), isFalse);
    // With no ApiClient attached there is nothing to install the token on,
    // so the service token is untouched.
    expect(service.token, isNull);
    expect(service.status, ConnectionStatus.connected);
    expect(service.error, isNull);
  });

  test('a successful login installs the token on the attached api client',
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
    expect(service.store.containsKey('token'), isFalse);
    // Installing the JWT on the ApiClient syncs the service token through
    // onTokenChanged, so the authenticated tier is ready immediately.
    expect(service.token, 'fresh-jwt');
    expect(api.token, 'fresh-jwt');
  });
}
