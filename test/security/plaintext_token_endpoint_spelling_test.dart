/// Regression for the last spelling hole in the generic `post()` credential
/// guard. `post()` sends an encryption-excluded body as **plain JSON** — the
/// same username/password shape as `postRaw`/`postForm` — so every spelling of
/// the `/token` login endpoint must pass the credential transport guard.
///
/// The guard used an exact `path == '/token' || uri.path == '/token'` match, so
/// `/token/` (a trailing slash) and other endpoint-equivalent spellings were
/// treated as ordinary authenticated POSTs. With no JWT installed they skipped
/// the guard entirely and still sent the body plain (no AES key to encrypt
/// with), which could deliver a plaintext password to a public cleartext host
/// with no opt-in. This pins the guard to the *endpoint* rather than one string.
///
/// All HTTP is hermetic ([FakeHttp]); no socket or platform channel is used.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp()
      ..jsonPost('/token/', {'access_token': 'must-not-happen'})
      ..jsonPost('/api/token/', {'access_token': 'must-not-happen'});
    client = ApiClient();
  });

  Future<Map<String, dynamic>> postLogin() => withFakeHttp(
        fake,
        () => client.post('/token/', body: {
          'username': 'admin',
          'password': 's3cret',
        }),
      );

  test('a trailing-slash /token POST to a public cleartext host is refused',
      () async {
    client.setBaseUrl('http://backend.test:4464');

    await expectLater(
      postLogin,
      throwsA(
        isA<CleartextCredentialsBlocked>()
            .having((e) => e.zone, 'zone', NetworkZone.publicNetwork),
      ),
    );
    expect(fake.requests, isEmpty,
        reason: 'No plaintext password may reach a public cleartext host');
  });

  test('a base-URL path prefix cannot hide a trailing-slash /token POST',
      () async {
    client.setBaseUrl('http://backend.test:4464/api');

    await expectLater(
      postLogin,
      throwsA(isA<CleartextCredentialsBlocked>()),
    );
    expect(fake.requests, isEmpty);
  });

  test('loopback still accepts a trailing-slash /token login', () async {
    // Normalising the endpoint spelling must not change which hosts are
    // eligible: loopback keeps its no-opt-in contract.
    expect(await postLogin(), {'access_token': 'must-not-happen'});
    expect(fake.callCount('POST', '/token/'), 1);
  });

  test('a leading doubled slash cannot hide a plaintext /token POST', () async {
    // `Uri.parse` normalises '.'/'..' segments but preserves duplicate leading
    // slashes, so `//token` reached post() as a *plain* JSON body with no JWT
    // installed: _isCredentialPost saw no /token endpoint, the authenticated
    // guard skipped (no token), and the password went to a public cleartext
    // host with no opt-in. The endpoint spelling must be canonicalised.
    client.setBaseUrl('http://backend.test:4464');

    await expectLater(
      () => withFakeHttp(
        fake,
        () => client.post('//token', body: {
          'username': 'admin',
          'password': 's3cret',
        }),
      ),
      throwsA(
        isA<CleartextCredentialsBlocked>()
            .having((e) => e.zone, 'zone', NetworkZone.publicNetwork),
      ),
    );
    expect(fake.requests, isEmpty,
        reason: 'No plaintext password may reach a public cleartext host');
  });

  test('a percent-encoded endpoint spelling cannot hide a plaintext /token '
      'POST', () async {
    // `Uri.path` decodes percent-escapes of unreserved characters (`%74` -> t)
    // but keeps reserved ones (`%2F` -> slash) encoded. A caller could therefore
    // spell the login endpoint `/%74oken%2F`: _isCredentialPost saw no /token
    // endpoint, the authenticated guard skipped (no token installed), and the
    // plain username/password went to a public cleartext host with no opt-in —
    // even though the backend decodes the path and treats it as /token/.
    client.setBaseUrl('http://backend.test:4464');

    await expectLater(
      () => withFakeHttp(
        fake,
        () => client.post('/%74oken%2F', body: {
          'username': 'admin',
          'password': 's3cret',
        }),
      ),
      throwsA(
        isA<CleartextCredentialsBlocked>()
            .having((e) => e.zone, 'zone', NetworkZone.publicNetwork),
      ),
    );
    expect(fake.requests, isEmpty,
        reason: 'No plaintext password may reach a public cleartext host');
  });
}
