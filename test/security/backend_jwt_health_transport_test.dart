/// The connection service sends the Bearer JWT through its own raw `http.get`
/// calls (the staged-login identity check and the 5s health monitor), because
/// those targets can differ from the committed `ApiClient` base. Those probes
/// bypass `ApiClient`'s authenticated transport guard, so #360's "never send a
/// credential to a non-loopback cleartext host" rule has to be enforced here too.
///
/// The fix is scoped exactly like `ApiClient._guardAuthenticatedTransport`:
/// it only applies once onboarding has configured a transport decision, so
/// programmatic callers (and tests that seed a public URL without a decision)
/// keep their historical contract. All HTTP is hermetic ([FakeHttp]); no socket
/// or platform channel is used.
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
  Future<void> clearCredentials() async => store.clear();
}

const _rootBody = <String, dynamic>{
  'message': 'Cognithor backend',
  'status': 'ok',
  'version': '2.0.0',
  'timestamp': '2026-11-26T00:00:00Z',
};

void main() {
  const publicCleartext = 'http://backend.test:4464';
  const loopback = 'http://localhost:4464';
  const https = 'https://api.example.com';
  const lan = 'http://192.168.1.10:4464';

  late FakeHttp fake;
  late _TestBackendService service;

  /// Connect without credentials (so no token is minted), install a JWT, then
  /// drive exactly one 5s monitor tick under the fake HTTP zone. Returns how
  /// many Bearer `/users/me` probes actually went out.
  ///
  /// [policy] null means onboarding never configured a decision; true/false is
  /// the visible LAN-cleartext opt-in it recorded.
  Future<int> jwtProbes(
    WidgetTester tester,
    String url, {
    bool? policy,
  }) async {
    fake = FakeHttp();
    service = _TestBackendService();
    fake.jsonGet('', _rootBody);
    fake.jsonGet('/health', {'status': 'ok'});
    fake.jsonGet('/users/me', {'username': 'admin'});

    final connected = await withFakeHttp(fake, () => service.tryConnect(url));
    expect(connected, isTrue, reason: 'test fixture must reach connected state');

    service.setToken('health-jwt');
    if (policy != null) {
      service.setAllowLocalNetworkCleartextCredentials(policy);
    }

    await withFakeHttp(fake, () async {
      service.startMonitoring();
      await tester.pump(const Duration(seconds: 5));
      service.stopMonitoring();
    });
    return fake.callCount('GET', '/users/me');
  }

  testWidgets('a configured public-cleartext target never receives the JWT',
      (tester) async {
    expect(await jwtProbes(tester, publicCleartext, policy: false), 0);
    // The unauthenticated health GET carries no credential and stays reachable.
    expect(fake.callCount('GET', '/health'), 1);
  });

  testWidgets('an unconfigured programmatic client keeps its historical probe',
      (tester) async {
    expect(await jwtProbes(tester, publicCleartext), 1);
    final probe = fake.requests.firstWhere(
      (r) => r.method == 'GET' && r.url.path == '/users/me',
    );
    expect(probe.headers['Authorization'], 'Bearer health-jwt');
  });

  testWidgets('configured loopback and HTTPS targets still carry the JWT',
      (tester) async {
    expect(await jwtProbes(tester, loopback, policy: false), 1);
    expect(await jwtProbes(tester, https, policy: false), 1);
  });

  testWidgets('LAN consent stays with the password tier, not the probe',
      (tester) async {
    // A real session on a cleartext LAN target is approved by the password
    // tier before a JWT exists, so this tier does not re-decide LAN consent —
    // it only adds the absolute public-cleartext refusal.
    expect(await jwtProbes(tester, lan, policy: true), 1);
  });
}
