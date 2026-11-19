/// Service-layer edges the existing CRUD/URL tests never drive. Both groups
/// below lock behaviour that is *currently observable* in this branch while a
/// fix is pending on a sibling branch; the tripwire cases are documented in
/// UX-REVIEW.md with instructions for strengthening them once the fix lands.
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

    test('a single-segment id with a colon uses the path endpoint unchanged',
        () async {
      fake.jsonPost('/providers/openai/test-model/gpt-4o:latest', {
        'provider': 'openai',
        'model': 'gpt-4o:latest',
        'available': true,
      });

      final result = await withFakeHttp(
        fake,
        () => service.testModel('openai', 'gpt-4o:latest'),
      );

      expect(fake.requests.single.method, 'POST');
      expect(onlyRequest().path, '/providers/openai/test-model/gpt-4o:latest');
      // testModel sends no body; the backend reads the model from the path.
      final request = fake.requests.single as http.Request;
      expect(request.body, isEmpty);
      expect(result['model'], 'gpt-4o:latest');
      expect(result['available'], isTrue);
    });

    /// Tripwire: FastAPI's `{model}` path parameter matches one segment, but
    /// shipped ids like `openai/gpt-4o-mini` contain a slash. The current code
    /// interpolates the id raw, so the request carries two extra path segments
    /// and the backend returns 404. See UX-REVIEW.md "testModel with a
    /// slash-containing model id". Once the body-based fallback is merged,
    /// assert `POST /providers/openai/test` with `{'model': ...}` instead.
    test('a slash-containing id is split into extra path segments', () async {
      const model = 'openai/gpt-4o-mini';
      final brokenPath = '/providers/openai/test-model/$model';
      fake.jsonPost(brokenPath, {'detail': 'Not Found'}, statusCode: 404);

      await withFakeHttp(
        fake,
        () async {
          try {
            await service.testModel('openai', model);
          } on ApiException catch (e) {
            expect(e.statusCode, 404);
          }
        },
      );

      expect(onlyRequest().path, brokenPath);
      // No fallback to the body-based endpoint is attempted today.
      expect(fake.callCount('POST', '/providers/openai/test'), 0);
    });

    /// Tripwire for the empty-id branch of the same pending fix. Today an
    /// empty model produces a trailing slash; the fix routes it through the
    /// body-based test endpoint so the backend can return its 400 "model
    /// required" style error instead. See UX-REVIEW.md.
    test('an empty model id produces a trailing-slash path', () async {
      fake.jsonPost('/providers/openai/test-model/', {'detail': 'Not Found'},
          statusCode: 404);

      await withFakeHttp(
        fake,
        () async {
          try {
            await service.testModel('openai', '');
          } on ApiException catch (e) {
            expect(e.statusCode, 404);
          }
        },
      );

      expect(onlyRequest().path, '/providers/openai/test-model/');
      expect(fake.callCount('POST', '/providers/openai/test'), 0);
    });
  });

  group('SettingsService response coercion', () {
    late SettingsService service;
    setUp(() => service = SettingsService(client));

    /// Tripwire: backend config values are declared `str`, but an unset key
    /// can come back as JSON null. `v.toString()` turns that into the literal
    /// four-character string "null", which the UI shows and a later PUT echoes
    /// back as a real value. The pending fe-api fix maps null to ''. See
    /// UX-REVIEW.md "Null settings config values become the string 'null'".
    test('getSettings stringifies a null config value as the literal "null"',
        () async {
      fake.jsonGet('/settings', <String, dynamic>{
        'site_name': 'Cognithor',
        'unset_key': null,
        'max_workers': 4,
      });

      final result = await withFakeHttp(fake, () => service.getSettings());

      expect(fake.callCount('GET', '/settings'), 1);
      expect(result, {
        'site_name': 'Cognithor',
        'unset_key': 'null',
        'max_workers': '4',
      });
    });

    /// Tripwire: updateSettings stringifies the PUT response with the same
    /// helper, so a null echoed by the backend is persisted as "null" too.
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
      expect(result, {'theme': 'dark', 'unset_key': 'null'});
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
