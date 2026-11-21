import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Reads the encoded body from the most recent fake request. Top-level
/// `http.post`/`http.put` build an [http.Request] whose `body` is the JSON we
/// care about; keeping this here avoids reaching into FakeHttp internals.
String lastBody(FakeHttp fake) => (fake.requests.last as http.Request).body;

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late SettingsService service;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    service = SettingsService(apiClient);
  });

  group('SettingsService settings', () {
    test('getSettings GETs /settings and stringifies values', () async {
      fake.jsonGet('/settings', {
        'site_name': 'Cognithor',
        'max_workers': 4,
        'ratio': 0.5,
      });

      final result = await withFakeHttp(
        fake,
        () => service.getSettings(),
      );

      expect(fake.callCount('GET', '/settings'), 1);
      expect(result, {
        'site_name': 'Cognithor',
        'max_workers': '4',
        'ratio': '0.5',
      });
    });

    test('updateSettings PUTs the values map as JSON', () async {
      fake.jsonPut('/settings', {'theme': 'dark', 'workers': 2});

      final result = await withFakeHttp(
        fake,
        () => service.updateSettings({'theme': 'dark', 'workers': '2'}),
      );

      expect(fake.callCount('PUT', '/settings'), 1);
      final sent = jsonDecode(lastBody(fake)) as Map<String, dynamic>;
      expect(sent, {'theme': 'dark', 'workers': '2'});
      expect(result, {'theme': 'dark', 'workers': '2'});
    });
  });

  group('SettingsService users', () {
    test('getUsers GETs /settings/users', () async {
      fake.jsonGet('/settings/users', [
        {'username': 'admin'},
        {'username': 'guest'},
      ]);

      final result = await withFakeHttp(fake, () => service.getUsers());

      expect(fake.callCount('GET', '/settings/users'), 1);
      expect(result.map((u) => u['username']), ['admin', 'guest']);
    });

    test('createUser POSTs username and password', () async {
      fake.jsonPost('/settings/users', {'username': 'new', 'created': true});

      await withFakeHttp(
        fake,
        () => service.createUser('new', 'secret'),
      );

      expect(fake.callCount('POST', '/settings/users'), 1);
      expect(jsonDecode(lastBody(fake)), {
        'username': 'new',
        'password': 'secret',
      });
    });

    test('changePassword PUTs old/new password to the me endpoint', () async {
      fake.jsonPut('/settings/users/me/password', {'ok': true});

      await withFakeHttp(
        fake,
        () => service.changePassword('old', 'new'),
      );

      expect(fake.callCount('PUT', '/settings/users/me/password'), 1);
      expect(jsonDecode(lastBody(fake)), {
        'old_password': 'old',
        'new_password': 'new',
      });
    });
  });

  group('SettingsService security', () {
    test('getSecuritySettings GETs /settings/security', () async {
      fake.jsonGet('/settings/security', {
        'database_encryption_enabled': true,
        'access_token_expire_minutes': 10,
      });

      final result = await withFakeHttp(
        fake,
        () => service.getSecuritySettings(),
      );

      expect(fake.callCount('GET', '/settings/security'), 1);
      expect(result['database_encryption_enabled'], isTrue);
      expect(result['access_token_expire_minutes'], 10);
    });

    test('updateSecuritySettings PUTs the supplied map', () async {
      fake.jsonPut('/settings/security', {});

      await withFakeHttp(
        fake,
        () => service.updateSecuritySettings({
          'database_encryption_enabled': 'true',
        }),
      );

      expect(fake.callCount('PUT', '/settings/security'), 1);
      expect(jsonDecode(lastBody(fake)), {
        'database_encryption_enabled': 'true',
      });
    });

    test('refreshToken POSTs to the token refresh endpoint', () async {
      fake.jsonPost('/settings/token/refresh', {'access_token': 'jwt-2'});

      final result = await withFakeHttp(fake, () => service.refreshToken());

      expect(fake.callCount('POST', '/settings/token/refresh'), 1);
      expect(result['access_token'], 'jwt-2');
    });
  });

  group('SettingsService auth header and errors', () {
    test('requests carry the bearer token once one is set', () async {
      apiClient.setToken('my.jwt');
      fake.jsonGet('/settings', {});

      await withFakeHttp(fake, () => service.getSettings());

      final request = fake.requests.single;
      expect(request.headers['Authorization'], 'Bearer my.jwt');
    });

    test('a 401 response calls onUnauthorized', () async {
      var unauthorizedCalls = 0;
      apiClient.onUnauthorized = (message, token) => unauthorizedCalls++;
      fake.jsonGet('/settings', {'detail': 'expired'}, statusCode: 401);

      await expectLater(
        withFakeHttp(fake, () => service.getSettings()),
        throwsA(isA<ApiException>().having(
          (e) => e.statusCode,
          'statusCode',
          401,
        )),
      );

      expect(unauthorizedCalls, 1);
    });
  });
}
