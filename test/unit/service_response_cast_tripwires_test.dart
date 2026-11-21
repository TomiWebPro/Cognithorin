/// Hermetic tripwires for the remaining *service-layer* response readers that
/// apply strict `as T?` / `cast<T>` to independently-versioned backend
/// payloads. The model factories' casts are already locked in
/// `parser_coercion_tripwires_test.dart`, `remaining_model_cast_tripwires_test.dart`
/// and `stats_runtime_cast_tripwires_test.dart`, but the thin shaping layer in
/// the services themselves had no wrong-runtime-type case at all:
///
///   * [RuntimeService.getAgentContext] casts `context`/`last_updated` to
///     `String?`;
///   * [RuntimeService.getAllRuntimes] casts every list element to
///     `Map<String, dynamic>` before handing it to the model factory;
///   * [SettingsService.getUsers] returns a lazy `cast<Map<String, dynamic>>()`
///     view that throws only when an element is read.
///
/// This branch (`build/fe-test`) still builds against those strict casts: a
/// wrongly-typed scalar echo throws a [TypeError]. These tests pin that CURRENT
/// contract so a future coercion pass (the `fe-api` work on sibling branches)
/// has to flip an explicit expectation in the same commit that lands the code —
/// exactly like the DTO cast tripwires in `passkey_info_cast_edges_test.dart`.
///
/// All HTTP is in-memory via [FakeHttp]; no socket, plugin or real timer is
/// touched.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/runtime_service.dart';
import 'package:cognithor_frontend/services/api_service/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
  });

  Future<T> run<T>(Future<T> Function() body) => withFakeHttp(fake, body);

  group('RuntimeService.getAgentContext strict scalar casts', () {
    late RuntimeService service;
    setUp(() => service = RuntimeService(client));

    test('a numeric context echo throws a TypeError', () async {
      fake.jsonGet('/agents/a1/context', {
        'context': 42,
        'last_updated': '2026-01-01T00:00:00Z',
      });

      await expectLater(
        run(() => service.getAgentContext('a1')),
        throwsA(isA<TypeError>()),
      );
    });

    test('a non-string last_updated echo throws a TypeError', () async {
      fake.jsonGet('/agents/a1/context', {
        'context': 'hello',
        'last_updated': 1735689600,
      });

      await expectLater(
        run(() => service.getAgentContext('a1')),
        throwsA(isA<TypeError>()),
      );
    });

    test('contrast: null fields normalise to empty string and null', () async {
      fake.jsonGet('/agents/a1/context', {
        'context': null,
        'last_updated': null,
      });

      final result = await run(() => service.getAgentContext('a1'));

      // The `as String? ?? ''` / `as String?` fallbacks handle null, not a
      // wrong runtime type — this is the behaviour the tripwires above refine.
      expect(result, {'context': '', 'last_updated': isNull});
    });
  });

  group('RuntimeService.getAllRuntimes element cast', () {
    late RuntimeService service;
    setUp(() => service = RuntimeService(client));

    test('a non-map list element throws before the model factory runs',
        () async {
      // The service casts each row with `e as Map<String, dynamic>` in its
      // `.map(...).toList()`. A scalar row therefore fails in the service
      // reader itself, independently of AgentRuntime.fromJson's own casts.
      fake.jsonGet('/agents/runtime', ['not-a-map']);

      await expectLater(
        run(() => service.getAllRuntimes()),
        throwsA(isA<TypeError>()),
      );
    });

    test('contrast: map elements are parsed into runtimes', () async {
      fake.jsonGet('/agents/runtime', [
        {'agent': {'agent_id': 'a1', 'name': 'Alpha'}},
      ]);

      final runtimes = await run(() => service.getAllRuntimes());

      expect(runtimes, hasLength(1));
      expect(runtimes.single.agent.agentId, 'a1');
    });
  });

  group('SettingsService.getUsers lazy element cast', () {
    late SettingsService service;
    setUp(() => service = SettingsService(client));

    test('a non-map element throws when the returned list is read', () async {
      fake.jsonGet('/settings/users', ['not-a-map']);

      final users = await run(() => service.getUsers());

      // `cast<Map<String, dynamic>>()` is a lazy view: the bad element only
      // throws when an element is accessed, not at method-call time.
      expect(() => users.first, throwsA(isA<TypeError>()));
    });

    test('contrast: valid user maps pass through the cast view', () async {
      fake.jsonGet('/settings/users', [
        {'username': 'admin'},
      ]);

      final users = await run(() => service.getUsers());

      expect(users.first, {'username': 'admin'});
    });
  });
}
