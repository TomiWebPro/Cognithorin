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

  /// The backend derives its AES key from the JWT with SHA-256. The existing
  /// derivation test only checks length and determinism, so swapping in a
  /// different 32-byte digest (or a truncated/length-prefixed variant) would
  /// silently break interoperability. Pin the exact bytes for a known input.
  group('EncryptionService derivation is backend-compatible', () {
    test('deriveKey is the exact SHA-256 digest of the JWT utf-8 bytes', () {
      final hex = EncryptionService.deriveKey('my.jwt.token')
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();

      expect(
        hex,
        'cb9ad7fb92ee30ba3d3b9b51141088946200577ad3966143e238ce5b352b59b8',
      );
    });
  });

  /// GCM protects the IV as well as the ciphertext: flipping an IV byte must
  /// fail authentication just like tampering with the data. The existing
  /// tamper test only mutates `data`, so an implementation that stopped
  /// authenticating the IV would go unnoticed. Empty and large payloads are
  /// also boundary cases for the output-buffer sizing in encrypt/decrypt.
  group('EncryptionService robustness edges', () {
    final key = EncryptionService.deriveKey('edge-jwt');

    test('round-trips an empty plaintext', () {
      final payload = EncryptionService.encrypt('', key);

      expect(
        EncryptionService.decrypt(Map<String, dynamic>.from(payload), key),
        '',
      );
    });

    test('round-trips a multi-kilobyte payload without truncation', () {
      // Use a repeating block containing unicode so byte-length != char-length.
      final plain = ('Cognithor ✅ 漢字 — ' * 600);
      final payload = EncryptionService.encrypt(plain, key);

      expect(plain.length, greaterThan(8192));
      expect(
        EncryptionService.decrypt(Map<String, dynamic>.from(payload), key),
        plain,
      );
    });

    test('rejects a tampered IV (GCM authenticates the nonce too)', () {
      final payload = EncryptionService.encrypt('secret', key);
      final iv = Uint8List.fromList(base64Decode(payload['iv']!));
      iv[0] ^= 0xFF;
      final tampered = <String, dynamic>{
        'iv': base64Encode(iv),
        'data': payload['data'],
      };

      expect(
        () => EncryptionService.decrypt(tampered, key),
        throwsA(anything),
      );
    });

    test('rejects a key that is not a valid AES key length', () {
      final payload = EncryptionService.encrypt('secret', key);

      // 10 bytes is not an AES key size (16/24/32). KeyParameter must reject
      // it loudly rather than silently padding/truncating into a weaker key.
      expect(
        () => EncryptionService.decrypt(
          Map<String, dynamic>.from(payload),
          Uint8List(10),
        ),
        throwsA(anything),
      );
    });
  });
}
