/// Service-layer path-parameter edges that the CRUD/URL tests never drive.
///
/// Every service that accepts an id/name interpolates it straight into the URL
/// path with no percent-encoding. `test/unit/service_response_edges_test.dart`
/// already locks this for `ProviderService.testModel`; these tests extend the
/// same tripwire contract to the other callers, which had zero coverage:
///
///   * spaces / unicode are percent-encoded by [Uri.parse], so the wire URL
///     differs from the decoded path - asserted explicitly so a future change
///     to pre-encoding cannot slip through silently;
///   * a value containing '/' becomes extra path segments (FastAPI `{param}`
///     routes match a single segment, so this is the same real bug class as
///     the documented testModel case);
///   * a value containing '?' is parsed as the start of a query, truncating the
///     rest of the path.
///
/// These lock the CURRENT observable behaviour. A fix for this bug class is in
/// flight on the sibling `build/fe-api` branch (percent-encode path params);
/// when it lands, flip the slash/`?` expectations to a single encoded segment.
/// All traffic is in-memory via [FakeHttp] inside `http.runWithClient`, so no
/// socket, plugin channel or timer is touched.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/agent_service.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/services/api_service/runtime_service.dart';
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

  Uri requestAt(int index) => fake.requests[index].url;
  Uri lastUrl() => fake.requests.last.url;

  group('ProviderService path parameters', () {
    test('getProvider percent-encodes a space in the name on the wire',
        () async {
      const name = 'My Provider';
      // FakeHttp dispatches on the *encoded* Uri.path.
      fake.jsonGet('/providers/My%20Provider', {
        'name': name,
        'base_url': 'https://api.acme.test',
      });

      final provider = await withFakeHttp(
        fake,
        () => ProviderService(client).getProvider(name),
      );

      expect(provider.name, name);
      expect(lastUrl().path, '/providers/My%20Provider');
      expect(lastUrl().pathSegments, ['providers', 'My Provider']);
      expect(lastUrl().toString(),
          'http://localhost:8000/providers/My%20Provider');
    });

    test('read, update, delete and probe all interpolate a slash raw',
        () async {
      const name = 'openai/gpt';
      // A slash splits into two segments on the wire; register each verb at
      // that split path so the fake can answer it.
      fake.jsonGet('/providers/openai/gpt', {'name': name});
      fake.jsonPut('/providers/openai/gpt', {'name': name});
      fake.jsonDelete('/providers/openai/gpt');
      fake.jsonPost('/providers/openai/gpt/test', {'ok': true});

      final service = ProviderService(client);
      final record = ProviderRecord(name: name, baseUrl: 'https://x');

      await withFakeHttp(fake, () async {
        await service.getProvider(name);
        await service.updateProvider(name, record);
        await service.deleteProvider(name);
        await service.testProvider(name);
      });

      // Tripwire: all four verbs carry the unencoded id as extra segments,
      // not a single encoded `{name}` segment.
      expect(
        fake.requests.map((r) => '${r.method} ${r.url.path}'),
        [
          'GET /providers/openai/gpt',
          'PUT /providers/openai/gpt',
          'DELETE /providers/openai/gpt',
          'POST /providers/openai/gpt/test',
        ],
      );
      for (final url in fake.requests.map((r) => r.url)) {
        expect(url.pathSegments, containsAll(['openai', 'gpt']));
      }
    });
  });

  group('AppService path parameters', () {
    test('getApp preserves unicode as a percent-encoded path segment',
        () async {
      const appId = 'Café';
      fake.jsonGet('/apps/Caf%C3%A9', {'app_id': appId, 'name': 'Cafe'});

      final app =
          await withFakeHttp(fake, () => AppService(client).getApp(appId));

      expect(app.appId, appId);
      expect(lastUrl().path, '/apps/Caf%C3%A9');
      expect(lastUrl().pathSegments, ['apps', 'Café']);
    });

    test('agent/app id pairs are interpolated raw into the nested paths',
        () async {
      const agentId = 'agent one';
      const appId = 'clock/app';
      fake.jsonPost('/agents/agent%20one/apps', {'app_id': appId});
      fake.jsonGet('/agents/agent%20one/apps/clock/app', {'app_id': appId});
      fake.jsonGet('/agents/agent%20one/apps/enabled', <dynamic>[]);

      final service = AppService(client);
      await withFakeHttp(fake, () async {
        await service.installApp(agentId, appId);
        await service.getAgentApp(agentId, appId);
        await service.getAgentApps(agentId, enabledOnly: true);
      });

      // The space is encoded, but the slash in the app id still splits into an
      // extra segment (the bug class). The enabled-only route keeps its suffix.
      expect(requestAt(0).path, '/agents/agent%20one/apps');
      expect(requestAt(1).path, '/agents/agent%20one/apps/clock/app');
      expect(requestAt(2).path, '/agents/agent%20one/apps/enabled');
      expect(requestAt(1).pathSegments,
          ['agents', 'agent one', 'apps', 'clock', 'app']);
      // Unlike the path, the app id is carried in the POST *body* verbatim.
      final installBody = jsonDecode(
        (fake.requests[0] as http.Request).body,
      ) as Map<String, dynamic>;
      expect(installBody, {'app_id': 'clock/app', 'config': null});
    });
  });

  group('AgentService / RuntimeService path parameters', () {
    test('agent id with a space is encoded for get and delete', () async {
      const agentId = 'Alpha One';
      fake.jsonGet('/agents/Alpha%20One', {'agent_id': agentId, 'name': agentId});
      fake.jsonDelete('/agents/Alpha%20One');

      final service = AgentService(client);
      await withFakeHttp(fake, () async {
        await service.getAgent(agentId);
        await service.deleteAgent(agentId);
      });

      expect(requestAt(0).path, '/agents/Alpha%20One');
      expect(requestAt(0).pathSegments, ['agents', 'Alpha One']);
      expect(requestAt(1).path, '/agents/Alpha%20One');
    });

    test('a "?" in the agent id truncates the path into a query (tripwire)',
        () async {
      // `Uri.parse` treats '?' as the query delimiter, so the `/runtime` suffix
      // is swallowed. This is a real, observable consequence of raw
      // interpolation and must not change unnoticed.
      const agentId = 'a?b';
      // Both calls land on the same truncated path, so one route serves them.
      fake.jsonGet('/agents/a', {
        'agent': {'agent_id': agentId, 'name': 'A'},
      });

      final service = RuntimeService(client);
      await withFakeHttp(fake, () async {
        await service.getAgentRuntime(agentId);
        await service.getAgentContext(agentId);
      });

      expect(requestAt(0).path, '/agents/a');
      expect(requestAt(0).query, 'b/runtime');
      expect(requestAt(1).path, '/agents/a');
      expect(requestAt(1).query, 'b/context');
    });
  });
}
