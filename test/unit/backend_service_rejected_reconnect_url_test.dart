/// Regression coverage for transactional [BackendConnectionService.tryConnect].
///
/// A rejected reconnect must leave the previously committed URL, backend info,
/// service token and attached ApiClient token untouched. Candidate JWTs are
/// staged until `/users/me` accepts them, so a failed attempt can neither
/// corrupt the live session nor expose one backend's token to another.
library;

import 'dart:async';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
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

  test('a refused root probe restores the committed session', () async {
    fake.jsonGet('', rootBody);
    expect(await connect('http://old.backend:4464'), isTrue);
    final oldInfo = service.backendInfo;

    // The candidate refuses the root probe. No session is committed to it.
    fake.jsonGet('', {'detail': 'down'}, statusCode: 503);
    expect(await connect('http://new.backend:4464'), isFalse);

    expect(service.status, ConnectionStatus.failed);
    expect(service.error, 'Server returned status 503');
    expect(service.isConnected, isFalse);
    expect(service.currentUrl, 'http://old.backend:4464');
    expect(service.backendInfo, same(oldInfo));
  });

  test(
    'a rejected authenticated channel restores URL, info and both tokens',
    () async {
      fake.jsonGet('', rootBody);
      expect(await connect('http://old.backend:4464'), isTrue);
      final oldInfo = service.backendInfo;
      service.setToken('old-jwt');
      final api = ApiClient(baseUrl: 'http://old.backend:4464')
        ..setToken('old-jwt');
      service.setApiClient(api);

      // Root and token succeed, but the authenticated identity probe is refused.
      fake.jsonGet('', rootBody);
      fake.jsonPost('/token', {'access_token': 'candidate-jwt'});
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
      expect(service.currentUrl, 'http://old.backend:4464');
      expect(service.backendInfo, same(oldInfo));
      expect(service.token, 'old-jwt');
      expect(api.baseUrl, 'http://old.backend:4464');
      expect(api.token, 'old-jwt');
    },
  );

  testWidgets(
    'a candidate JWT stays staged until identity verification succeeds',
    (tester) async {
      fake.jsonGet('', rootBody);
      expect(await connect('http://old.backend:4464'), isTrue);
      service.setToken('old-jwt');
      final api = ApiClient(baseUrl: 'http://old.backend:4464')
        ..setToken('old-jwt');
      service.setApiClient(api);

      fake.jsonGet('', rootBody);
      fake.jsonPost('/token', {'access_token': 'candidate-jwt'});
      final identity = Completer<http.StreamedResponse>();
      fake.handle('GET', '/users/me', (_) => identity.future);

      final pending = withFakeHttp(
        fake,
        () => service.tryConnect(
          'http://new.backend:4464',
          username: 'admin',
          password: 'pw',
        ),
      );
      await tester.pump();

      expect(service.status, ConnectionStatus.connecting);
      expect(service.token, 'old-jwt');
      expect(api.token, 'old-jwt');

      identity.complete(FakeHttp.json(200, {'username': 'admin'}));
      expect(await pending, isTrue);

      expect(service.currentUrl, 'http://new.backend:4464');
      expect(service.token, 'candidate-jwt');
      // The caller owns the base-URL/token hand-off. Installing the candidate
      // token before moving the base URL would send it to the previous backend.
      expect(api.baseUrl, 'http://old.backend:4464');
      expect(api.token, 'old-jwt');

      // The service has committed the candidate, but the caller has not moved
      // the ApiClient yet. Monitoring must not mix the two sessions.
      final healthCalls = fake.callCount('GET', '/health');
      final identityCalls = fake.callCount('GET', '/users/me');
      service.startMonitoring();
      await tester.pump(const Duration(seconds: 5));
      service.stopMonitoring();
      expect(fake.callCount('GET', '/health'), healthCalls);
      expect(fake.callCount('GET', '/users/me'), identityCalls);
      expect(service.status, ConnectionStatus.connected);
    },
  );

  testWidgets('health monitoring skips an uncommitted connection candidate', (
    tester,
  ) async {
    fake.jsonGet('', rootBody);
    expect(await connect('http://old.backend:4464'), isTrue);
    service.setToken('old-jwt');
    final api = ApiClient(baseUrl: 'http://old.backend:4464')
      ..setToken('old-jwt');
    service.setApiClient(api);

    final root = Completer<http.StreamedResponse>();
    fake.handle('GET', '', (_) => root.future);
    final pending = withFakeHttp(
      fake,
      () => service.tryConnect('http://new.backend:4464'),
    );
    await tester.pump();

    service.startMonitoring();
    await tester.pump(const Duration(seconds: 5));
    service.stopMonitoring();

    expect(fake.wasCalled('GET', '/health'), isFalse);
    expect(fake.wasCalled('GET', '/users/me'), isFalse);

    root.complete(FakeHttp.json(503, {'detail': 'down'}));
    expect(await pending, isFalse);
  });
}
