/// Locks service-layer contracts that the existing suite already *executes*
/// (so line coverage was 100%) but whose **outcome** no test asserted. Each
/// case is a small, hermetic regression guard around a real, observable
/// contract that a future refactor could silently break:
///
///  * `ApiClient.postRaw`'s decoded return value (and its empty-body fallback),
///    including that it is the deliberate plaintext/auth-free escape hatch.
///  * `ApiClient.getList` wrapping encrypted scalar/null plaintexts into a
///    one-element list — the list-shape asymmetry of the locked map-path bug.
///  * `ApiClient.get` short-circuiting to `{}` for an empty 2xx body even when
///    a token (and therefore a derived key) is installed.
///  * `AgentRecord.toJson` persisting the non-default window/visibility fields
///    that the settings dialogs let a user change on every agent save.
///  * `AgentAppRecord.fromJson` reading the server-owned timestamps — the only
///    path that can populate them, since `toJson` deliberately omits them.
///  * `AppParameter.fromJson` reading a non-default `type` and `description`.
///
/// No sockets, plugins or real timers: all HTTP is in-memory via [FakeHttp].
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  group('ApiClient response decoding', () {
    late FakeHttp fake;
    late ApiClient client;

    setUp(() {
      fake = FakeHttp();
      client = ApiClient();
    });

    test('postRaw returns the decoded 2xx JSON object', () async {
      fake.jsonPost('/raw', {'ok': true, 'id': 7});

      final result = await withFakeHttp(
        fake,
        () => client.postRaw('/raw', body: {'x': 1}),
      );

      expect(result, {'ok': true, 'id': 7});
    });

    test('postRaw returns an empty map for an empty 2xx body', () async {
      fake.handle(
        'POST',
        '/raw-empty',
        (_) async => http.StreamedResponse(
          http.ByteStream.fromBytes(<int>[]),
          200,
        ),
      );

      final result = await withFakeHttp(
        fake,
        () => client.postRaw('/raw-empty'),
      );

      expect(result, isEmpty);
    });

    test('postRaw decodes plaintext without auth even with a token set',
        () async {
      client.setToken('jwt-secret');
      fake.jsonPost('/raw', {'ok': true});

      final result = await withFakeHttp(
        fake,
        () => client.postRaw('/raw', body: {'password': 'plain'}),
      );

      // The return value is the response body verbatim, not the AES envelope
      // that every other authenticated verb would decrypt.
      expect(result, {'ok': true});
      final request = fake.requests.single as http.Request;
      expect(request.headers.containsKey('Authorization'), isFalse);
      expect(request.body, '{"password":"plain"}');
    });

    test('getList wraps encrypted scalar and null plaintexts in a list',
        () async {
      client.setToken('jwt-secret');

      Future<List<dynamic>> listFor(Object? plaintext) {
        final envelope = EncryptionService.encrypt(
          jsonEncode(plaintext),
          client.derivedKey!,
        );
        fake.jsonGet('/scalar', envelope);
        return withFakeHttp(fake, () => client.getList('/scalar'));
      }

      // The list parser accepts any decrypted JSON shape and wraps non-lists.
      // These values then make every service's `e as Map<String, dynamic>`
      // throw downstream — lock the current shape for a future fix to invert.
      expect(await listFor(null), [null]);
      expect(await listFor(42), [42]);
      expect(await listFor('text'), ['text']);
      expect(await listFor(true), [true]);
    });

    test('get returns an empty map for an empty 2xx body with a token set',
        () async {
      client.setToken('jwt-secret');
      fake.handle(
        'GET',
        '/empty',
        (_) async => http.StreamedResponse(
          http.ByteStream.fromBytes(<int>[]),
          200,
        ),
      );

      expect(await withFakeHttp(fake, () => client.get('/empty')), {});
    });
  });

  group('model field persistence', () {
    test('AgentRecord.toJson persists window and visibility overrides', () {
      final agent = AgentRecord(
        agentId: 'a1',
        name: 'Alpha',
        contextWindow: 8192,
        showContextWindow: false,
        showNotes: false,
        showDiary: false,
        showTime: false,
      );

      final json = agent.toJson();
      expect(json['context_window'], 8192);
      expect(json['show_context_window'], isFalse);
      expect(json['show_notes'], isFalse);
      expect(json['show_diary'], isFalse);
      expect(json['show_time'], isFalse);

      // These are exactly the fields the context-window/visibility dialogs
      // change, so a save must round-trip them back to the server value.
      final restored = AgentRecord.fromJson(json);
      expect(restored.contextWindow, 8192);
      expect(restored.showContextWindow, isFalse);
      expect(restored.showNotes, isFalse);
      expect(restored.showDiary, isFalse);
      expect(restored.showTime, isFalse);
    });

    test('AgentAppRecord.fromJson reads the server-owned timestamps', () {
      final link = AgentAppRecord.fromJson({
        'id': 5,
        'agent_id': 'a1',
        'app_id': 'clock',
        'is_enabled': true,
        'installed_at': '2026-11-01T00:00:00Z',
        'updated_at': '2026-11-20T00:00:00Z',
      });

      expect(link.id, 5);
      expect(link.installedAt, '2026-11-01T00:00:00Z');
      expect(link.updatedAt, '2026-11-20T00:00:00Z');

      // toJson omits both, so fromJson is the sole path that populates them.
      final json = link.toJson();
      expect(json.containsKey('installed_at'), isFalse);
      expect(json.containsKey('updated_at'), isFalse);
    });

    test('AppParameter.fromJson reads a non-default type and description',
        () {
      final param = AppParameter.fromJson({
        'name': 'retries',
        'type': 'integer',
        'description': 'Retry count',
        'required': true,
      });

      expect(param.type, 'integer');
      expect(param.description, 'Retry count');
      expect(AppParameter.fromJson({}).description, '');
    });
  });
}
