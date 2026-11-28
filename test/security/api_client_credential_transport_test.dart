/// Locks the last credential-bearing API-client verb that could still put a
/// username/password on the wire without the transport guard: `postForm` sends
/// plain `application/x-www-form-urlencoded` fields (the OAuth2 password-grant
/// shape), so it must fail closed for non-loopback cleartext targets exactly
/// like `postRaw`. Also pins the rule that the client's own JWT travels only in
/// the `Authorization` header, never in a URL query string.
///
/// All HTTP is hermetic ([FakeHttp]); no socket or platform channel is used.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  group('postForm credential transport', () {
    late FakeHttp fake;
    late ApiClient client;

    setUp(() {
      fake = FakeHttp();
      client = ApiClient();
      fake.jsonPost('/token', {'access_token': 'form-jwt'});
    });

    test('a public cleartext form POST is refused before any request', () async {
      client.setBaseUrl('http://backend.test:4464');

      await expectLater(
        () => withFakeHttp(
          fake,
          () => client.postForm('/token', fields: {
            'username': 'admin',
            'password': 's3cret',
          }),
        ),
        throwsA(
          isA<CleartextCredentialsBlocked>()
              .having((e) => e.url, 'url', 'http://backend.test:4464')
              .having((e) => e.zone, 'zone', NetworkZone.publicNetwork)
              .having((e) => e.message, 'message', contains('Refusing')),
        ),
      );
      expect(fake.requests, isEmpty);
    });

    test('a cleartext LAN form POST needs the explicit opt-in', () async {
      client.setBaseUrl('http://192.168.1.10:4464');

      await expectLater(
        () => withFakeHttp(
          fake,
          () => client.postForm('/token', fields: {'username': 'admin'}),
        ),
        throwsA(isA<CleartextCredentialsBlocked>()),
      );
      expect(fake.requests, isEmpty);

      client.setAllowLocalNetworkCleartextCredentials(true);
      final result = await withFakeHttp(
        fake,
        () => client.postForm('/token', fields: {'username': 'admin'}),
      );
      expect(result, {'access_token': 'form-jwt'});
      expect(fake.requests, hasLength(1));
    });

    test('loopback and HTTPS form POSTs keep working with no opt-in', () async {
      final loopback = await withFakeHttp(
        fake,
        () => client.postForm('/token', fields: {'username': 'admin'}),
      );
      expect(loopback, {'access_token': 'form-jwt'});

      client.setBaseUrl('https://api.example.com');
      final https = await withFakeHttp(
        fake,
        () => client.postForm('/token', fields: {'username': 'admin'}),
      );
      expect(https, {'access_token': 'form-jwt'});
      expect(fake.requests, hasLength(2));
    });
  });

  group('the LAN cleartext opt-in is per-client', () {
    // ApiClient deliberately keeps the opt-in as an instance field, not a global
    // static, so one client's development consent can never authorize a
    // plaintext password on a *different* client. If that invariant ever
    // regresses (e.g. someone hoists the flag to a `static`), a second client —
    // including one pointed at a different backend — would silently inherit
    // permission to send credentials over cleartext. Pin it with two independent
    // clients sharing nothing but the test zone.
    test('opting one client in never opts another client in', () async {
      final fakeA = FakeHttp();
      final fakeB = FakeHttp();
      fakeA.jsonPost('/token', {'access_token': 'a-jwt'});
      fakeB.jsonPost('/token', {'access_token': 'b-jwt'});
      final clientA = ApiClient()..setBaseUrl('http://192.168.1.10:4464');
      final clientB = ApiClient()..setBaseUrl('http://192.168.1.11:4464');

      clientA.setAllowLocalNetworkCleartextCredentials(true);

      expect(clientA.allowLocalNetworkCleartextCredentials, isTrue);
      expect(
        clientB.allowLocalNetworkCleartextCredentials,
        isFalse,
        reason: 'A second client must not inherit another client’s '
            'development opt-in',
      );

      // The opted-in client is allowed to post credentials to its LAN host.
      final resultA = await withFakeHttp(
        fakeA,
        () => clientA.postRaw('/token', body: {'username': 'admin'}),
      );
      expect(resultA, {'access_token': 'a-jwt'});
      // A separate client at a different LAN host is still refused, before any
      // bytes are encoded or a socket is opened on its behalf.
      await withFakeHttp(fakeB, () async {
        await expectLater(
          () => clientB.postRaw('/token', body: {'username': 'admin'}),
          throwsA(isA<CleartextCredentialsBlocked>()),
        );
      });
      expect(fakeA.requests, hasLength(1));
      expect(fakeB.requests, isEmpty);
    });
  });

  group('generic post() cannot smuggle credentials past the guard', () {
    // `/token` is in the encryption-exclusion list, so the generic post()
    // sends a *plain* body there — the same username/password shape as
    // postRaw/postForm. The credential guard must therefore follow the
    // *path*, not just the two dedicated verbs: otherwise routing the login
    // through post() would deliver the password over cleartext to a host the
    // guard never inspected.
    late FakeHttp fake;
    late ApiClient client;

    setUp(() {
      fake = FakeHttp();
      fake.jsonPost('/token', {'access_token': 'generic-jwt'});
      client = ApiClient();
    });

    Future<Map<String, dynamic>> postToken() => withFakeHttp(
          fake,
          () => client.post('/token', body: {
            'username': 'admin',
            'password': 's3cret',
          }),
        );

    test('a public cleartext /token POST is refused before any request',
        () async {
      client.setBaseUrl('http://backend.test:4464');

      await expectLater(
        postToken,
        throwsA(
          isA<CleartextCredentialsBlocked>()
              .having((e) => e.url, 'url', 'http://backend.test:4464')
              .having((e) => e.zone, 'zone', NetworkZone.publicNetwork),
        ),
      );
      expect(fake.requests, isEmpty);
    });

    test('a cleartext LAN /token POST needs the explicit opt-in', () async {
      client.setBaseUrl('http://192.168.1.10:4464');

      await expectLater(postToken, throwsA(isA<CleartextCredentialsBlocked>()));
      expect(fake.requests, isEmpty);

      client.setAllowLocalNetworkCleartextCredentials(true);
      expect(await postToken(), {'access_token': 'generic-jwt'});
      expect(fake.requests, hasLength(1));
    });

    test('loopback and HTTPS /token POSTs need no opt-in', () async {
      expect(await postToken(), {'access_token': 'generic-jwt'});

      client.setBaseUrl('https://api.example.com');
      expect(await postToken(), {'access_token': 'generic-jwt'});
      expect(fake.requests, hasLength(2));
    });

    test('a path that rewrites the authority is judged on the real URI',
        () async {
      // The guard keys off the effective request URI, so `@public.example`
      // turning the base's host into userinfo cannot hide the credential's
      // true destination from post().
      await expectLater(
        () => withFakeHttp(
          fake,
          () => client.post('@public.example/token', body: {
            'username': 'admin',
            'password': 's3cret',
          }),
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
    });

    test('a base URL path prefix cannot hide a cleartext /token POST', () async {
      // `post()` decides whether the body is *plain* from the caller's path
      // (`/token` is encryption-excluded), but used to decide whether to run
      // the credential guard from the effective URI path. With a base URL
      // carrying a path prefix those disagree: uri.path is `/api/token`, so
      // the guard was skipped and a plaintext username/password was posted to
      // a public cleartext host. The guard must follow the same path that
      // selects the plain body.
      client.setBaseUrl('http://backend.test:4464/api');
      fake.jsonPost('/api/token', {'access_token': 'must-not-happen'});

      await expectLater(
        postToken,
        throwsA(
          isA<CleartextCredentialsBlocked>().having(
            (e) => e.zone,
            'zone',
            NetworkZone.publicNetwork,
          ),
        ),
      );
      expect(fake.requests, isEmpty);
    });
  });

  group('JWT placement on authenticated verbs', () {
    late FakeHttp fake;
    late ApiClient client;

    const jwt = 'jwt-never-in-a-query-string';

    setUp(() {
      fake = FakeHttp();
      client = ApiClient();
      client.setToken(jwt);
      for (final path in <String>[
        '/plain',
        '/form',
        '/write',
        '/bytes',
      ]) {
        fake.jsonGet(path, const <String, dynamic>{});
        fake.jsonPost(path, const <String, dynamic>{});
        fake.jsonPut(path, const <String, dynamic>{});
        fake.jsonDelete(path);
        fake.handle('PATCH', path, (_) async => FakeHttp.json(200, const {}));
      }
      fake.jsonGet('/list', const <dynamic>[]);
      fake.jsonPost('/write', const <String, dynamic>{});
      fake.jsonPost('/form', const <String, dynamic>{});
    });

    test('the JWT is only in Authorization, never in a query parameter',
        () async {
      await withFakeHttp(fake, () async {
        await client.get('/plain', queryParams: {'q': 'value'});
        await client.getList('/list', queryParams: {'q': 'value'});
        await client.getPlain('/plain', queryParams: {'q': 'value'});
        await client.getBytes('/bytes', queryParams: {'q': 'value'});
        await client.post('/write',
            body: {'k': 'v'}, queryParams: {'q': 'value'});
        await client.put('/write',
            body: {'k': 'v'}, queryParams: {'q': 'value'});
        await client.patch('/write',
            body: {'k': 'v'}, queryParams: {'q': 'value'});
        await client.delete('/plain', queryParams: {'q': 'value'});
        await client.postForm('/form',
            fields: {'k': 'v'}); // postForm has no query params by design
      });

      // Every verb that accepts queryParams kept exactly the caller's params —
      // the client's own JWT was never appended. postForm takes no query params
      // by design, so it is the last request with an empty query.
      final withQuery = fake.requests.sublist(0, fake.requests.length - 1);
      for (final request in withQuery) {
        final url = (request as http.Request).url;
        expect(url.queryParameters, {'q': 'value'},
            reason: 'No verb may smuggle the JWT into the query string');
        expect(url.query, isNot(contains(jwt)));
        expect(request.headers['Authorization'], 'Bearer $jwt');
      }
      final formRequest = fake.requests.last as http.Request;
      expect(formRequest.url.query, isEmpty);
      expect(formRequest.url.query, isNot(contains(jwt)));
      expect(formRequest.headers['Authorization'], 'Bearer $jwt');
    });
  });
}
