import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Locks the outcomes of [BackendConnectionService]'s background health check
/// when the service is **not** in the `connected` state.
///
/// The existing `backend_service_health_test.dart` drives every `_checkHealth`
/// branch from a connected state and asserts the resulting
/// connected -> disconnected transition. Two guard outcomes are therefore
/// never observed:
///
///  * a failing `/health` response while already `failed` is a complete no-op —
///    the guard skips `_setDisconnected()`, so the specific error and the last
///    known `backendInfo` survive and the auth probe is not attempted;
///  * a failed 401 recovery while already `failed` still overwrites the error
///    with 'Authentication lost', but skips the status change *and* the
///    `notifyListeners()` call, so the UI is not rebuilt for a state that did
///    not actually change.
///
/// Both are real, currently-shipping behaviours. They are locked here so a
/// future refactor of the monitor cannot silently change them. All HTTP is
/// served by [FakeHttp] and the monitor timer is driven by `tester.pump`, so the
/// tests are hermetic and deterministic (no sockets, no platform channels).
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
  const url = 'http://backend.test:4464';

  setUp(() {
    fake = FakeHttp();
    service = _TestBackendService();
  });

  tearDown(() => service.stopMonitoring());

  /// Connects successfully, leaving a current URL, a bearer token and a
  /// non-null `backendInfo` behind.
  Future<void> connect() async {
    fake.jsonGet('', rootBody);
    await withFakeHttp(fake, () => service.tryConnect(url));
    service.setToken('tok');
    expect(service.status, ConnectionStatus.connected);
    expect(service.backendInfo, isNotNull);
  }

  /// Drives the service into `failed` with a 500 root probe. `tryConnect`
  /// retains the current URL, token and `backendInfo` on this path, which is
  /// exactly what lets the monitor tick reach `_checkHealth` with a non-
  /// connected status.
  Future<void> dropToFailed() async {
    fake.jsonGet('', {'detail': 'down'}, statusCode: 500);
    await withFakeHttp(fake, () => service.tryConnect(url));
    expect(service.status, ConnectionStatus.failed);
    expect(service.error, 'Server returned status 500');
  }

  /// Drives exactly one 5-second monitoring tick under the fake HTTP zone.
  Future<void> pumpHealth(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      service.startMonitoring();
      await tester.pump(const Duration(seconds: 5));
      service.stopMonitoring();
    });
  }

  group('health check while the service is failed', () {
    testWidgets('a failing /health leaves status, error and info untouched '
        'and emits no notification', (tester) async {
      await connect();
      await dropToFailed();

      fake.jsonGet('/health', {'detail': 'down'}, statusCode: 503);

      var notifications = 0;
      service.addListener(() => notifications++);

      await pumpHealth(tester);

      // The non-200 health guard skips _setDisconnected() entirely because the
      // service is not connected: nothing changes and the auth probe is never
      // reached.
      expect(fake.callCount('GET', '/health'), 1);
      expect(fake.wasCalled('GET', '/users/me'), isFalse);
      expect(service.status, ConnectionStatus.failed);
      expect(service.error, 'Server returned status 500');
      expect(service.backendInfo, isNotNull);
      expect(notifications, 0);
    });

    testWidgets('a failed 401 recovery overwrites the error but keeps the '
        'status and emits no notification', (tester) async {
      await connect(); // no saved credentials -> recovery has nothing to use
      await dropToFailed();

      fake.jsonGet('/health', {'status': 'ok'});
      fake.jsonGet('/users/me', {'detail': 'expired'}, statusCode: 401);

      var notifications = 0;
      service.addListener(() => notifications++);

      await pumpHealth(tester);

      // _tryRecover() bails immediately (no credentials), so 'Authentication
      // lost' is written unconditionally — but because the status is not
      // `connected`, neither the disconnect transition nor its notification
      // runs. The observable result is a changed error string on an otherwise
      // unchanged, unnotified failed service.
      expect(fake.callCount('GET', '/health'), 1);
      expect(fake.callCount('GET', '/users/me'), 1);
      expect(fake.wasCalled('POST', '/token'), isFalse);
      expect(service.status, ConnectionStatus.failed);
      expect(service.error, 'Authentication lost');
      expect(notifications, 0);
    });
  });
}
