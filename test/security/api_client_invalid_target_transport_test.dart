/// Pins the fail-closed boundary for targets that are not usable cleartext
/// endpoints at all: a malformed URL (no host) and a non-HTTP(S) scheme.
///
/// `TransportSecurity.allowsCredentials` rejects both, and the earlier suites
/// assert that helper directly — but the guard in [ApiClient] is what actually
/// stands in front of the socket. If a future refactor made the guard skip
/// these targets (e.g. treating "cannot classify" as "not a cleartext host"),
/// a plaintext password or Bearer JWT would be handed to `http` before any
/// assertion in `transport_security_test.dart` could fire. These tests drive
/// the real verbs and verify that no request is built or sent.
///
/// All HTTP is hermetic ([FakeHttp]); no socket or platform channel is used.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  const jwt = 'jwt-must-not-reach-an-invalid-target';

  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    fake.jsonGet('/plain', const <String, dynamic>{});
    fake.jsonPost('/token', {'access_token': 'must-not-happen'});
    client = ApiClient();
    client.setToken(jwt);
    // Configure the policy so the JWT tier's guard is active. An unconfigured
    // programmatic client intentionally keeps its historical behaviour; the
    // onboarding flow always configures a decision before a credential is sent.
    client.setAllowLocalNetworkCleartextCredentials(false);
  });

  Future<void> expectRefused(
    Future<void> Function() verb, {
    required String target,
    NetworkZone zone = NetworkZone.invalid,
  }) async {
    client.setBaseUrl(target);
    await expectLater(
      () => withFakeHttp(fake, verb),
      throwsA(
        isA<CleartextCredentialsBlocked>()
            .having((e) => e.zone, 'zone', zone)
            .having((e) => e.message, 'message', contains('Refusing')),
      ),
    );
    expect(
      fake.requests,
      isEmpty,
      reason: 'No credential may be encoded or a socket opened for $target',
    );
  }

  group('credential tier (plain username/password)', () {
    test('a malformed URL with no host is refused by postRaw', () async {
      await expectRefused(
        () => client.postRaw('/token', body: {
          'username': 'admin',
          'password': 's3cret',
        }).then((_) {}),
        target: 'http://',
      );
    });

    test('a non-HTTP(S) scheme is refused by postRaw', () async {
      await expectRefused(
        () => client.postRaw('/token', body: {'username': 'admin'}).then((_) {}),
        target: 'file:///tmp/backend',
      );
    });

    test('a non-HTTP(S) scheme cannot carry a form credential', () async {
      await expectRefused(
        () => client
            .postForm('/token', fields: {'username': 'admin'})
            .then((_) {}),
        target: 'file:///tmp/backend',
      );
    });

    test('a non-HTTP(S) scheme cannot carry a generic /token POST', () async {
      await expectRefused(
        () => client
            .post('/token', body: {'username': 'admin'})
            .then((_) {}),
        target: 'file:///tmp/backend',
      );
    });
  });

  group('authenticated tier (Bearer JWT)', () {
    test('a malformed URL with no host never receives the JWT', () async {
      await expectRefused(
        () => client.get('/plain').then((_) {}),
        target: 'http://',
      );
    });

    test('a non-HTTP(S) scheme never receives the JWT', () async {
      await expectRefused(
        () => client.get('/plain').then((_) {}),
        target: 'file:///tmp/backend',
      );
    });
  });

  test('loopback and HTTPS still work with the policy configured', () async {
    client.setBaseUrl('http://localhost:8000');
    await withFakeHttp(fake, () => client.get('/plain'));
    client.setBaseUrl('https://api.example.com');
    await withFakeHttp(fake, () => client.get('/plain'));

    expect(fake.requests, hasLength(2));
    for (final request in fake.requests) {
      expect((request as http.Request).headers['Authorization'], 'Bearer $jwt');
    }
  });
}
