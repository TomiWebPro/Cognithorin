/// Locks the *authenticated* write contract for the service methods the
/// existing encryption batches stop short of.
///
/// `service_encrypted_roundtrip_test.dart` and `authenticated_write_paths_test.dart`
/// prove that `createAgent`, `createProvider`, `installApp`, `updateAgent`,
/// `setAppConfig`, `deleteAgent` and `testProvider` encrypt their bodies and
/// carry the bearer token once a token is installed. The service CRUD tests
/// (`settings_service_test.dart`, `service_crud_test.dart`) cover the remaining
/// writes only with a *bare* client — i.e. plaintext, no token. That leaves the
/// real production path (every write happens after login) unverified for:
///   * every `SettingsService` write (including the password/API-key bearing
///     ones, where leaking plaintext onto the wire would be a security bug),
///   * `ProviderService.updateProvider`, `AppService.updateApp`,
///     `enableApp`/`disableApp` and `uninstallApp`.
///
/// These tests compose each service with a token-bearing [ApiClient] and
/// [FakeHttp], decrypt the recorded request body to assert its exact plaintext,
/// and check that no secret appears in the raw ciphertext. All traffic is
/// in-memory; no socket, plugin channel or real timer is involved.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/services/api_service/settings_service.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient client;

  const token = 'settings.write.jwt';

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
    // A token gives the client a derived key: writes encrypt their bodies and
    // every request carries the bearer header, exactly as after login.
    client.setToken(token);
  });

  http.Request requestAt(int index) => fake.requests[index] as http.Request;

  /// The `{"iv": ..., "data": ...}` envelope the backend returns for an
  /// authenticated endpoint, encrypted with the client's derived key.
  Map<String, String> encrypted(Object value) => EncryptionService.encrypt(
        jsonEncode(value),
        client.derivedKey!,
      );

  /// Decrypt a recorded, encrypted request body back to its plaintext map.
  Map<String, dynamic> plaintextBodyAt(int index) =>
      jsonDecode(EncryptionService.decrypt(
        jsonDecode(requestAt(index).body) as Map<String, dynamic>,
        client.derivedKey!,
      )) as Map<String, dynamic>;

  group('SettingsService writes encrypt bodies and authenticate', () {
    test('updateSettings PUTs an encrypted values map and decrypts the result',
        () async {
      fake.jsonPut('/settings', encrypted({'session_timeout': 30}));
      final service = SettingsService(client);

      final result = await withFakeHttp(
        fake,
        () => service.updateSettings({'session_timeout': '30'}),
      );

      expect(requestAt(0).method, 'PUT');
      expect(requestAt(0).url.path, '/settings');
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(jsonDecode(requestAt(0).body).keys, {'iv', 'data'});
      expect(plaintextBodyAt(0), {'session_timeout': '30'});
      expect(result, {'session_timeout': '30'});
    });

    test('createUser encrypts the new username and password', () async {
      fake.jsonPost('/settings/users', encrypted({'username': 'new-user'}));
      final service = SettingsService(client);

      final result = await withFakeHttp(
        fake,
        () => service.createUser('new-user', 'super-secret'),
      );

      expect(requestAt(0).method, 'POST');
      expect(requestAt(0).url.path, '/settings/users');
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(plaintextBodyAt(0), {
        'username': 'new-user',
        'password': 'super-secret',
      });
      // The raw cipher text must never expose the password.
      expect(requestAt(0).body, isNot(contains('super-secret')));
      expect(result, {'username': 'new-user'});
    });

    test('changePassword encrypts both passwords to the me endpoint',
        () async {
      fake.jsonPut('/settings/users/me/password', encrypted({'ok': true}));
      final service = SettingsService(client);

      final result = await withFakeHttp(
        fake,
        () => service.changePassword('old-secret', 'new-secret'),
      );

      expect(requestAt(0).method, 'PUT');
      expect(requestAt(0).url.path, '/settings/users/me/password');
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(plaintextBodyAt(0), {
        'old_password': 'old-secret',
        'new_password': 'new-secret',
      });
      expect(requestAt(0).body, isNot(contains('old-secret')));
      expect(requestAt(0).body, isNot(contains('new-secret')));
      expect(result, {'ok': true});
    });

    test('updateSecuritySettings PUTs an encrypted map under a token',
        () async {
      fake.jsonPut('/settings/security', encrypted({}));
      final service = SettingsService(client);

      await withFakeHttp(
        fake,
        () => service.updateSecuritySettings({
          'database_encryption_enabled': 'true',
        }),
      );

      expect(requestAt(0).method, 'PUT');
      expect(requestAt(0).url.path, '/settings/security');
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(jsonDecode(requestAt(0).body).keys, {'iv', 'data'});
      expect(plaintextBodyAt(0), {'database_encryption_enabled': 'true'});
    });

    test('refreshToken is a bodyless authenticated POST', () async {
      fake.jsonPost('/settings/token/refresh',
          encrypted({'access_token': 'rotated-jwt'}));
      final service = SettingsService(client);

      final result = await withFakeHttp(fake, () => service.refreshToken());

      expect(requestAt(0).method, 'POST');
      expect(requestAt(0).url.path, '/settings/token/refresh');
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(requestAt(0).body, isEmpty);
      expect(result, {'access_token': 'rotated-jwt'});
    });
  });

  group('remaining app/provider writes encrypt bodies and authenticate', () {
    test('updateProvider encrypts the full record and hides the api key',
        () async {
      fake.jsonPut(
        '/providers/renamed',
        encrypted({
          'id': 3,
          'name': 'Renamed',
          'base_url': 'https://api.example.test',
        }),
      );
      final service = ProviderService(client);
      final record = ProviderRecord(
        name: 'Renamed',
        baseUrl: 'https://api.example.test',
        apiKey: 'sk-private-key',
        models: {'gpt-x': 'gpt-x'},
      );

      final updated = await withFakeHttp(
        fake,
        () => service.updateProvider('renamed', record),
      );

      expect(requestAt(0).method, 'PUT');
      expect(requestAt(0).url.path, '/providers/renamed');
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(jsonDecode(requestAt(0).body).keys, {'iv', 'data'});
      expect(requestAt(0).body, isNot(contains('sk-private-key')));
      final sent = plaintextBodyAt(0);
      expect(sent['name'], 'Renamed');
      expect(sent['api_key'], 'sk-private-key');
      expect(sent['models'], {'gpt-x': 'gpt-x'});
      expect(updated, isA<ProviderRecord>());
      expect(updated.name, 'Renamed');
    });

    test('updateApp encrypts the body to the per-app path', () async {
      fake.jsonPut(
        '/apps/notes',
        encrypted({'app_id': 'notes', 'name': 'Notes'}),
      );
      final service = AppService(client);

      final updated = await withFakeHttp(
        fake,
        () => service.updateApp('notes', {'name': 'Notes'}),
      );

      expect(requestAt(0).method, 'PUT');
      expect(requestAt(0).url.path, '/apps/notes');
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(plaintextBodyAt(0), {'name': 'Notes'});
      expect(updated.name, 'Notes');
    });

    test('enableApp and disableApp are bodyless authenticated PUTs', () async {
      final link = {
        'agent_id': 'a1',
        'app_id': 'notes',
        'is_enabled': true,
      };
      fake.jsonPut('/agents/a1/apps/notes/enable', encrypted(link));
      fake.jsonPut(
        '/agents/a1/apps/notes/disable',
        encrypted({'agent_id': 'a1', 'app_id': 'notes', 'is_enabled': false}),
      );
      final service = AppService(client);

      await withFakeHttp(fake, () async {
        await service.enableApp('a1', 'notes');
        await service.disableApp('a1', 'notes');
      });

      expect(requestAt(0).method, 'PUT');
      expect(requestAt(0).url.path, '/agents/a1/apps/notes/enable');
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(requestAt(0).body, isEmpty);
      expect(requestAt(1).url.path, '/agents/a1/apps/notes/disable');
      expect(requestAt(1).headers['Authorization'], 'Bearer $token');
      expect(requestAt(1).body, isEmpty);
    });

    test('uninstallApp is a bodyless authenticated DELETE', () async {
      fake.jsonDelete('/agents/a1/apps/notes', body: encrypted({}));
      final service = AppService(client);

      await withFakeHttp(fake, () => service.uninstallApp('a1', 'notes'));

      expect(requestAt(0).method, 'DELETE');
      expect(requestAt(0).url.path, '/agents/a1/apps/notes');
      expect(requestAt(0).headers['Authorization'], 'Bearer $token');
      expect(requestAt(0).body, isEmpty);
    });
  });

  group('authenticated settings write errors', () {
    test('a plaintext 401 on a settings PUT still fires recovery', () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      // A plaintext error is not a valid encrypted envelope, so _decryptResponse
      // falls back to _handleResponse, which must still surface the 401.
      fake.handle(
        'PUT',
        '/settings',
        (_) async => http.StreamedResponse(
              http.ByteStream.fromBytes(
                  utf8.encode(jsonEncode({'detail': 'expired'}))),
              401,
              headers: const {'content-type': 'application/json'},
            ),
      );
      final service = SettingsService(client);

      await expectLater(
        withFakeHttp(fake, () => service.updateSettings({'k': 'v'})),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 401)
            .having((e) => e.message, 'message', 'expired')),
      );
      expect(unauthorizedCalls, 1);
    });
  });
}
