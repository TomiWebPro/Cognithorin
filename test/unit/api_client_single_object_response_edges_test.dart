/// Hermetic tripwires for the *single-object* authenticated response path in
/// `ApiClient._decryptResponse` — the map-path sibling of the already-locked
/// `getList` gaps in `authenticated_list_error_paths_test.dart`.
///
/// Two distinct behaviours of today's implementation are locked here, both
/// reachable only once a token is installed (i.e. in every real post-login
/// call):
///
///  1. **Shape**: `_decryptResponse` casts the decrypted plaintext to
///     `Map<String, dynamic>` *inside* the same `try` that decrypts it. If a
///     backend contract change makes a single-object endpoint answer with a
///     JSON array/scalar/null, that cast throws and control falls into the
///     decrypt-failure branch. There the raw body is still a valid
///     `{"iv","data"}` envelope, so `get()` silently returns the *envelope*
///     instead of the entity. Model parsers then decode it into empty/default
///     records — the object-path counterpart of the list-shape bug.
///
///  2. **Status**: `_decryptResponse` never inspects `statusCode` after a
///     successful decryption. An error response that *is* a valid encrypted
///     envelope with an object plaintext (e.g. a 401 carrying
///     `{"detail": ...}`) is returned as ordinary data: no `ApiException`, no
///     `onUnauthorized`, no session recovery. This refines the older
///     UX-REVIEW claim that "the map path is safe" — that holds only for the
///     *plaintext* error bodies the backend actually ships today.
///
/// Fixes exist on the sibling `build/fe-api` branch (commits 1046461,
/// "report decrypted non-object bodies as shape errors", and the status-gate
/// work) and are awaiting merge into this branch. These tests lock the CURRENT
/// contract; once a fix lands, invert the "returns the envelope/data"
/// expectations to a clear `ApiException` (and an `onUnauthorized` call on
/// 401). See UX-REVIEW.md, "Authenticated single-object responses accept
/// non-object shapes and ignore encrypted error statuses".
///
/// All HTTP is in-memory via [FakeHttp]; no socket, plugin or real timer.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient client;
  late int unauthorizedCalls;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
    unauthorizedCalls = 0;
    client.onUnauthorized = () => unauthorizedCalls++;
    // A token routes every response through the decrypt-first branch under
    // test. This is the state every real endpoint is called in post-login.
    client.setToken('single.object.jwt');
  });

  /// Build a backend `{"iv": ..., "data": ...}` envelope encrypting [value]
  /// with the client's derived key.
  Map<String, String> encrypted(Object? value) => EncryptionService.encrypt(
        jsonEncode(value),
        client.derivedKey!,
      );

  Future<T> run<T>(Future<T> Function() body) => withFakeHttp(fake, body);

  group('a 2xx encrypted non-object body is handed back as the envelope', () {
    test('get with an encrypted JSON array returns the raw iv/data map',
        () async {
      final envelope = encrypted([
        {'agent_id': 'a1'},
        {'agent_id': 'a2'},
      ]);
      fake.jsonGet('/agents/solo', envelope);

      final result = await run(() => client.get('/agents/solo'));

      // The decrypt cast failed, so _handleResponse decoded the *outer* body:
      // the AES envelope, not the array that was encrypted inside it.
      expect(result, envelope);
      expect(result.containsKey('iv'), isTrue);
      expect(result.containsKey('data'), isTrue);
      expect(result.containsKey('agent_id'), isFalse);
    });

    test('get with an encrypted JSON string returns the raw envelope',
        () async {
      final envelope = encrypted('a plain string');
      fake.jsonGet('/string', envelope);

      final result = await run(() => client.get('/string'));

      expect(result, envelope);
    });

    test('get with an encrypted JSON null returns the raw envelope', () async {
      final envelope = encrypted(null);
      fake.jsonGet('/null', envelope);

      final result = await run(() => client.get('/null'));

      expect(result, envelope);
    });

    test('the leaked envelope silently decodes into a default record',
        () async {
      final envelope = encrypted([
        {'agent_id': 'a1', 'name': 'REAL NAME'},
      ]);
      fake.jsonGet('/agents/detail', envelope);

      final result = await run(() => client.get('/agents/detail'));
      final agent = AgentRecord.fromJson(result);

      // No exception: the shape failure is invisible to the caller and the
      // parser produces an empty/default entity instead of the real agent.
      expect(agent.agentId, '');
      expect(agent.name, '');
      expect(agent.contextWindow, 4096);
    });
  });

  group('every single-object verb shares the same shape fallback', () {
    test('post, postForm, put and delete all return the envelope for an '
        'encrypted array', () async {
      final envelope = encrypted([1, 2, 3]);
      fake.jsonPost('/post', envelope);
      fake.jsonPost('/form', envelope);
      fake.jsonPut('/put', envelope);
      fake.jsonDelete('/delete', body: envelope);

      expect(await run(() => client.post('/post', body: {'k': 'v'})), envelope);
      expect(
        await run(() => client.postForm('/form', fields: {'k': 'v'})),
        envelope,
      );
      expect(await run(() => client.put('/put', body: {'k': 'v'})), envelope);
      expect(await run(() => client.delete('/delete')), envelope);
    });
  });

  group('an encrypted error status on the single-object path is accepted '
      'as data', () {
    http.StreamedResponse encryptedError(int status, Object plaintext) =>
        FakeHttp.json(status, encrypted(plaintext));

    test('get returns an encrypted 401 detail map with no exception and no '
        'recovery callback', () async {
      fake.handle(
        'GET',
        '/users/me',
        (_) async => encryptedError(401, {'detail': 'session expired'}),
      );

      final result = await run(() => client.get('/users/me'));

      expect(result, {'detail': 'session expired'});
      expect(unauthorizedCalls, 0);
    });

    test('get returns an encrypted 500 detail map rather than an '
        'ApiException', () async {
      fake.handle(
        'GET',
        '/stats',
        (_) async => encryptedError(500, {'detail': 'db exploded'}),
      );

      final result = await run(() => client.get('/stats'));

      expect(result, {'detail': 'db exploded'});
      expect(unauthorizedCalls, 0);
    });

    test('contrast: a plaintext 401 still throws ApiException and fires '
        'onUnauthorized', () async {
      fake.handle(
        'GET',
        '/users/me',
        (_) async => FakeHttp.json(401, {'detail': 'expired'}),
      );

      Object? caught;
      try {
        await run(() => client.get('/users/me'));
      } catch (e) {
        caught = e;
      }

      expect(caught, isA<ApiException>());
      expect((caught as ApiException).statusCode, 401);
      expect(unauthorizedCalls, 1);
    });
  });
}
