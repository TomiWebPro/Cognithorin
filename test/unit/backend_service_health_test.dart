import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Hermetic [BackendConnectionService]: credentials/token live in an in-memory
/// map, all HTTP goes through [FakeHttp], and the monitor's 5-second periodic
/// timer is driven deterministically by `tester.pump` in [pumpHealth].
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

  /// Puts the service in the connected state with a current URL and, unless
  /// disabled, a bearer token so the health check reaches the auth branch.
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

  group('background health monitoring', () {
    testWidgets('does nothing when there is no current URL', (tester) async {
      await pumpHealth(tester);

      expect(fake.requests, isEmpty);
      expect(service.status, ConnectionStatus.disconnected);
    });

    testWidgets('checks health but skips auth when there is no token',
        (tester) async {
      await connect(withToken: false);
      fake.jsonGet('/health', {'status': 'ok'});

      await pumpHealth(tester);

      expect(fake.wasCalled('GET', '/health'), isTrue);
      expect(fake.wasCalled('GET', '/users/me'), isFalse);
      expect(service.status, ConnectionStatus.connected);
    });

    testWidgets('keeps a healthy authenticated connection connected',
        (tester) async {
      await connect();
      fake.jsonGet('/health', {'status': 'ok'});
      fake.jsonGet('/users/me', {'username': 'admin'});

      await pumpHealth(tester);

      expect(fake.callCount('GET', '/health'), 1);
      expect(fake.callCount('GET', '/users/me'), 1);
      expect(service.status, ConnectionStatus.connected);
      expect(service.isConnected, isTrue);
      expect(service.error, isNull);
    });

    testWidgets('reconnects a dropped connection once health and auth recover',
        (tester) async {
      await connect();
      // Drive the shared state to a failed connection without clearing the
      // current URL or token, then let the monitor observe recovery.
      fake.jsonGet('', {'detail': 'down'}, statusCode: 500);
      await withFakeHttp(
        fake,
        () => service.tryConnect('http://backend.test:4464'),
      );
      expect(service.status, ConnectionStatus.failed);

      fake.jsonGet('/health', {'status': 'ok'});
      fake.jsonGet('/users/me', {'username': 'admin'});

      await pumpHealth(tester);

      expect(service.status, ConnectionStatus.connected);
      expect(service.error, isNull);
    });

    testWidgets('a failing health endpoint marks the connection lost',
        (tester) async {
      await connect();
      fake.jsonGet('/health', {'detail': 'down'}, statusCode: 503);

      await pumpHealth(tester);

      expect(service.status, ConnectionStatus.disconnected);
      expect(service.isConnected, isFalse);
      expect(service.error, 'Connection lost');
      expect(service.backendInfo, isNull);
      expect(fake.wasCalled('GET', '/users/me'), isFalse);
    });

    testWidgets('a transport error on health marks the connection lost',
        (tester) async {
      await connect();
      fake.handle('GET', '/health', (_) async => throw Exception('socket gone'));

      await pumpHealth(tester);

      expect(service.status, ConnectionStatus.disconnected);
      expect(service.error, 'Connection lost');
    });

    testWidgets('a transport error on the auth check marks the connection lost',
        (tester) async {
      await connect();
      fake.jsonGet('/health', {'status': 'ok'});
      fake.handle(
        'GET',
        '/users/me',
        (_) async => throw Exception('auth unreachable'),
      );

      await pumpHealth(tester);

      expect(service.status, ConnectionStatus.disconnected);
      expect(service.error, 'Connection lost');
    });

    testWidgets('a non-200 auth response disconnects with the generic message',
        (tester) async {
      await connect();
      fake.jsonGet('/health', {'status': 'ok'});
      fake.jsonGet('/users/me', {'detail': 'server error'}, statusCode: 500);

      await pumpHealth(tester);

      // The service first assigns 'API error: 500' but, while connected,
      // immediately calls _setDisconnected() which overwrites _error with
      // 'Connection lost'. Lock the observable message; the lost detail is
      // tracked in UX-REVIEW.md.
      expect(service.status, ConnectionStatus.disconnected);
      expect(service.error, 'Connection lost');
      expect(service.token, 'tok');
    });

    testWidgets('a non-200 auth error on a dropped connection keeps its message',
        (tester) async {
      await connect();
      // Drop the connection (same URL/token retained) so _setDisconnected()
      // is skipped and the specific 'API error: ...' message remains visible.
      fake.jsonGet('', {'detail': 'down'}, statusCode: 500);
      await withFakeHttp(
        fake,
        () => service.tryConnect('http://backend.test:4464'),
      );
      expect(service.status, ConnectionStatus.failed);

      fake.jsonGet('/health', {'status': 'ok'});
      fake.jsonGet('/users/me', {'detail': 'server error'}, statusCode: 500);

      await pumpHealth(tester);

      expect(service.status, ConnectionStatus.failed);
      expect(service.error, 'API error: 500');
    });

    testWidgets('a 401 that cannot re-authenticate reports authentication lost',
        (tester) async {
      await connect(); // no saved credentials -> recovery has nothing to use
      fake.jsonGet('/health', {'status': 'ok'});
      fake.jsonGet('/users/me', {'detail': 'expired'}, statusCode: 401);

      await pumpHealth(tester);

      expect(service.status, ConnectionStatus.disconnected);
      expect(service.error, 'Authentication lost');
      expect(fake.wasCalled('POST', '/token'), isFalse);
    });

    testWidgets('a 401 with saved credentials recovers via monitoring',
        (tester) async {
      await service.saveCredentials('admin', 'pw');
      await connect();
      final api = ApiClient();
      api.setBaseUrl('http://backend.test:4464');
      api.setToken('tok');
      service.setApiClient(api);
      var reconnected = false;
      service.onReconnected = () => reconnected = true;

      fake.jsonGet('/health', {'status': 'ok'});
      // The monitor's direct check sees the expired token; ApiClient's own
      // post-recovery probe carries the fresh token and succeeds.
      fake.handle('GET', '/users/me', (req) async {
        if (req.headers['Authorization'] == 'Bearer new-jwt') {
          return FakeHttp.json(200, {'username': 'admin'});
        }
        return FakeHttp.json(401, {'detail': 'expired'});
      });
      fake.jsonPost('/token', {'access_token': 'new-jwt'});

      await pumpHealth(tester);

      expect(service.status, ConnectionStatus.connected);
      expect(service.error, isNull);
      expect(service.token, 'new-jwt');
      expect(api.token, 'new-jwt');
      expect(service.store['token'], 'new-jwt');
      expect(fake.callCount('POST', '/token'), 1);
      expect(reconnected, isTrue);
    });

    testWidgets('a failed post-recovery probe keeps authentication lost',
        (tester) async {
      await service.saveCredentials('admin', 'pw');
      await connect();
      final api = ApiClient();
      api.setBaseUrl('http://backend.test:4464');
      api.setToken('tok');
      service.setApiClient(api);

      fake.jsonGet('/health', {'status': 'ok'});
      // The monitor's direct check sees the expired token; a fresh token is
      // issued, but ApiClient's own follow-up probe is rejected.
      fake.handle('GET', '/users/me', (req) async {
        if (req.headers['Authorization'] == 'Bearer fresh-jwt') {
          return FakeHttp.json(500, {'detail': 'probe rejected'});
        }
        return FakeHttp.json(401, {'detail': 'expired'});
      });
      fake.jsonPost('/token', {'access_token': 'fresh-jwt'});

      await pumpHealth(tester);

      // _tryRecover bails on the ApiException from the probe, so the monitor
      // falls through to the 'Authentication lost' handling.
      expect(service.status, ConnectionStatus.disconnected);
      expect(service.error, 'Authentication lost');
      expect(service.token, 'fresh-jwt');
      expect(fake.callCount('POST', '/token'), 1);
    });

    testWidgets('stopMonitoring cancels future health checks', (tester) async {
      await connect();
      fake.jsonGet('/health', {'status': 'ok'});
      fake.jsonGet('/users/me', {'username': 'admin'});

      await withFakeHttp(fake, () async {
        service.startMonitoring();
        await tester.pump(const Duration(seconds: 5));
      });
      final afterFirstTick = fake.callCount('GET', '/health');
      expect(afterFirstTick, 1);

      service.stopMonitoring();
      await withFakeHttp(fake, () async {
        await tester.pump(const Duration(seconds: 5));
      });

      expect(fake.callCount('GET', '/health'), afterFirstTick);
    });
  });
}
