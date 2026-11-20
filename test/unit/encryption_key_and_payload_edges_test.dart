/// Crypto edges not asserted by `encryption_service_test.dart` or the backend
/// interop test:
///   * `encrypt` rejects an invalid AES key length symmetrically with the
///     already-locked `decrypt` case;
///   * a wrongly-typed `iv`/`data` field fails at the `as String` cast, which
///     is a different failure mode from the locked invalid-base64 case;
///   * `deriveKey` hashes the UTF-8 *bytes* of a non-ASCII JWT — every existing
///     digest fixture is ASCII, so swapping the encoder would go unnoticed;
///   * an empty plaintext produces exactly the 16-byte GCM auth tag.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final key = EncryptionService.deriveKey('key-edge-jwt');

  group('encrypt key validation', () {
    test('rejects a key that is not a valid AES length, like decrypt does', () {
      // Both encrypt and decrypt build the same AEADParameters/KeyParameter.
      // Lock the symmetry so a refactor that pads on one path only is caught.
      expect(
        () => EncryptionService.encrypt('secret', Uint8List(10)),
        throwsA(anything),
      );
    });
  });

  group('decrypt payload field types', () {
    test('a non-String iv fails at the runtime cast, before base64 decoding',
        () {
      expect(
        () => EncryptionService.decrypt(<String, dynamic>{
          'iv': 123,
          'data': 'AAAA',
        }, key),
        throwsA(isA<TypeError>()),
      );
    });

    test('a non-String data fails at the runtime cast', () {
      final payload = EncryptionService.encrypt('secret', key);
      expect(
        () => EncryptionService.decrypt(<String, dynamic>{
          'iv': payload['iv'],
          'data': <int>[1, 2, 3],
        }, key),
        throwsA(isA<TypeError>()),
      );
    });
  });

  group('deriveKey byte fidelity', () {
    test('hashes the UTF-8 bytes of a non-ASCII JWT (backend interop)', () {
      // sha256(utf8('jwt·ü✅')) — pins the encoder, not just determinism.
      final hex = EncryptionService.deriveKey('jwt·ü✅')
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();

      expect(
        hex,
        '6041516f71e3b5ae0428cfb44e50eb6f8b8f863b2e705dd0884b8595471104aa',
      );
    });
  });

  group('encrypt output shape', () {
    test('empty plaintext ciphertext is exactly the 16-byte GCM tag', () {
      final payload = EncryptionService.encrypt('', key);

      expect(base64Decode(payload['data']!).length, 16);
      expect(
        EncryptionService.decrypt(Map<String, dynamic>.from(payload), key),
        '',
      );
    });
  });
}
