/// The credential guard must judge the *exact* URI that carries the password,
/// not just the configured base URL. `ApiClient` builds requests as
/// `'$_baseUrl$path'`, and `Uri.parse` lets a path that begins with `@` rewrite
/// the authority (userinfo before the real host) — so a caller passing such a
/// path would send a
/// plaintext password to a host the guard never inspected. These tests pin
/// that the authority of the real request is checked before any bytes leave
/// the device, while preserving the existing error details for ordinary paths.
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
    fake = FakeHttp();
    fake.jsonPost('/token', {'access_token': 'jwt'});
    client = ApiClient();
    client.setBaseUrl('http://localhost:8000');
  });

  test(
    'postRaw refuses a path that redirects credentials to a public host',
    () async {
      await expectLater(
        () => withFakeHttp(
          fake,
          () => client.postRaw(
            '@public.example/token',
            body: {'username': 'admin', 'password': 's3cret'},
          ),
        ),
        throwsA(
          isA<CleartextCredentialsBlocked>()
              .having((e) => e.zone, 'zone', NetworkZone.publicNetwork)
              .having((e) => e.url, 'url', contains('public.example')),
        ),
      );
      expect(
        fake.requests,
        isEmpty,
        reason: 'No password may reach a host hidden behind the path',
      );
    },
  );

  test(
    'postForm refuses a path that redirects credentials to a public host',
    () async {
      await expectLater(
        () => withFakeHttp(
          fake,
          () => client.postForm(
            '@public.example/token',
            fields: {'username': 'admin', 'password': 's3cret'},
          ),
        ),
        throwsA(isA<CleartextCredentialsBlocked>()),
      );
      expect(fake.requests, isEmpty);
    },
  );

  test(
    'a redirected cleartext LAN authority still needs the explicit opt-in',
    () async {
      await expectLater(
        () => withFakeHttp(
          fake,
          () => client.postRaw(
            '@192.168.1.10/token',
            body: {'username': 'admin'},
          ),
        ),
        throwsA(
          isA<CleartextCredentialsBlocked>().having(
            (e) => e.zone,
            'zone',
            NetworkZone.localNetwork,
          ),
        ),
      );
      expect(fake.requests, isEmpty);

      // The visible development opt-in is scoped to the LAN authority and does
      // unlock it once granted.
      client.setAllowLocalNetworkCleartextCredentials(true);
      final result = await withFakeHttp(
        fake,
        () =>
            client.postRaw('@192.168.1.10/token', body: {'username': 'admin'}),
      );
      expect(result, {'access_token': 'jwt'});
      expect(fake.requests, hasLength(1));
    },
  );

  test('an ordinary path keeps the base URL in the refusal details', () async {
    client.setBaseUrl('http://backend.test:4464');
    await expectLater(
      () => withFakeHttp(
        fake,
        () => client.postRaw('/token', body: {'username': 'admin'}),
      ),
      throwsA(
        isA<CleartextCredentialsBlocked>()
            .having((e) => e.url, 'url', 'http://backend.test:4464')
            .having((e) => e.zone, 'zone', NetworkZone.publicNetwork),
      ),
    );
    expect(fake.requests, isEmpty);
  });

  test(
    'the LAN opt-in never makes a redirected public authority eligible',
    () async {
      client.setAllowLocalNetworkCleartextCredentials(true);
      await expectLater(
        () => withFakeHttp(
          fake,
          () => client.postRaw(
            '@public.example/token',
            body: {'username': 'admin'},
          ),
        ),
        throwsA(
          isA<CleartextCredentialsBlocked>().having(
            (e) => e.zone,
            'zone',
            NetworkZone.publicNetwork,
          ),
        ),
      );
      expect(fake.requests, isEmpty);
    },
  );
}
