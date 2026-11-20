/// Locks the session-teardown contract that an explicit [BackendConnectionService]
/// disconnect also shuts down the background health poller.
///
/// `backend_service_test.dart` locks disconnect's state/credential/API-client
/// clearing but never starts monitoring first, and `backend_service_health_test.dart`
/// locks `stopMonitoring()` when called directly. No existing test observes the
/// `stopMonitoring()` that `disconnect()` invokes as its first statement, so a
/// regression that left the 5-second `/health` + `/users/me` poller alive after
/// logout would go unnoticed. This test drives the real periodic timer
/// deterministically with `tester.pump`, with a subclass counter proving that
/// the cancellation came from `disconnect()` itself. All storage and HTTP are
/// in-memory fakes; no plugin channel or socket is used.
library;

import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _TestBackendService extends BackendConnectionService {
  final Map<String, String> store = {};

  /// Counts explicit stop calls so the test can prove `disconnect()` cancels
  /// monitoring, rather than inferring it from the `_currentUrl == null` guard
  /// that a still-running `_checkHealth` would also hit after logout.
  int stopMonitoringCalls = 0;

  @override
  void stopMonitoring() {
    stopMonitoringCalls++;
    super.stopMonitoring();
  }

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

  tearDown(() => service.stopMonitoring());

  testWidgets('disconnect stops the monitor and leaves no health traffic',
      (tester) async {
    fake.jsonGet('', rootBody);
    await withFakeHttp(
      fake,
      () => service.tryConnect('http://backend.test:4464'),
    );
    service.setToken('tok');
    await service.saveCredentials('admin', 'pw');
    fake.jsonGet('/health', {'status': 'ok'});
    fake.jsonGet('/users/me', {'username': 'admin'});

    // With monitoring started, one 5-second tick reaches the fake backend.
    await withFakeHttp(fake, () async {
      service.startMonitoring();
      await tester.pump(const Duration(seconds: 5));
    });
    final afterFirstTick = fake.callCount('GET', '/health');
    expect(afterFirstTick, 1);
    expect(fake.callCount('GET', '/users/me'), 1);

    service.disconnect();

    expect(service.stopMonitoringCalls, 1);
    // Several more periods pass with no monitor and with the URL cleared, so
    // no further network call of any kind may escape after logout.
    await withFakeHttp(fake, () async {
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
    });

    expect(fake.callCount('GET', '/health'), afterFirstTick);
    expect(fake.callCount('GET', '/users/me'), 1);
    expect(fake.requests.length, 3); // root + one health + one users/me
    expect(service.status, ConnectionStatus.disconnected);
    expect(service.currentUrl, isNull);
    expect(service.token, isNull);
    expect(service.store, isEmpty);
  });
}
