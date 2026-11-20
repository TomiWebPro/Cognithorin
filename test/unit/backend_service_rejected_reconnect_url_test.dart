/// Locks the real (buggy) URL state left behind by a *rejected*
/// [BackendConnectionService.tryConnect]: the candidate URL is written to
/// `_currentUrl` before any I/O and is never restored on any failure branch.
///
/// `backend_service_test.dart` asserts `error`/`status` for every failure but
/// never checks `currentUrl`, and `backend_service_recovery_no_url_test.dart`
/// only covers the "never connected" case. A Settings → Reconnect that the
/// backend refuses therefore leaves `currentUrl` naming a backend that was
/// never committed, while `isConnected` is false — the exact mismatch that
/// makes the UI, health monitor and 401 recovery read the wrong host. This is
/// filed in UX-REVIEW.md ("A rejected reconnect leaves currentUrl at the
/// refused candidate"); these tests lock the observable state until it is
/// fixed, and should then be inverted to expect the old committed URL.
library;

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

  Future<bool> connect(String url, {String? username, String? password}) =>
      withFakeHttp(
        fake,
        () => service.tryConnect(url, username: username, password: password),
      );

  test('a refused root probe leaves currentUrl at the rejected candidate',
      () async {
    fake.jsonGet('', rootBody);
    expect(await connect('http://old.backend:4464'), isTrue);
    expect(service.currentUrl, 'http://old.backend:4464');

    // The candidate refuses the root probe. No session is committed to it.
    fake.jsonGet('', {'detail': 'down'}, statusCode: 503);
    expect(await connect('http://new.backend:4464'), isFalse);

    expect(service.status, ConnectionStatus.failed);
    expect(service.error, 'Server returned status 503');
    expect(service.isConnected, isFalse);
    // The failure branch sets status/error but never clears `_backendInfo`, so
    // the previous session's "Connected" card details survive the rejection.
    expect(service.backendInfo!.version, '2.0.0');
    // The old session's URL is gone even though the reconnect never succeeded.
    expect(service.currentUrl, 'http://new.backend:4464');
  });

  test('a rejected authenticated channel also leaves currentUrl at the '
      'candidate', () async {
    fake.jsonGet('', rootBody);
    expect(await connect('http://old.backend:4464'), isTrue);

    // Root and token succeed, but the authenticated identity probe is refused.
    fake.jsonPost('/token', {'access_token': 'jwt-ok'});
    fake.jsonGet('/users/me', {'detail': 'forbidden'}, statusCode: 403);
    expect(
      await connect(
        'http://new.backend:4465',
        username: 'admin',
        password: 'pw',
      ),
      isFalse,
    );

    expect(service.status, ConnectionStatus.failed);
    expect(service.error, 'Authenticated channel not available');
    expect(service.isConnected, isFalse);
    expect(service.currentUrl, 'http://new.backend:4465');
  });
}
