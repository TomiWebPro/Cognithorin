/// Service-layer edges the existing CRUD/URL tests never drive.
///
/// `ProviderService.testModel` routes ids containing path-breaking characters
/// through the body-based `POST /providers/{name}/test` endpoint (which the
/// backend serves with the same result shape), while safe single-segment ids
/// keep using the path route with percent-encoding. The settings coercion
/// group locks null handling in `SettingsService`: a null config value maps
/// to `''`, never the literal string `"null"`.
///
/// All traffic goes through [FakeHttp] in a `http.runWithClient` zone, so no
/// socket or platform channel is touched and the tests stay fast + hermetic.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/services/api_service/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
  });

  Uri onlyRequest() => fake.requests.single.url;

  group('ProviderService.testModel path construction', () {
    late ProviderService service;
    setUp(() => service = ProviderService(client));

    test('a single-segment id with a colon uses the encoded path endpoint',
        () async {
      fake.jsonPost('/providers/openai/test-model/gpt-4o%3Alatest', {
        'provider': 'openai',
        'model': 'gpt-4o:latest',
        'available': true,
      });

      final result = await withFakeHttp(
        fake,
        () => service.testModel('openai', 'gpt-4o:latest'),
      );

      expect(fake.requests.single.method, 'POST');
      // The colon is percent-encoded so the model id stays one path segment.
      expect(onlyRequest().path,
          '/providers/openai/test-model/gpt-4o%3Alatest');
      expect(onlyRequest().pathSegments,
          ['providers', 'openai', 'test-model', 'gpt-4o:latest']);
      // testModel sends no body; the backend reads the model from the path.
      final request = fake.requests.single as http.Request;
      expect(request.body, isEmpty);
      expect(result['model'], 'gpt-4o:latest');
      expect(result['available'], isTrue);
    });

    /// FastAPI's `{model}` path parameter matches one segment, but shipped
    /// ids like `openai/gpt-4o-mini` contain a slash. Such an id is routed
    /// through the body-based `POST /providers/{name}/test` endpoint instead,
    /// which the backend serves with the same `{provider, model, ...result}`
    /// shape — so no request ever carries the id as extra path segments.
    test('a slash-containing id is routed through the body-based endpoint',
        () async {
      const model = 'openai/gpt-4o-mini';
      fake.jsonPost('/providers/openai/test', {
        'provider': 'openai',
        'model': model,
        'available': true,
      });

      final result = await withFakeHttp(
        fake,
        () => service.testModel('openai', model),
      );

      expect(onlyRequest().path, '/providers/openai/test');
      final request = fake.requests.single as http.Request;
      expect(
        jsonDecode(request.body),
        {'model': model},
      );
      expect(result['model'], model);
      expect(result['available'], isTrue);
      // The path route is never attempted for a slash-containing id.
      expect(
        fake.requests
            .where((r) => r.url.path.contains('test-model'))
            .toList(),
        isEmpty,
      );
    });

    /// An empty model is rejected: neither the path route (which cannot match
    /// an empty segment) nor the body route (which treats a falsy model as a
    /// provider-level check with a different shape) can test it.
    test('an empty model id throws ArgumentError without any I/O', () async {
      await expectLater(
        withFakeHttp(fake, () => service.testModel('openai', '')),
        throwsArgumentError,
      );

      expect(fake.requests, isEmpty);
      expect(fake.callCount('POST', '/providers/openai/test'), 0);
    });
  });

  group('SettingsService response coercion', () {
    late SettingsService service;
    setUp(() => service = SettingsService(client));

    /// Backend config values are declared `str`, but an unset key can come back
    /// as JSON null. The merged coercion maps null to `''` so the UI never
    /// shows — and a later PUT never echoes back — the literal four-character
    /// string "null".
    test('getSettings maps a null config value to an empty string', () async {
      fake.jsonGet('/settings', <String, dynamic>{
        'site_name': 'Cognithor',
        'unset_key': null,
        'max_workers': 4,
      });

      final result = await withFakeHttp(fake, () => service.getSettings());

      expect(fake.callCount('GET', '/settings'), 1);
      expect(result, {
        'site_name': 'Cognithor',
        'unset_key': '',
        'max_workers': '4',
      });
    });

    /// updateSettings stringifies the PUT response with the same helper, so a
    /// null echoed by the backend is stored as `''` too.
    test('updateSettings coerces a null response value the same way', () async {
      fake.jsonPut('/settings', <String, dynamic>{
        'theme': 'dark',
        'unset_key': null,
      });

      final result = await withFakeHttp(
        fake,
        () => service.updateSettings({'theme': 'dark'}),
      );

      expect(fake.callCount('PUT', '/settings'), 1);
      final sent =
          jsonDecode((fake.requests.single as http.Request).body) as Map<String, dynamic>;
      expect(sent, {'theme': 'dark'});
      expect(result, {'theme': 'dark', 'unset_key': ''});
    });

    test('non-string scalars and nested values use Dart toString', () async {
      fake.jsonGet('/settings', <String, dynamic>{
        'ratio': 0.5,
        'enabled': true,
        'nested': {'a': 1},
      });

      final result = await withFakeHttp(fake, () => service.getSettings());

      // This is the general rule the null case above falls out of: every value
      // is stringified via Dart's toString, not JSON-encoded.
      expect(result, {
        'ratio': '0.5',
        'enabled': 'true',
        'nested': '{a: 1}',
      });
    });
  });
}
