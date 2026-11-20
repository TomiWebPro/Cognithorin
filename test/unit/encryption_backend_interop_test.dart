/// Cross-language encryption wire-format interoperability locks.
///
/// Every other encryption test in this suite builds its fixtures with
/// [EncryptionService.encrypt] and verifies them with [EncryptionService.decrypt]
/// — a self-consistent loop. If both halves drifted the same way (a different
/// nonce size, tag length, digest input or base64 alphabet), those tests would
/// stay green while the app could no longer talk to the backend.
///
/// The fixtures below were generated once from the backend's real
/// implementation (`/home/tomi/Cognithor/api_service/encryption.py`, read-only
/// reference), which uses `hashlib.sha256(jwt).digest()` as an AES-256 key and
/// `cryptography`'s `AESGCM` with a 12-byte IV and no AAD. The IVs are fixed
/// here so the ciphertexts are deterministic; production uses a random IV.
/// No network, plugin channel or clock is involved — this is a pure unit test.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/agent_service.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

void main() {
  /// Fixture 1 — ASCII list body, produced by the backend with:
  ///   jwt  = 'interop.backend.jwt'
  ///   iv   = bytes 0..11
  ///   json = '[{"agent_id":"a1","name":"Alpha"}]'
  const asciiJwt = 'interop.backend.jwt';
  const asciiIv = 'AAECAwQFBgcICQoL';
  const asciiData =
      'hUFIhVl+Fvg3YGLftyr7jAkwxZ2cQX9rP+wF6j3sZ7jVLKW6dVX0kefjc5wWki6vmlE=';
  const asciiPlain = '[{"agent_id":"a1","name":"Alpha"}]';

  /// Fixture 2 — UTF-8 (CJK + emoji + accents), produced with a different JWT
  /// so the two fixtures also lock per-token key derivation.
  const unicodeJwt = 'unicode.backend.jwt';
  const unicodeIv = 'Dx4tPEtaaXiHlqW0';
  const unicodeData =
      '+j6bd5qtimnE0ZtmJVde8nIe6hv44FG91Au1aGxdU6DcoZenLHpk+8JBElkHg2hEZJ9/HaqEhOScbnx+BZxT6EKvyy9wyTNrZw==';
  const unicodePlain =
      '[{"agent_id":"漢字","name":"Cognithor ✅ ünïcøde"}]';

  Map<String, dynamic> payload(String iv, String data) =>
      <String, dynamic>{'iv': iv, 'data': data};

  group('deriveKey matches the backend digest byte-for-byte', () {
    test('a known JWT derives the exact SHA-256 digest the backend uses', () {
      final hex = EncryptionService.deriveKey(asciiJwt)
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();

      // hashlib.sha256(b'interop.backend.jwt').hexdigest()
      expect(hex,
          '196a8002e6944fb0043f7aca9f12aa773d2194ef18a801f8d93085964793047f');
    });

    test('different JWTs derive different keys on both fixtures', () {
      expect(EncryptionService.deriveKey(asciiJwt),
          isNot(EncryptionService.deriveKey(unicodeJwt)));
    });
  });

  group('the client decrypts real backend ciphertext', () {
    test('ASCII backend payload decrypts to the exact plaintext JSON', () {
      expect(
        EncryptionService.decrypt(
          payload(asciiIv, asciiData),
          EncryptionService.deriveKey(asciiJwt),
        ),
        asciiPlain,
      );
    });

    test('UTF-8 backend payload decrypts without mangling multibyte text', () {
      expect(
        EncryptionService.decrypt(
          payload(unicodeIv, unicodeData),
          EncryptionService.deriveKey(unicodeJwt),
        ),
        unicodePlain,
      );
    });

    test('a backend payload cannot be read with a different token key', () {
      expect(
        () => EncryptionService.decrypt(
          payload(asciiIv, asciiData),
          EncryptionService.deriveKey(unicodeJwt),
        ),
        throwsA(anything),
      );
    });
  });

  /// The backend middleware encrypts *every* JSON response for an authenticated
  /// request, for both list and single-object endpoints. Feeding the exact
  /// backend bytes into [FakeHttp] proves [ApiClient] unwraps them correctly —
  /// not just the static [EncryptionService] helper.
  group('ApiClient consumes backend-encrypted responses on the wire', () {
    late FakeHttp fake;
    late ApiClient client;

    setUp(() {
      fake = FakeHttp();
      client = ApiClient();
      client.setToken(asciiJwt);
    });

    test('a backend-encrypted list response is decrypted and parsed', () async {
      fake.jsonGet('/agents', payload(asciiIv, asciiData));

      final list = await withFakeHttp(
        fake,
        () => client.getList('/agents'),
      );

      expect(list, hasLength(1));
      expect((list.single as Map<String, dynamic>)['agent_id'], 'a1');
      expect((list.single as Map<String, dynamic>)['name'], 'Alpha');
    });

    test('a backend-encrypted single object is decrypted and parsed', () async {
      // A separate backend ciphertext for a single-object JSON body, same JWT.
      // Generated with the backend algorithm and a fixed IV (bytes 20..31).
      fake.jsonGet('/agents/a1', payload(
        'FBUWFxgZGhscHR4f',
        '3C3qH8TDI8Bp55g6XP9EAb6ElOOk7ESwjRDunBCSPPPDAxffPiXCtgPiOMelohLA',
      ));

      final obj = await withFakeHttp(
        fake,
        () => client.get('/agents/a1'),
      );

      expect(obj['agent_id'], 'a1');
      expect(obj['name'], 'Alpha');
    });

    test('AgentService still parses records out of backend ciphertext',
        () async {
      fake.jsonGet('/agents', payload(asciiIv, asciiData));
      final service = AgentService(client);

      final agents = await withFakeHttp(fake, () => service.getAgents());

      expect(agents, hasLength(1));
      expect(agents.single, isA<AgentRecord>());
      expect(agents.single.agentId, 'a1');
      expect(agents.single.name, 'Alpha');
    });
  });

  /// The reverse direction: bytes the frontend writes must match the shape the
  /// backend middleware decrypts (12-byte nonce, AES-GCM tag appended to the
  /// ciphertext, standard base64). Pinning those sizes catches an algorithm
  /// swap that the self round-trip tests cannot see.
  group('frontend writes the backend wire shape', () {
    final key = EncryptionService.deriveKey('write.jwt');

    test('encrypt emits a 12-byte IV and a tag-extended ciphertext', () {
      const plain = '{"name":"Alpha"}';
      final wire = EncryptionService.encrypt(plain, key);

      final iv = base64Decode(wire['iv']!);
      final data = base64Decode(wire['data']!);
      expect(iv, hasLength(12));
      // AES-GCM appends a 128-bit (16-byte) authentication tag.
      expect(data, hasLength(utf8.encode(plain).length + 16));
      // Recoverable with the same derived key (structural + functional lock).
      expect(
        EncryptionService.decrypt(Map<String, dynamic>.from(wire), key),
        plain,
      );
    });

    test('encrypt uses the standard base64 alphabet the backend decodes', () {
      // The backend calls base64.b64decode (standard alphabet). A switch to
      // base64url (- and _) would still round-trip in Dart but break the wire.
      final wire = EncryptionService.encrypt('payload', key);
      for (final field in ['iv', 'data']) {
        expect(wire[field], isNot(contains('-')));
        expect(wire[field], isNot(contains('_')));
      }
    });
  });
}
