import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ApiClient base URL handling', () {
    test('defaults to localhost:8000', () {
      final client = ApiClient();
      expect(client.baseUrl, 'http://localhost:8000');
    });

    test('trailing slash is stripped when set', () {
      final client = ApiClient();
      client.setBaseUrl('http://192.168.1.10:4464/');

      expect(client.baseUrl, 'http://192.168.1.10:4464');
    });

    test('a URL without a trailing slash is unchanged', () {
      final client = ApiClient();
      client.setBaseUrl('http://192.168.1.10:4464');

      expect(client.baseUrl, 'http://192.168.1.10:4464');
    });
  });

  group('ApiClient token handling', () {
    test('setToken stores the token and derives a 32-byte key', () {
      final client = ApiClient();
      expect(client.token, isNull);
      expect(client.derivedKey, isNull);

      client.setToken('a.jwt.token');

      expect(client.token, 'a.jwt.token');
      expect(client.derivedKey, isNotNull);
      expect(client.derivedKey!.length, 32);
    });

    test('setToken(null) clears both token and derived key', () {
      final client = ApiClient();
      client.setToken('a.jwt.token');

      client.setToken(null);

      expect(client.token, isNull);
      expect(client.derivedKey, isNull);
    });
  });

  group('ApiException', () {
    test('exposes status code and message with a readable toString', () {
      final exception = ApiException(401, 'Unauthorized');

      expect(exception.statusCode, 401);
      expect(exception.message, 'Unauthorized');
      expect(exception.toString(), 'ApiException(401): Unauthorized');
    });

    test('onUnauthorized callback can be registered', () {
      final client = ApiClient();
      var calls = 0;
      client.onUnauthorized = (message, token) => calls++;

      client.onUnauthorized?.call('', null);

      expect(calls, 1);
    });
  });
}
