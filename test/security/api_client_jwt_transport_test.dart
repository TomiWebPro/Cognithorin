/// The Bearer JWT is itself a credential: it is the source of the AES-256-GCM
/// key and grants every authenticated endpoint on the backend. #360's login
/// tier refuses a plaintext username/password to non-loopback cleartext hosts,
/// but the authenticated verbs used to keep sending the JWT to exactly those
/// hosts once a token was installed (e.g. a saved session restored to a public
/// cleartext URL). This locks the scoped fix: once onboarding has configured a
/// cleartext transport decision, the JWT obeys the absolute public-cleartext
/// refusal on every authenticated verb, while programmatic callers that never
/// set a decision keep their historical contract. LAN consent stays owned by
/// the password tier, which must approve the target before a JWT can exist.
///
/// All HTTP is hermetic ([FakeHttp]); no socket or platform channel is used.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  const jwt = 'bearer-jwt-is-a-credential';
  const publicCleartext = 'http://backend.test:4464';
  const loopback = 'http://localhost:8000';
  const lanCleartext = 'http://192.168.1.10:4464';

  late FakeHttp fake;
  late ApiClient client;

  /// Register the plain (encryption-excluded) and object/list routes every
  /// authenticated verb uses, so a guard refusal is the only possible failure.
  void registerRoutes() {
    for (final path in <String>[
      '/plain',
      '/form',
      '/write',
      '/bytes',
      '/excluded',
    ]) {
      fake.jsonGet(path, const <String, dynamic>{});
      fake.jsonPost(path, const <String, dynamic>{});
      fake.jsonPut(path, const <String, dynamic>{});
      fake.jsonDelete(path);
      fake.handle(
        'PATCH',
        path,
        (_) async => FakeHttp.json(200, const <String, dynamic>{}),
      );
    }
    fake.jsonGet('/list', const <dynamic>[]);
    fake.jsonGet('/onboarding/excluded', const <String, dynamic>{});
  }

  /// Every verb that puts the JWT on the wire, including the plain/bytes tier
  /// used by encryption-excluded endpoints.
  List<Future<void> Function()> authenticatedVerbs() => [
    () => client.get('/plain').then((_) {}),
    () => client.getList('/list').then((_) {}),
    () => client.getPlain('/excluded').then((_) {}),
    () => client.getBytes('/bytes').then((_) {}),
    () => client.post('/write', body: const {'k': 'v'}).then((_) {}),
    () => client.put('/write', body: const {'k': 'v'}).then((_) {}),
    () => client.patch('/write', body: const {'k': 'v'}).then((_) {}),
    () => client.delete('/plain').then((_) {}),
  ];

  setUp(() {
    fake = FakeHttp();
    registerRoutes();
    client = ApiClient();
    client.setToken(jwt);
  });

  test(
    'an unconfigured programmatic client keeps its historical contract',
    () async {
      // No setAllowLocalNetworkCleartextCredentials() call: direct callers and
      // unit tests intentionally drive a public-cleartext base URL. The scoped
      // guard must not change their behaviour.
      client.setBaseUrl(publicCleartext);
      final result = await withFakeHttp(fake, () => client.get('/plain'));

      expect(result, isEmpty);
      expect(fake.requests, hasLength(1));
      final request = fake.requests.single as http.Request;
      expect(request.headers['Authorization'], 'Bearer $jwt');
    },
  );

  test(
    'a configured public-cleartext target refuses the JWT on every verb',
    () async {
      client.setBaseUrl(publicCleartext);
      // The visible onboarding decision for a public cleartext host is "refuse".
      client.setAllowLocalNetworkCleartextCredentials(false);

      for (final verb in authenticatedVerbs()) {
        await expectLater(
          () => withFakeHttp(fake, verb),
          throwsA(
            isA<CleartextCredentialsBlocked>()
                .having((e) => e.zone, 'zone', NetworkZone.publicNetwork)
                .having((e) => e.url, 'url', publicCleartext)
                .having((e) => e.message, 'message', contains('Refusing')),
          ),
        );
      }
      // Refusal happens before a single header is encoded or a socket is opened.
      expect(fake.requests, isEmpty);
    },
  );

  test(
    'loopback and HTTPS keep carrying the JWT with the policy configured',
    () async {
      client.setAllowLocalNetworkCleartextCredentials(false);

      client.setBaseUrl(loopback);
      await withFakeHttp(fake, () => client.get('/plain'));
      client.setBaseUrl('https://api.example.com');
      await withFakeHttp(fake, () => client.get('/plain'));

      expect(fake.requests, hasLength(2));
      for (final request in fake.requests) {
        expect(
          (request as http.Request).headers['Authorization'],
          'Bearer $jwt',
        );
      }
    },
  );

  test('LAN consent stays with the password tier, not the JWT tier', () async {
    client.setBaseUrl(lanCleartext);
    client.setAllowLocalNetworkCleartextCredentials(false);

    // A real session cannot exist on an unopted-in LAN target: the password
    // tier refuses it first. This tier therefore does not re-decide LAN
    // consent — it adds only the absolute public-cleartext refusal.
    await withFakeHttp(fake, () => client.get('/plain'));
    expect(fake.requests, hasLength(1));
    expect(
      (fake.requests.single as http.Request).headers['Authorization'],
      'Bearer $jwt',
    );

    client.setAllowLocalNetworkCleartextCredentials(true);
    await withFakeHttp(fake, () => client.get('/plain'));
    expect(fake.requests, hasLength(2));
  });

  test(
    'a path that rewrites the authority cannot hide the JWT destination',
    () async {
      client.setBaseUrl(loopback);
      client.setAllowLocalNetworkCleartextCredentials(false);

      await expectLater(
        () => withFakeHttp(fake, () => client.get('@public.example/plain')),
        throwsA(
          isA<CleartextCredentialsBlocked>()
              .having((e) => e.zone, 'zone', NetworkZone.publicNetwork)
              .having((e) => e.url, 'url', contains('public.example')),
        ),
      );
      expect(fake.requests, isEmpty);
    },
  );

  test('an unauthenticated request has no JWT to refuse', () async {
    client.setToken(null);
    client.setBaseUrl(publicCleartext);
    client.setAllowLocalNetworkCleartextCredentials(false);

    // The public root probe and other token-free reads carry no credential and
    // stay reachable so the connect screen can still explain the refusal.
    await withFakeHttp(fake, () => client.get('/plain'));
    expect(fake.requests, hasLength(1));
    expect(
      (fake.requests.single as http.Request).headers,
      isNot(containsPair('Authorization', anything)),
    );
  });
}
