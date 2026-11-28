/// Locks #360's "no plaintext credentials to non-loopback HTTP" rule for the
/// one remaining plain-body path in [ApiClient.post].
///
/// `post()` sends an encryption-excluded body as plain JSON, but so does *any*
/// body posted while no JWT-derived AES key is installed — [_encryptBody]
/// returns the map untouched without a key. When such a post targets a path
/// other than `/token`, the old guard chose [_guardAuthenticatedTransport],
/// which returns immediately with no JWT installed: the plaintext
/// username/password went to whatever host the base URL named with no visible
/// opt-in. These tests pin that the credential guard follows the body, not
/// just the endpoint spelling, while loopback/HTTPS and opted-in LAN targets
/// keep working.
///
/// All HTTP is hermetic ([FakeHttp]); no socket or platform channel is used.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp()
      ..jsonPost('/auth/login', {'access_token': 'must-not-happen'})
      ..jsonPost('/token', {'access_token': 'must-not-happen'});
    client = ApiClient();
    // Deliberately no setToken(): a body posted by this client is plain JSON.
  });

  Future<Map<String, dynamic>> postLogin() => withFakeHttp(
        fake,
        () => client.post('/auth/login', body: {
          'username': 'admin',
          'password': 's3cret',
        }),
      );

  test('a public cleartext host never receives a plain-body login', () async {
    client.setBaseUrl('http://8.8.8.8:8000');

    await expectLater(
      postLogin,
      throwsA(
        isA<CleartextCredentialsBlocked>()
            .having((e) => e.zone, 'zone', NetworkZone.publicNetwork)
            .having((e) => e.url, 'url', 'http://8.8.8.8:8000')
            .having((e) => e.message, 'message', contains('Refusing')),
      ),
    );
    expect(
      fake.requests,
      isEmpty,
      reason: 'No plaintext password may be encoded or a socket opened',
    );
  });

  test('a cleartext LAN target needs the explicit visible opt-in', () async {
    client.setBaseUrl('http://192.168.1.10:4464');

    await expectLater(
      postLogin,
      throwsA(
        isA<CleartextCredentialsBlocked>()
            .having((e) => e.zone, 'zone', NetworkZone.localNetwork),
      ),
    );
    expect(fake.requests, isEmpty);

    client.setAllowLocalNetworkCleartextCredentials(true);
    expect(await postLogin(), {'access_token': 'must-not-happen'});
    expect(fake.requests, hasLength(1));
    expect(
      (fake.requests.single as http.Request).url.toString(),
      'http://192.168.1.10:4464/auth/login',
    );
  });

  test('loopback and HTTPS plain-body posts still work', () async {
    expect(await postLogin(), {'access_token': 'must-not-happen'});

    client.setBaseUrl('https://api.example.com');
    expect(await postLogin(), {'access_token': 'must-not-happen'});
    expect(fake.requests, hasLength(2));
  });

  test('a public cleartext /token post stays refused with no JWT', () async {
    // The pre-existing credential-endpoint spelling must not regress when the
    // guard is widened to follow the body.
    client.setBaseUrl('http://backend.test:4464');

    await expectLater(
      () => withFakeHttp(
        fake,
        () => client.post('/token', body: {'username': 'admin'}),
      ),
      throwsA(isA<CleartextCredentialsBlocked>()),
    );
    expect(fake.requests, isEmpty);
  });
}
