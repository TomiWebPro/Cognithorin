/// Locks the *authenticated read* contract of [SettingsService] — the one
/// service whose reads had never been exercised with a token installed.
///
/// The sibling batches cover the surrounding seams but leave this one dark:
///
///   * `settings_service_test.dart` drives every SettingsService read with a
///     bare (plaintext) client — no derived key, no bearer header;
///   * `authenticated_settings_writes_test.dart` proves the same service's
///     writes encrypt their bodies once a token is set;
///   * `authenticated_read_paths_test.dart` locks the authenticated reads of
///     ProviderService / AppService / RuntimeService, including the documented
///     `getList` error asymmetry (UX-REVIEW.md).
///
/// In production the Settings shell and SecurityTab only run *after* login, so
/// `ApiClient` decrypts each response before the service maps it. These tests
/// compose [SettingsService] with a token-bearing [ApiClient] and [FakeHttp],
/// assert the exact plaintext the service receives, and pin where the map path
/// (`get`/`_decryptResponse`) and the list path (`getList`) diverge on errors.
/// All traffic is in-memory; no socket, plugin channel or real timer.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/settings_service.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// A backend error response carrying a `detail` but none of the `iv`/`data`
/// fields an encrypted envelope has. Built directly because [FakeHttp.json]
/// cannot set a non-2xx status with this body shape.
http.StreamedResponse plainError(int status, String detail) =>
    http.StreamedResponse(
      http.ByteStream.fromBytes(utf8.encode(jsonEncode({'detail': detail}))),
      status,
      headers: const {'content-type': 'application/json'},
    );

void main() {
  late FakeHttp fake;
  late ApiClient client;
  late SettingsService service;

  const token = 'settings.read.jwt';

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
    // A derived key routes every response through the decrypt-first branches
    // under test and attaches the bearer header to every request.
    client.setToken(token);
    service = SettingsService(client);
  });

  /// The `{"iv": ..., "data": ...}` envelope a backend returns for an
  /// authenticated endpoint, encrypted with the client's derived key.
  Map<String, String> encrypted(Object value) => EncryptionService.encrypt(
        jsonEncode(value),
        client.derivedKey!,
      );

  http.Request requestAt(int index) => fake.requests[index] as http.Request;

  group('authenticated SettingsService reads decrypt responses', () {
    test('getSettings decrypts an encrypted map and stringifies its values',
        () async {
      fake.jsonGet('/settings', encrypted({
        'site_name': 'Cognithor',
        'max_workers': 4,
        'ratio': 0.5,
      }));

      final result = await withFakeHttp(fake, () => service.getSettings());

      expect(fake.callCount('GET', '/settings'), 1);
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(requestAt(0).body, isEmpty);
      // Decryption happens in ApiClient (the fake's response is an iv/data
      // envelope); the service still applies its own `toString()`
      // stringification to every (now decrypted) value.
      expect(result, {
        'site_name': 'Cognithor',
        'max_workers': '4',
        'ratio': '0.5',
      });
    });

    test('getSecuritySettings decrypts an encrypted map without stringifying',
        () async {
      fake.jsonGet('/settings/security', encrypted({
        'database_encryption_enabled': true,
        'access_token_expire_minutes': 30,
      }));

      final result =
          await withFakeHttp(fake, () => service.getSecuritySettings());

      expect(fake.callCount('GET', '/settings/security'), 1);
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(requestAt(0).body, isEmpty);
      // Unlike getSettings, this method returns the decrypted map as-is.
      expect(result, {
        'database_encryption_enabled': isTrue,
        'access_token_expire_minutes': 30,
      });
    });

    test('getUsers decrypts an encrypted list into user maps', () async {
      fake.jsonGet('/settings/users', encrypted([
        {'username': 'admin'},
        {'username': 'guest'},
      ]));

      final result = await withFakeHttp(fake, () => service.getUsers());

      expect(fake.callCount('GET', '/settings/users'), 1);
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(result.map((u) => u['username']), ['admin', 'guest']);
    });

    /// `ApiClient.getList` wraps a non-list payload in a single-element list,
    /// so an encrypted single user still becomes a one-row `getUsers` result
    /// rather than throwing on the service's `cast`. Locked here because every
    /// other getUsers test feeds a real list.
    test('getUsers wraps a single encrypted object into a one-row list',
        () async {
      fake.jsonGet('/settings/users',
          encrypted({'username': 'solo', 'role': 'admin'}));

      final result = await withFakeHttp(fake, () => service.getUsers());

      expect(result, [
        {'username': 'solo', 'role': 'admin'},
      ]);
    });
  });

  group('authenticated SettingsService read errors follow the request kind', () {
    /// The map path (`get` -> `_decryptResponse`) catches the decrypt failure
    /// and falls back to `_handleResponse`, so a plaintext error still becomes
    /// a clean ApiException and a 401 still fires recovery.
    test('a plaintext 500 on getSettings yields ApiException with the detail',
        () async {
      fake.handle(
        'GET',
        '/settings',
        (_) async => plainError(500, 'settings down'),
      );

      await expectLater(
        withFakeHttp(fake, () => service.getSettings()),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 500)
            .having((e) => e.message, 'message', 'settings down')),
      );
    });

    test('a plaintext 401 on getSecuritySettings fires onUnauthorized',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = () => unauthorizedCalls++;
      fake.handle(
        'GET',
        '/settings/security',
        (_) async => plainError(401, 'expired'),
      );

      await expectLater(
        withFakeHttp(fake, () => service.getSecuritySettings()),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)),
      );

      expect(unauthorizedCalls, 1);
    });

    /// The list path (`getList`) decrypts before checking status and has no
    /// catch (UX-REVIEW.md, "Authenticated `getList` drops errors and disables
    /// 401 recovery"). getUsers rides that path, so the caller sees a decrypt
    /// TypeError instead of an ApiException and recovery never runs.
    test('a plaintext 500 on getUsers leaks a decrypt TypeError', () async {
      fake.handle(
        'GET',
        '/settings/users',
        (_) async => plainError(500, 'users down'),
      );

      await expectLater(
        withFakeHttp(fake, () => service.getUsers()),
        throwsA(isA<TypeError>()),
      );
    });

    test('a plaintext 401 on getUsers never triggers token recovery', () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = () => unauthorizedCalls++;
      fake.handle(
        'GET',
        '/settings/users',
        (_) async => plainError(401, 'expired'),
      );

      await expectLater(
        withFakeHttp(fake, () => service.getUsers()),
        throwsA(isA<TypeError>()),
      );

      expect(unauthorizedCalls, 0);
    });
  });
}
