/// Hermetic tripwires for [BackendConnectionService] onboarding failure paths
/// that had no direct coverage: a transport failure during a standalone
/// `login`, a transport failure during `tryConnect`'s authenticated `/users/me`
/// probe, and a background health failure while the connection is already
/// `failed`. Every HTTP call is routed through [FakeHttp] via [withFakeHttp]
/// and credentials live in an in-memory map — no socket or platform channel.
///
/// These lock the service's *current* observable behaviour. In particular the
/// raw `Exception.toString()` surfaced by the `/users/me` probe and the
/// preservation of a specific connect error during a later health failure are
/// tripwires: if those flows are made friendlier, update the assertions here
/// rather than deleting them.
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
  Future<void> saveToken(String token) async {
    store['token'] = token;
  }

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

  tearDown(() => service.stopMonitoring());

  /// Establishes a connected session with a current URL and a bearer token.
  Future<void> connect({bool withToken = true}) async {
    fake.jsonGet('', rootBody);
    await withFakeHttp(
      fake,
      () => service.tryConnect('http://backend.test:4464'),
    );
    if (withToken) service.setToken('tok');
  }

  /// Drives exactly one 5-second monitoring tick under the fake HTTP zone.
  Future<void> pumpHealth(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      service.startMonitoring();
      await tester.pump(const Duration(seconds: 5));
      service.stopMonitoring();
    });
  }

  group('login transport failures', () {
    test('a thrown POST /token error returns null and persists nothing',
        () async {
      await connect();
      fake.handle(
        'POST',
        '/token',
        (_) async => throw StateError('token endpoint unreachable'),
      );

      final token = await withFakeHttp(
        fake,
        () => service.login('admin', 'pw'),
      );

      expect(token, isNull);
      expect(service.store.containsKey('token'), isFalse);
      expect(service.token, 'tok'); // the pre-existing token is untouched
      expect(service.status, ConnectionStatus.connected);
      expect(fake.callCount('POST', '/token'), 1);
    });
  });

  group('tryConnect authenticated-probe failures', () {
    test('a thrown /users/me error surfaces the raw exception, keeps the token',
        () async {
      fake.jsonGet('', rootBody);
      fake.jsonPost('/token', {'access_token': 'jwt-abc'});
      fake.handle(
        'GET',
        '/users/me',
        (_) async => throw Exception('identity probe unreachable'),
      );

      final result = await withFakeHttp(
        fake,
        () => service.tryConnect(
          'http://backend.test:4464',
          username: 'admin',
          password: 'pw',
        ),
      );

      expect(result, isFalse);
      expect(service.status, ConnectionStatus.failed);
      // Distinct from the 403 branch's friendly 'Authenticated channel not
      // available': a thrown transport error bubbles through the outer catch.
      expect(service.error, contains('identity probe unreachable'));
      expect(service.error, isNot('Authenticated channel not available'));
      // The token obtained from /token is retained, matching the 403 path.
      expect(service.token, 'jwt-abc');
      expect(service.store['token'], 'jwt-abc');
      expect(fake.wasCalled('GET', '/users/me'), isTrue);
    });
  });

  group('background health failure from an already-failed connection', () {
    testWidgets('a non-200 health check preserves the earlier connect error',
        (tester) async {
      await connect();
      // Drive the shared state to `failed` without clearing the URL/token.
      fake.jsonGet('', {'detail': 'down'}, statusCode: 500);
      await withFakeHttp(
        fake,
        () => service.tryConnect('http://backend.test:4464'),
      );
      expect(service.status, ConnectionStatus.failed);
      expect(service.error, 'Server returned status 500');
      final previousInfo = service.backendInfo;
      expect(previousInfo, isNotNull);

      fake.jsonGet('/health', {'detail': 'still down'}, statusCode: 503);

      await pumpHealth(tester);

      expect(fake.wasCalled('GET', '/health'), isTrue);
      // A health failure only disconnects a *connected* service; here the
      // specific connect error and cached info survive unchanged.
      expect(service.status, ConnectionStatus.failed);
      expect(service.error, 'Server returned status 500');
      expect(service.backendInfo, same(previousInfo));
      expect(fake.wasCalled('GET', '/users/me'), isFalse);
    });
  });
}
