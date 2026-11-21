/// Service-layer path-parameter edges that the CRUD/URL tests never drive.
///
/// `ProviderService` and `AppService` percent-encode every value that occupies
/// a single path segment (`Uri.encodeComponent`), so spaces, unicode, `/`,
/// `?` and `#` all reach the backend inside the `{param}` route parameter the
/// FastAPI routes match. `AgentService` and `RuntimeService` still interpolate
/// raw: spaces/unicode are then percent-encoded by [Uri.parse] (so the wire
/// URL differs from the decoded path), while a `/` becomes extra segments
/// and a `?` truncates the path into a query.
///
/// These tests lock that contract so a change to the encoding cannot slip
/// through silently. All traffic is in-memory via [FakeHttp] inside
/// `http.runWithClient`, so no socket, plugin channel or timer is touched.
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

    test('read, update, delete and probe encode a slash in the name', () async {
      const name = 'openai/gpt';
      // A slash is encoded to %2F, so every verb addresses the single
      // `{name}` segment the backend routes match.
      const encoded = 'openai%2Fgpt';
      fake.jsonGet('/providers/$encoded', {'name': name});
      fake.jsonPut('/providers/$encoded', {'name': name});
      fake.jsonDelete('/providers/$encoded');
      fake.jsonPost('/providers/$encoded/test', {'ok': true});

      final service = ProviderService(client);
      final record = ProviderRecord(name: name, baseUrl: 'https://x');

      await withFakeHttp(fake, () async {
        await service.getProvider(name);
        await service.updateProvider(name, record);
        await service.deleteProvider(name);
        await service.testProvider(name);
      });

      expect(
        fake.requests.map((r) => '${r.method} ${r.url.path}'),
        [
          'GET /providers/$encoded',
          'PUT /providers/$encoded',
          'DELETE /providers/$encoded',
          'POST /providers/$encoded/test',
        ],
      );
      for (final url in fake.requests.map((r) => r.url)) {
        expect(url.pathSegments, contains('openai/gpt'));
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

    test('agent/app id pairs are encoded into the nested paths', () async {
      const agentId = 'agent one';
      const appId = 'clock/app';
      fake.jsonPost('/agents/agent%20one/apps', {'app_id': appId});
      fake.jsonGet('/agents/agent%20one/apps/clock%2Fapp', {'app_id': appId});
      fake.jsonGet('/agents/agent%20one/apps/enabled', <dynamic>[]);

      final service = AppService(client);
      await withFakeHttp(fake, () async {
        await service.installApp(agentId, appId);
        await service.getAgentApp(agentId, appId);
        await service.getAgentApps(agentId, enabledOnly: true);
      });

      // The space and the slash are both encoded, so the app id stays inside
      // its own path segment. The enabled-only route keeps its suffix.
      expect(requestAt(0).path, '/agents/agent%20one/apps');
      expect(requestAt(1).path, '/agents/agent%20one/apps/clock%2Fapp');
      expect(requestAt(2).path, '/agents/agent%20one/apps/enabled');
      expect(requestAt(1).pathSegments,
          ['agents', 'agent one', 'apps', 'clock/app']);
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
      // `Uri.parse` treats '?' as the query delimiter, so the `/runtime`
      // suffix is swallowed. This is a real, observable consequence of raw
      // interpolation in the agent/runtime services and must not change
      // unnoticed. (The runtime read also backfills alarms from
      // `/agents/{id}/alarms`, so locate each request by its query rather
      // than by index.)
      const agentId = 'a?b';
      // All three calls land on the same truncated path, so one route serves
      // them; the alarms backfill degrades to the parsed runtime on its 404.
      fake.jsonGet('/agents/a', {
        'agent': {'agent_id': agentId, 'name': 'A'},
      });

      final service = RuntimeService(client);
      await withFakeHttp(fake, () async {
        await service.getAgentRuntime(agentId);
        await service.getAgentContext(agentId);
      });

      final runtimeReq = fake.requests
          .firstWhere((r) => r.url.query == 'b/runtime');
      final contextReq = fake.requests
          .firstWhere((r) => r.url.query == 'b/context');
      expect(runtimeReq.url.path, '/agents/a');
      expect(contextReq.url.path, '/agents/a');
    });
  });
}
