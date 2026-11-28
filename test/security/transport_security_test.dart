/// Locks the client-boundary transport rule for credentials (vision principle
/// #5, "Safe by default"): a username/password sent through the login tier
/// (`ApiClient.postRaw`, used by `AuthService`) may travel over cleartext HTTP
/// only to loopback, or to a local-network target after an explicit, narrowly
/// scoped development opt-in. Public HTTP targets are refused even with the
/// opt-in, and refusal happens before any request reaches the wire.
///
/// All HTTP is hermetic ([FakeHttp]); no socket or plugin channel is used.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  group('TransportSecurity host classification', () {
    test('loopback literals and localhost names are loopback', () {
      for (final url in [
        'http://localhost:8000',
        'http://127.0.0.1:4464',
        'http://127.0.0.42:4464',
        'http://[::1]:8000',
        'http://device.localhost:4464',
      ]) {
        expect(TransportSecurity.hostZone(url), NetworkZone.loopback,
            reason: url);
      }
    });

    test('RFC1918, link-local, ULA and mapped-local IPs are local network', () {
      for (final url in [
        'http://192.168.1.10:4464',
        'http://10.0.0.2:4464',
        'http://172.16.5.4:4464',
        'http://172.31.255.254:4464',
        'http://169.254.7.8:4464',
        'http://[fd00::1]:4464',
        'http://[fe80::1]:4464',
        'http://[::ffff:192.168.1.10]:4464',
      ]) {
        expect(TransportSecurity.hostZone(url), NetworkZone.localNetwork,
            reason: url);
      }
    });

    test('public IPs and DNS names are public, malformed URLs invalid', () {
      for (final url in [
        'http://8.8.8.8:8000',
        'http://203.0.113.4',
        'http://backend.test:4464',
        'https://api.example.com',
        'http://[::2]:4464',
      ]) {
        expect(TransportSecurity.hostZone(url), NetworkZone.publicNetwork,
            reason: url);
      }
      expect(TransportSecurity.hostZone('not a url'), NetworkZone.invalid);
      expect(TransportSecurity.hostZone(''), NetworkZone.invalid);
    });

    test('DNS names with IPv6-local-looking prefixes stay public', () {
      // The ULA (fc00::/7) and link-local (fe80::/10) prefixes are hex
      // *literal* ranges. A hostname that merely starts with those characters
      // is still a DNS name and can resolve anywhere — it must never be
      // classified as a local network just because of its first characters.
      for (final url in [
        'http://fccdn.example.com:4464',
        'http://fd-backend.example',
        'http://fe8relay.example.com:4464',
        'http://feb-mail.test',
        'http://localhost.localdomain:4464',
      ]) {
        expect(TransportSecurity.hostZone(url), NetworkZone.publicNetwork,
            reason: url);
      }
      // Genuine IPv6 literals keep their local classification.
      for (final url in [
        'http://[fd00::1]:4464',
        'http://[fe80::1]:4464',
      ]) {
        expect(TransportSecurity.hostZone(url), NetworkZone.localNetwork,
            reason: url);
      }
    });
  });

  group('TransportSecurity.allowsCredentials', () {
    test('HTTPS is allowed for any well-formed host', () {
      expect(
        TransportSecurity.allowsCredentials('https://api.example.com/token'),
        isTrue,
      );
      expect(
        TransportSecurity.allowsCredentials('https://10.0.0.2:8443/token'),
        isTrue,
      );
    });

    test('HTTP to loopback is allowed with no opt-in', () {
      for (final url in [
        'http://localhost:8000',
        'http://127.0.0.1:4464',
        'http://[::1]:8000',
      ]) {
        expect(TransportSecurity.allowsCredentials(url), isTrue, reason: url);
      }
    });

    test('HTTP to a local network target requires the opt-in', () {
      const url = 'http://192.168.1.10:4464';
      expect(TransportSecurity.allowsCredentials(url), isFalse);
      expect(
        TransportSecurity.allowsCredentials(
          url,
          allowLocalNetworkCleartext: true,
        ),
        isTrue,
      );
    });

    test('the opt-in can never authorize public hosts or malformed URLs', () {
      for (final url in [
        'http://8.8.8.8:8000',
        'http://backend.test:4464',
        'not a url',
      ]) {
        expect(
          TransportSecurity.allowsCredentials(
            url,
            allowLocalNetworkCleartext: true,
          ),
          isFalse,
          reason: url,
        );
      }
    });

    test('the opt-in never authorizes IPv6-prefixed public DNS names', () {
      // Regression: a public hostname starting with fc/fd/fe8 must not become
      // eligible for a plaintext credential just because the LAN opt-in is on.
      for (final url in [
        'http://fccdn.example.com:4464/token',
        'http://fd-backend.example/token',
        'http://fe8relay.example.com:4464/token',
        'http://localhost.localdomain:4464/token',
      ]) {
        expect(
          TransportSecurity.allowsCredentials(
            url,
            allowLocalNetworkCleartext: true,
          ),
          isFalse,
          reason: url,
        );
      }
      // A real ULA/link-local literal is still allowed with the opt-in.
      expect(
        TransportSecurity.allowsCredentials(
          'http://[fd00::1]:4464/token',
          allowLocalNetworkCleartext: true,
        ),
        isTrue,
      );
    });

    test('non-HTTP(S) schemes are refused', () {
      expect(TransportSecurity.allowsCredentials('ws://localhost:8000'), isFalse);
      expect(TransportSecurity.allowsCredentials('file:///tmp/token'), isFalse);
    });
  });

  group('ApiClient credential transport enforcement', () {
    late FakeHttp fake;
    late ApiClient client;

    setUp(() {
      fake = FakeHttp();
      client = ApiClient();
    });

    test('blocked postRaw sends no request at all', () async {
      client.setBaseUrl('http://backend.test:4464');
      await expectLater(
        () => withFakeHttp(
          fake,
          () => client.postRaw('/token', body: {
            'username': 'admin',
            'password': 's3cret',
          }),
        ),
        throwsA(
          isA<CleartextCredentialsBlocked>()
              .having((e) => e.zone, 'zone', NetworkZone.publicNetwork)
              .having((e) => e.url, 'url', 'http://backend.test:4464')
              .having((e) => e.message, 'message', contains('Refusing')),
        ),
      );
      expect(fake.requests, isEmpty);
    });

    test('a local-network target is blocked until explicitly opted in',
        () async {
      client.setBaseUrl('http://192.168.1.10:4464');
      fake.jsonPost('/token', {'access_token': 'lan-jwt'});

      await expectLater(
        () => withFakeHttp(
          fake,
          () => client.postRaw('/token', body: {'username': 'admin'}),
        ),
        throwsA(isA<CleartextCredentialsBlocked>()),
      );
      expect(fake.requests, isEmpty);

      client.setAllowLocalNetworkCleartextCredentials(true);
      expect(client.allowLocalNetworkCleartextCredentials, isTrue);
      final result = await withFakeHttp(
        fake,
        () => client.postRaw('/token', body: {'username': 'admin'}),
      );
      expect(result, {'access_token': 'lan-jwt'});
      expect(fake.requests, hasLength(1));
    });

    test('opt-in does not unlock a public host', () async {
      client.setBaseUrl('http://8.8.8.8:8000');
      client.setAllowLocalNetworkCleartextCredentials(true);
      await expectLater(
        () => withFakeHttp(fake, () => client.postRaw('/token')),
        throwsA(isA<CleartextCredentialsBlocked>()),
      );
      expect(fake.requests, isEmpty);
    });

    test('opt-in does not unlock a public DNS name starting with a ULA prefix',
        () async {
      client.setBaseUrl('http://fccdn.example.com:4464');
      client.setAllowLocalNetworkCleartextCredentials(true);
      await expectLater(
        () => withFakeHttp(
          fake,
          () => client.postRaw('/token', body: {'username': 'admin'}),
        ),
        throwsA(
          isA<CleartextCredentialsBlocked>()
              .having((e) => e.zone, 'zone', NetworkZone.publicNetwork),
        ),
      );
      expect(fake.requests, isEmpty);
    });

    test('the guard follows the base URL at call time, not construction',
        () async {
      fake.jsonPost('/token', {'access_token': 'local-jwt'});
      // Starts loopback: allowed.
      expect(
        await withFakeHttp(
          fake,
          () => client.postRaw('/token', body: {'username': 'admin'}),
        ),
        {'access_token': 'local-jwt'},
      );
      // Retargeted to public cleartext: the next credential POST is refused.
      client.setBaseUrl('http://203.0.113.9:8000');
      await expectLater(
        () => withFakeHttp(fake, () => client.postRaw('/token')),
        throwsA(isA<CleartextCredentialsBlocked>()),
      );
    });
  });

  group('AuthService keeps its no-credentials-on-the-wire contract', () {
    late FakeHttp fake;
    late ApiClient client;
    late AuthService auth;

    setUp(() {
      fake = FakeHttp();
      client = ApiClient();
      auth = AuthService(client);
    });

    test('a refused target fails the login without posting credentials',
        () async {
      client.setBaseUrl('http://backend.test:4464');

      final result = await withFakeHttp(
        fake,
        () => auth.authenticate('admin', 's3cret'),
      );

      expect(result, isNull);
      expect(auth.isLoggedIn, isFalse);
      expect(fake.requests, isEmpty);
      expect(client.token, isNull);
    });

    test('loopback login still sends the exact credential JSON', () async {
      fake.jsonPost('/token', {'access_token': 'loopback-jwt'});

      final result = await withFakeHttp(
        fake,
        () => auth.authenticate('admin', 'pw'),
      );

      expect(result?.accessToken, 'loopback-jwt');
      expect(client.token, 'loopback-jwt');
      final request = fake.requests.single as http.Request;
      expect(request.url.toString(), 'http://localhost:8000/token');
      expect(jsonDecode(request.body), {'username': 'admin', 'password': 'pw'});
    });

    test('HTTPS to a public host is still allowed', () async {
      client.setBaseUrl('https://api.example.com');
      fake.jsonPost('/token', {'access_token': 'tls-jwt'});

      final result = await withFakeHttp(
        fake,
        () => auth.authenticate('admin', 'pw'),
      );

      expect(result?.accessToken, 'tls-jwt');
      expect(fake.requests.single.url.toString(),
          'https://api.example.com/token');
    });
  });
}
