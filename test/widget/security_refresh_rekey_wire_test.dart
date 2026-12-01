/// Behavior-level coverage for a seam the rest of the suite leaves implicit:
/// SecurityTab's "Refresh Token Now" swaps the token on the shared [ApiClient],
/// but no existing test observes what happens to *subsequent* authenticated
/// work. [ApiClient.setToken] re-derives the AES key from the new JWT, so every
/// later request must carry the NEW bearer token and encrypt/decrypt with the
/// NEW key. The hand-fake SecurityTab tests only assert `client.token`, never
/// the re-key or the wire, so a regression that swaps the token but forgets to
/// re-key (or re-keys from the wrong value) would go unnoticed.
///
/// These tests drive the real [SettingsService] and real [ApiClient] behind the
/// in-memory [FakeHttp] (no sockets, no plugin channels), refresh through the
/// real widget, then perform authenticated CRUD and assert the wire contract.
/// Error paths lock that a rejected / token-less refresh leaves BOTH the token
/// and the derived key untouched.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/services/api_service/settings_service.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:cognithor_frontend/settings/tabs/security_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

const _oldToken = 'old.jwt.token';
const _newToken = 'new.jwt.token';

void main() {
  late FakeHttp fake;
  late ApiClient client;
  late SettingsService settings;
  late Uint8List oldKey;
  late Uint8List expectedNewKey;

  Uint8List aad(String method, String path) =>
      Uint8List.fromList(utf8.encode('$method:$path'));

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
    oldKey = Uint8List.fromList(List.filled(32, 1));
    expectedNewKey = Uint8List.fromList(List.filled(32, 2));
    client.installSession({
      'access_token': _oldToken,
      'transport_key': base64Encode(oldKey),
    });
    settings = SettingsService(client);
  });

  /// Encrypts a JSON value the way a real backend does once a token is set,
  /// returning the AES envelope map the client expects in a 200 response.
  Map<String, String> enc(
    Object value,
    Uint8List key,
    String method,
    String path,
  ) =>
      EncryptionService.encrypt(jsonEncode(value), key, aad: aad(method, path));

  Map<String, dynamic> securityPayload() => <String, dynamic>{
    'access_token_expire_minutes': 10,
    'database_encryption_enabled': false,
    'database_encryption_available': true,
    'keyring_available': true,
  };

  Map<String, dynamic> providerJson() => <String, dynamic>{
    'id': 1,
    'name': 'Refreshed Co',
    'base_url': 'https://api.example.com',
  };

  Future<void> pumpSecurity(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SecurityTab(
            settingsService: settings,
            apiClient: client,
            backendService: BackendConnectionService(),
          ),
        ),
      ),
    );
    await pumpSettled(tester);
  }

  Future<void> tapRefresh(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(OutlinedButton, 'Refresh Token Now'));
    await pumpSettled(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Current password'),
      'test-password',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Refresh token'));
    await pumpSettled(tester);
  }

  http.BaseRequest request(String method, String path) =>
      fake.requests.firstWhere((r) => r.method == method && r.url.path == path);

  /// Serves the settings load, then a successful refresh carrying [newToken].
  /// The refresh response is encrypted with [oldKey] because the client has not
  /// re-keyed yet when [_decryptResponse] runs — this is the real wire shape.
  void serveSuccessfulRefresh() {
    fake.jsonGet(
      '/settings/security',
      enc(securityPayload(), oldKey, 'GET', '/settings/security'),
    );
    fake.jsonPost(
      '/settings/token/refresh',
      enc(
        {
          'access_token': _newToken,
          'transport_key': base64Encode(expectedNewKey),
        },
        oldKey,
        'POST',
        '/settings/token/refresh',
      ),
    );
  }

  group('SecurityTab refresh re-keys the shared client', () {
    testWidgets('a successful refresh makes later reads use the new bearer '
        'token and the re-derived key', (tester) async {
      serveSuccessfulRefresh();
      // Encrypted with the *expected* new key: if the client failed to re-key,
      // getProviders cannot decrypt this and the call throws.
      fake.jsonGet(
        '/providers',
        enc([providerJson()], expectedNewKey, 'GET', '/providers'),
      );

      await withFakeHttp(fake, () async {
        await pumpSecurity(tester);
        await tapRefresh(tester);
      });

      expect(client.token, _newToken);
      expect(client.derivedKey, expectedNewKey);
      expect(client.derivedKey, isNot(oldKey));
      expect(find.text('Token refreshed successfully'), findsOneWidget);

      // The refresh itself still went out with the OLD token.
      final refresh = request('POST', '/settings/token/refresh');
      expect(refresh.headers['Authorization'], 'Bearer $_oldToken');

      // A later authenticated read uses the NEW token on the wire.
      late List<dynamic> providers;
      await withFakeHttp(fake, () async {
        providers = await ProviderService(client).getProviders();
      });
      expect(
        request('GET', '/providers').headers['Authorization'],
        'Bearer $_newToken',
      );
      expect(providers, hasLength(1));
      expect(providers.single.name, 'Refreshed Co');
    });

    testWidgets('a successful refresh makes later writes encrypt with the '
        'new key under the new token', (tester) async {
      serveSuccessfulRefresh();
      fake.jsonPut(
        '/settings/security',
        enc(<String, dynamic>{}, expectedNewKey, 'PUT', '/settings/security'),
      );

      await withFakeHttp(fake, () async {
        await pumpSecurity(tester);
        await tapRefresh(tester);
        await settings.updateSecuritySettings(<String, String>{
          'access_token_expire_minutes': '7.0',
        });
      });

      final put = request('PUT', '/settings/security') as http.Request;
      expect(put.headers['Authorization'], 'Bearer $_newToken');
      // The body is an AES envelope that only the NEW key can open; decrypting
      // with the old key would fail, so this locks the re-key end to end.
      final envelope = jsonDecode(put.body) as Map<String, dynamic>;
      final plaintext = EncryptionService.decrypt(
        envelope,
        expectedNewKey,
        aad: aad('PUT', '/settings/security'),
      );
      expect(jsonDecode(plaintext), <String, dynamic>{
        'access_token_expire_minutes': '7.0',
      });
      expect(
        () => EncryptionService.decrypt(
          envelope,
          oldKey,
          aad: aad('PUT', '/settings/security'),
        ),
        throwsA(anything),
      );
    });

    testWidgets('a rejected refresh keeps the old token AND the old key', (
      tester,
    ) async {
      fake.jsonGet(
        '/settings/security',
        enc(securityPayload(), oldKey, 'GET', '/settings/security'),
      );
      // Plaintext error: _decryptResponse fails to open it and falls back to
      // the normal error path, surfacing the raw backend detail.
      fake.jsonPost('/settings/token/refresh', <String, dynamic>{
        'detail': 'refresh exploded',
      }, statusCode: 500);

      await withFakeHttp(fake, () async {
        await pumpSecurity(tester);
        await tapRefresh(tester);
      });

      expect(client.token, _oldToken);
      expect(client.derivedKey, oldKey);
      expect(
        find.textContaining(
          'Failed to refresh token: ApiException(500): refresh exploded',
        ),
        findsOneWidget,
      );
      expect(find.text('Token refreshed successfully'), findsNothing);
    });

    testWidgets('a refresh response with no token surfaces an error and does '
        'not re-key', (tester) async {
      fake.jsonGet(
        '/settings/security',
        enc(securityPayload(), oldKey, 'GET', '/settings/security'),
      );
      fake.jsonPost(
        '/settings/token/refresh',
        enc(<String, dynamic>{}, oldKey, 'POST', '/settings/token/refresh'),
      );

      await withFakeHttp(fake, () async {
        await pumpSecurity(tester);
        await tapRefresh(tester);
      });

      expect(fake.callCount('POST', '/settings/token/refresh'), 1);
      expect(client.token, _oldToken);
      expect(client.derivedKey, oldKey);
      // A 200 without an access_token is a failure with feedback, not a
      // silent no-op: nothing is rotated and the user is told.
      expect(find.text('Token refreshed successfully'), findsNothing);
      expect(
        find.textContaining(
          'Failed to refresh token: Exception: Refresh response did not '
          'contain an access token',
        ),
        findsOneWidget,
      );
    });
  });
}
