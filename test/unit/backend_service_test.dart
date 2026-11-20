import 'dart:async';
import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Hermetic [BackendConnectionService]: every secure-storage read/write is
/// backed by an in-memory map and every HTTP call is routed through
/// [FakeHttp] via [withFakeHttp]. No platform channel or socket is touched.
class TestBackendService extends BackendConnectionService {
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
  late TestBackendService service;

  const rootBody = <String, dynamic>{
    'message': 'Cognithor backend',
    'status': 'ok',
    'version': '2.0.0',
    'timestamp': '2026-11-19T00:00:00Z',
  };

  setUp(() {
    fake = FakeHttp();
    service = TestBackendService();
  });

  group('tryConnect', () {
    test('without credentials reports connected and parses backend info',
        () async {
      fake.jsonGet('', rootBody);

      final result = await withFakeHttp(
        fake,
        () => service.tryConnect('http://backend.test:4464'),
      );

      expect(result, isTrue);
      expect(service.status, ConnectionStatus.connected);
      expect(service.isConnected, isTrue);
      expect(service.currentUrl, 'http://backend.test:4464');
      expect(service.error, isNull);
      expect(service.backendInfo!.message, 'Cognithor backend');
      expect(service.backendInfo!.version, '2.0.0');
      expect(service.backendInfo!.status, 'ok');
      expect(service.backendInfo!.timestamp, '2026-11-19T00:00:00Z');
      expect(fake.wasCalled('GET', ''), isTrue);
    });

    test('a non-200 root response fails with the status message', () async {
      fake.jsonGet('', {'detail': 'unavailable'}, statusCode: 503);

      final result = await withFakeHttp(
        fake,
        () => service.tryConnect('http://backend.test'),
      );

      expect(result, isFalse);
      expect(service.status, ConnectionStatus.failed);
      expect(service.error, 'Server returned status 503');
      expect(service.backendInfo, isNull);
    });

    test('a malformed root body fails through the catch path', () async {
      fake.handle('GET', '', (_) async => FakeHttp.json(200, 'not-json'));

      final result = await withFakeHttp(
        fake,
        () => service.tryConnect('http://backend.test'),
      );

      expect(result, isFalse);
      expect(service.status, ConnectionStatus.failed);
      expect(service.error, contains('FormatException'));
    });

    test('a thrown transport error is reported without bubbling', () async {
      fake.handle(
        'GET',
        '',
        (_) async => throw Exception('socket closed'),
      );

      final result = await withFakeHttp(
        fake,
        () => service.tryConnect('http://backend.test'),
      );

      expect(result, isFalse);
      expect(service.status, ConnectionStatus.failed);
      expect(service.error, contains('socket closed'));
    });

    test('with credentials logs in and verifies the authenticated channel',
        () async {
      fake.jsonGet('', rootBody);
      fake.jsonPost('/token', {'access_token': 'jwt-abc'});
      fake.jsonGet('/users/me', {'username': 'admin'});

      final result = await withFakeHttp(
        fake,
        () => service.tryConnect(
          'http://backend.test:4464',
          username: 'admin',
          password: 'pw',
        ),
      );

      expect(result, isTrue);
      expect(service.status, ConnectionStatus.connected);
      expect(service.token, 'jwt-abc');
      expect(service.store['token'], 'jwt-abc');
      expect(fake.callCount('POST', '/token'), 1);
      final meRequest =
          fake.requests.firstWhere((r) => r.url.path == '/users/me');
      expect(meRequest.headers['Authorization'], 'Bearer jwt-abc');
    });

    test('a username without a password connects anonymously', () async {
      fake.jsonGet('', rootBody);

      final result = await withFakeHttp(
        fake,
        () => service.tryConnect(
          'http://backend.test',
          username: 'admin',
        ),
      );

      expect(result, isTrue);
      expect(service.status, ConnectionStatus.connected);
      // Credentials are only acted on when BOTH halves are present.
      expect(fake.wasCalled('POST', '/token'), isFalse);
      expect(fake.wasCalled('GET', '/users/me'), isFalse);
      expect(service.token, isNull);
      expect(service.store.containsKey('token'), isFalse);
    });

    test('a password without a username connects anonymously', () async {
      fake.jsonGet('', rootBody);

      final result = await withFakeHttp(
        fake,
        () => service.tryConnect(
          'http://backend.test',
          password: 'pw',
        ),
      );

      expect(result, isTrue);
      expect(service.status, ConnectionStatus.connected);
      expect(fake.wasCalled('POST', '/token'), isFalse);
      expect(fake.wasCalled('GET', '/users/me'), isFalse);
      expect(service.token, isNull);
      expect(service.store.containsKey('token'), isFalse);
    });

    test('a failed token request fails authentication', () async {
      fake.jsonGet('', rootBody);
      fake.jsonPost('/token', {'detail': 'bad creds'}, statusCode: 401);

      final result = await withFakeHttp(
        fake,
        () => service.tryConnect(
          'http://backend.test',
          username: 'admin',
          password: 'bad',
        ),
      );

      expect(result, isFalse);
      expect(service.status, ConnectionStatus.failed);
      expect(service.error, 'Authentication failed');
    });

    test('a token response without access_token fails authentication',
        () async {
      fake.jsonGet('', rootBody);
      fake.jsonPost('/token', {'foo': 'bar'});

      final result = await withFakeHttp(
        fake,
        () => service.tryConnect(
          'http://backend.test',
          username: 'admin',
          password: 'bad',
        ),
      );

      expect(result, isFalse);
      expect(service.status, ConnectionStatus.failed);
      expect(service.error, 'Authentication failed');
    });

    test('an unavailable authenticated channel fails the connection',
        () async {
      fake.jsonGet('', rootBody);
      fake.jsonPost('/token', {'access_token': 'jwt'});
      fake.jsonGet('/users/me', {'detail': 'forbidden'}, statusCode: 403);

      final result = await withFakeHttp(
        fake,
        () => service.tryConnect(
          'http://backend.test',
          username: 'admin',
          password: 'pw',
        ),
      );

      expect(result, isFalse);
      expect(service.status, ConnectionStatus.failed);
      expect(service.error, 'Authenticated channel not available');
      // The token obtained from /token is retained even though the channel
      // check failed — this is the service's current, observable behaviour.
      expect(service.token, 'jwt');
    });
  });

  group('login', () {
    Future<void> connect() async {
      fake.jsonGet('', rootBody);
      await withFakeHttp(
        fake,
        () => service.tryConnect('http://backend.test:4464'),
      );
    }

    test('posts credentials and persists the returned token', () async {
      await connect();
      fake.jsonPost('/token', {'access_token': 'fresh-jwt'});

      final token = await withFakeHttp(
        fake,
        () => service.login('admin', 's3cret'),
      );

      expect(token, 'fresh-jwt');
      expect(service.store['token'], 'fresh-jwt');
      final req = fake.requests.firstWhere((r) => r.url.path == '/token')
          as http.Request;
      expect(req.headers['Content-Type'], 'application/json');
      expect(jsonDecode(req.body), {
        'username': 'admin',
        'password': 's3cret',
      });
    });

    test('a 200 response without access_token returns null and saves nothing',
        () async {
      await connect();
      fake.jsonPost('/token', {'detail': 'no token issued'});

      final token = await withFakeHttp(
        fake,
        () => service.login('admin', 'pw'),
      );

      expect(token, isNull);
      expect(service.store.containsKey('token'), isFalse);
      expect(fake.callCount('POST', '/token'), 1);
    });

    test('returns null without any I/O when never connected', () async {
      final token = await withFakeHttp(
        fake,
        () => service.login('admin', 'pw'),
      );

      expect(token, isNull);
      expect(fake.requests, isEmpty);
    });

    test('returns null when the token endpoint rejects the credentials',
        () async {
      await connect();
      fake.jsonPost('/token', {'detail': 'bad'}, statusCode: 401);

      final token = await withFakeHttp(
        fake,
        () => service.login('admin', 'bad'),
      );

      expect(token, isNull);
      expect(service.store.containsKey('token'), isFalse);
    });
  });

  group('autoDetect', () {
    test('returns the first reachable default URL', () async {
      fake.handle('GET', '', (req) async {
        if (req.url.host == 'localhost' && req.url.port == 8000) {
          return FakeHttp.json(200, rootBody);
        }
        return FakeHttp.json(500, {'detail': 'down'});
      });

      final detected = await withFakeHttp(fake, () => service.autoDetect());

      expect(detected, 'http://localhost:8000');
      expect(fake.callCount('GET', ''), 6);
      // NOTE: the probes share mutable connection state, so `currentUrl`
      // reflects the last probe to finish, not the returned URL. This race is
      // tracked in UX-REVIEW.md; we lock the reliable return-value contract.
    });

    test('returns null when no default URL is reachable', () async {
      fake.handle(
        'GET',
        '',
        (_) async => FakeHttp.json(500, {'detail': 'down'}),
      );

      final detected = await withFakeHttp(fake, () => service.autoDetect());

      expect(detected, isNull);
      expect(service.status, ConnectionStatus.failed);
    });

    /// UX-REVIEW.md 2026-11-19 "autoDetect leaves shared connection state
    /// pointing at the last probe": every concurrent tryConnect mutates the
    /// same _status/_currentUrl/_backendInfo/_error. Lock the *observable*
    /// consequence with a deterministic completion order so the bug's symptom
    /// is exact and a future fix is directly verifiable.
    test('leaves shared state pointing at the last probe to finish', () async {
      const defaultUrls = [
        'http://localhost:4464',
        'http://localhost:8000',
        'http://127.0.0.1:4464',
        'http://127.0.0.1:8000',
        'http://localhost:8080',
        'http://127.0.0.1:8080',
      ];

      // One completer per default URL lets us choose exactly which probe
      // finishes last. Only the first and last URLs answer successfully.
      final completers = <String, Completer<http.StreamedResponse>>{};
      for (final url in defaultUrls) {
        final uri = Uri.parse(url);
        completers['${uri.host}:${uri.port}'] =
            Completer<http.StreamedResponse>();
      }
      fake.handle('GET', '', (req) {
        final key = '${req.url.host}:${req.url.port}';
        return completers[key]!.future;
      });

      final pending = withFakeHttp(fake, () => service.autoDetect());
      // All six probes are dispatched before any of them completes.
      expect(fake.callCount('GET', ''), defaultUrls.length);

      // Complete every probe except the last in list order, letting each
      // settle fully, so the last one is unambiguously the final writer.
      for (final url in defaultUrls.take(defaultUrls.length - 1)) {
        final uri = Uri.parse(url);
        final isReachable = url == defaultUrls.first;
        completers['${uri.host}:${uri.port}']!.complete(
          FakeHttp.json(
            isReachable ? 200 : 500,
            isReachable
                ? {
                  'message': 'First backend',
                  'status': 'ok',
                  'version': '1',
                  'timestamp': 't',
                }
                : {'detail': 'down'},
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }

      // The last URL is reachable too, but its info must be the one left in
      // shared state even though autoDetect returns the first reachable URL.
      final lastUri = Uri.parse(defaultUrls.last);
      completers['${lastUri.host}:${lastUri.port}']!.complete(
        FakeHttp.json(200, {
          'message': 'Last backend',
          'status': 'ok',
          'version': '2',
          'timestamp': 't',
        }),
      );

      final detected = await pending;

      // The reliable return-value contract: first reachable in list order.
      expect(detected, defaultUrls.first);
      // The raced shared state: currentUrl/status/backendInfo are overwritten
      // by the last probe to finish (the successful one here).
      expect(service.currentUrl, defaultUrls.last);
      expect(service.status, ConnectionStatus.connected);
      expect(service.backendInfo!.message, 'Last backend');
      // A successful probe never clears _error, so the last *failing* probe's
      // message survives even though the service ends up connected.
      expect(service.error, 'Server returned status 500');
    });

    test('probes exactly the six documented default URLs once each', () async {
      fake.handle(
        'GET',
        '',
        (_) async => FakeHttp.json(500, {'detail': 'down'}),
      );

      await withFakeHttp(fake, () => service.autoDetect());

      final probed = fake.requests
          .where((r) => r.method == 'GET' && r.url.path == '')
          .map((r) => r.url.toString())
          .toList();
      expect(probed, [
        'http://localhost:4464',
        'http://localhost:8000',
        'http://127.0.0.1:4464',
        'http://127.0.0.1:8000',
        'http://localhost:8080',
        'http://127.0.0.1:8080',
      ]);
    });

    test('no reachable backend leaves status and error from the last probe',
        () async {
      fake.handle(
        'GET',
        '',
        (_) async => FakeHttp.json(500, {'detail': 'down'}),
      );

      final detected = await withFakeHttp(fake, () => service.autoDetect());

      expect(detected, isNull);
      expect(service.currentUrl, 'http://127.0.0.1:8080');
      expect(service.status, ConnectionStatus.failed);
      expect(service.error, 'Server returned status 500');
      expect(service.backendInfo, isNull);
    });
  });

  group('unauthorized recovery', () {
    Future<ApiClient> connectedClient() async {
      fake.jsonGet('', rootBody);
      await withFakeHttp(
        fake,
        () => service.tryConnect('http://backend.test:4464'),
      );
      final api = ApiClient();
      api.setBaseUrl('http://backend.test:4464');
      api.setToken('old-jwt');
      service.setApiClient(api);
      return api;
    }

    test('onUnauthorized re-authenticates, saves the token and notifies',
        () async {
      await service.saveCredentials('admin', 'pw');
      final api = await connectedClient();
      fake.jsonPost('/token', {'access_token': 'new-jwt'});
      fake.jsonGet('/users/me', {'username': 'admin'});

      final reconnected = Completer<void>();
      service.onReconnected = reconnected.complete;

      withFakeHttp(fake, () => api.onUnauthorized!.call());
      await reconnected.future.timeout(const Duration(seconds: 2));

      expect(service.token, 'new-jwt');
      expect(service.store['token'], 'new-jwt');
      expect(api.token, 'new-jwt');
      expect(service.status, ConnectionStatus.connected);
      expect(service.error, isNull);
      expect(fake.callCount('POST', '/token'), 1);
    });

    test('onUnauthorized with no saved credentials disconnects', () async {
      final api = await connectedClient();

      final done = Completer<void>();
      service.addListener(() {
        if (!done.isCompleted &&
            service.status == ConnectionStatus.disconnected) {
          done.complete();
        }
      });

      withFakeHttp(fake, () => api.onUnauthorized!.call());
      await done.future.timeout(const Duration(seconds: 2));

      expect(service.status, ConnectionStatus.disconnected);
      expect(service.error, 'Authentication failed');
      expect(fake.requests.where((r) => r.url.path == '/token'), isEmpty);
    });

    test('a failed re-login leaves the service disconnected', () async {
      await service.saveCredentials('admin', 'pw');
      final api = await connectedClient();
      fake.jsonPost('/token', {'detail': 'expired'}, statusCode: 401);

      final done = Completer<void>();
      service.addListener(() {
        if (!done.isCompleted &&
            service.status == ConnectionStatus.disconnected) {
          done.complete();
        }
      });

      withFakeHttp(fake, () => api.onUnauthorized!.call());
      await done.future.timeout(const Duration(seconds: 2));

      expect(service.status, ConnectionStatus.disconnected);
      expect(service.error, 'Authentication failed');
      expect(api.token, 'old-jwt');
    });
  });

  group('disconnect', () {
    test('clears connection state, credentials and the api client token',
        () async {
      await service.saveCredentials('admin', 'pw');
      fake.jsonGet('', rootBody);
      await withFakeHttp(
        fake,
        () => service.tryConnect('http://backend.test:4464'),
      );
      service.setToken('jwt');
      final api = ApiClient();
      api.setBaseUrl('http://backend.test:4464');
      api.setToken('jwt');
      service.setApiClient(api);

      service.disconnect();

      expect(service.status, ConnectionStatus.disconnected);
      expect(service.currentUrl, isNull);
      expect(service.backendInfo, isNull);
      expect(service.error, isNull);
      expect(service.token, isNull);
      expect(service.store, isEmpty);
      expect(api.token, isNull);
    });
  });

  group('OnboardingPasskey', () {
    test('fromJson applies defaults for missing fields', () {
      final passkey = OnboardingPasskey.fromJson({'host': '10.0.0.5'});

      expect(passkey.host, '10.0.0.5');
      expect(passkey.port, 8000);
      expect(passkey.username, '');
      expect(passkey.password, '');
      expect(passkey.encryptionAvailable, isTrue);
    });

    test('decode parses a base64-encoded passkey (standard and URL-safe)',
        () {
      final json = <String, dynamic>{
        'host': '10.0.0.5',
        'port': 4464,
        'username': 'admin',
        'password': 's3cret',
        'encryption_available': false,
      };
      final payload = utf8.encode(jsonEncode(json));

      for (final encoded in [base64.encode(payload), base64Url.encode(payload)]) {
        final passkey = OnboardingPasskey.decode(encoded);
        expect(passkey, isNotNull);
        expect(passkey!.host, '10.0.0.5');
        expect(passkey.port, 4464);
        expect(passkey.username, 'admin');
        expect(passkey.password, 's3cret');
        expect(passkey.encryptionAvailable, isFalse);
      }
    });

    test('decode returns null for malformed or non-map payloads', () {
      expect(OnboardingPasskey.decode('!!!not-base64!!!'), isNull);
      expect(
        OnboardingPasskey.decode(base64.encode(utf8.encode('not json'))),
        isNull,
      );
      expect(
        OnboardingPasskey.decode(base64.encode(utf8.encode('[1,2,3]'))),
        isNull,
      );
    });

    test('isPasskeyFormat detects decodable base64', () {
      expect(
        OnboardingPasskey.isPasskeyFormat(base64.encode(utf8.encode('x'))),
        isTrue,
      );
      expect(OnboardingPasskey.isPasskeyFormat('not base64!'), isFalse);
    });
  });
}
