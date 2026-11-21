/// Tripwire for the one unbounded network call in [BackendConnectionService].
/// `tryConnect` (root + authenticated identity), `_checkHealth` and
/// `_tryRecover` are all wrapped in 3- or 5-second `Future.timeout` guards, but
/// `login()`'s `POST /token` is not. `ConnectContent._login` awaits it directly,
/// so a backend that accepts the TCP connection and then stalls leaves the
/// Login button on "Logging in..." forever.
///
/// The existing `backend_service_timeout_contracts_test.dart` covers stalled
/// root, `/users/me` and `/health` calls and even states in its doc comment
/// that every call is bounded — but never exercises `POST /token`. This test
/// supplies a never-completing fake response and advances fake time well past
/// the 5-second budget used everywhere else; no real sleep or socket is used.
/// Once `login()` gains a timeout, invert the `completed` expectation.
library;

import 'dart:async';

import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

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
  Future<void> clearCredentials() async => store.clear();
}

void main() {
  late FakeHttp fake;
  late _TestBackendService service;

  const url = 'http://backend.test:4464';

  setUp(() {
    fake = FakeHttp();
    service = _TestBackendService();
  });

  tearDown(() => service.stopMonitoring());

  testWidgets('a stalled login POST /token never times out', (tester) async {
    fake.jsonGet('', <String, dynamic>{
      'message': 'Cognithor backend',
      'status': 'ok',
      'version': '2.0.0',
      'timestamp': '2026-11-20T00:00:00Z',
    });
    await withFakeHttp(fake, () => service.tryConnect(url));

    final never = Completer<http.StreamedResponse>();
    fake.handle('POST', '/token', (_) => never.future);

    var completed = false;
    late Future<String?> login;
    await withFakeHttp(fake, () async {
      login = service.login('admin', 'pw');
      login.then((_) => completed = true);
      // Well beyond the 5s bound used by tryConnect / _tryRecover.
      await tester.pump(const Duration(seconds: 30));
    });

    expect(fake.callCount('POST', '/token'), 1);
    expect(completed, isFalse,
        reason: 'login() has no timeout: a stalled /token hangs the Login flow');
    expect(service.store.containsKey('token'), isFalse);

    // Release the fake so no dangling future remains after the test.
    never.complete(FakeHttp.json(200, <String, dynamic>{'access_token': 'late'}));
    await withFakeHttp(fake, () => login);
    expect(await login, 'late');
  });
}
