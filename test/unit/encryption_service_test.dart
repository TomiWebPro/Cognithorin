import 'dart:convert';
import 'dart:typed_data';

import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EncryptionService.deriveKey', () {
    test('is a deterministic 32-byte SHA-256 digest of the JWT', () {
      final keyA = EncryptionService.deriveKey('my.jwt.token');
      final keyB = EncryptionService.deriveKey('my.jwt.token');

      expect(keyA.length, 32);
      expect(keyA, keyB);
      expect(keyA, isNot(EncryptionService.deriveKey('another.token')));
    });
  });

  group('EncryptionService encrypt/decrypt round-trip', () {
    final key = EncryptionService.deriveKey('test-jwt');

    test('round-trips ASCII plaintext', () {
      final payload = EncryptionService.encrypt('hello world', key);

      expect(payload['iv'], isNotNull);
      expect(payload['data'], isNotNull);
      expect(
        EncryptionService.decrypt(Map<String, dynamic>.from(payload), key),
        'hello world',
      );
    });

    test('round-trips unicode plaintext', () {
      const plain = 'Cognithor ✅ — ünïcøde 漢字';
      final payload = EncryptionService.encrypt(plain, key);

      expect(
        EncryptionService.decrypt(Map<String, dynamic>.from(payload), key),
        plain,
      );
    });

    test('round-trips a JSON object body without loss', () {
      const body = '{"username":"admin","password":"p@ss"}';
      final payload = EncryptionService.encrypt(body, key);
      final decoded = jsonDecode(
        EncryptionService.decrypt(Map<String, dynamic>.from(payload), key),
      ) as Map<String, dynamic>;

      expect(decoded['username'], 'admin');
      expect(decoded['password'], 'p@ss');
    });

    test('uses a fresh 12-byte IV per encryption', () {
      final a = EncryptionService.encrypt('same', key);
      final b = EncryptionService.encrypt('same', key);

      final ivA = base64Decode(a['iv']!);
      final ivB = base64Decode(b['iv']!);
      expect(ivA.length, 12);
      expect(ivB.length, 12);
      expect(ivA, isNot(ivB));
      expect(a['data'], isNot(b['data']));
    });

    test('fails to decrypt with the wrong key', () {
      final payload = EncryptionService.encrypt('secret', key);
      final wrongKey = EncryptionService.deriveKey('wrong-jwt');

      expect(
        () => EncryptionService.decrypt(
          Map<String, dynamic>.from(payload),
          wrongKey,
        ),
        throwsA(anything),
      );
    });

    test('fails to decrypt tampered ciphertext (GCM auth tag)', () {
      final payload = EncryptionService.encrypt('secret', key);
      final bytes = Uint8List.fromList(base64Decode(payload['data']!));
      bytes[0] ^= 0xFF;
      final tampered = <String, dynamic>{
        'iv': payload['iv'],
        'data': base64Encode(bytes),
      };

      expect(
        () => EncryptionService.decrypt(tampered, key),
        throwsA(anything),
      );
    });

    test('rejects a malformed payload', () {
      expect(
        () => EncryptionService.decrypt(<String, dynamic>{
          'iv': '!!!',
          'data': '!!!',
        }, key),
        throwsA(anything),
      );
    });

    test('rejects payloads missing the iv or data key', () {
      final payload = EncryptionService.encrypt('secret', key);

      // A payload from the backend that lacks a required field must fail
      // loudly rather than decrypt into an empty/garbage string.
      expect(
        () => EncryptionService.decrypt(<String, dynamic>{
          'iv': payload['iv'],
        }, key),
        throwsA(anything),
      );
      expect(
        () => EncryptionService.decrypt(<String, dynamic>{
          'data': payload['data'],
        }, key),
        throwsA(anything),
      );
      expect(
        () => EncryptionService.decrypt(<String, dynamic>{}, key),
        throwsA(anything),
      );
    });
  });
}
