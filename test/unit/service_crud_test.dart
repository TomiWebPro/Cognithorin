import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/agent_service.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Locks the real request/response contract of the three CRUD service classes
/// whose behaviour is otherwise only observed through hand fakes in widget
/// tests. Endpoints were cross-checked against the backend routers
/// (agents_router.py, providers_router.py, apps_router.py). All HTTP is routed
/// through [FakeHttp], so these tests are hermetic.

Map<String, dynamic> agentJson({
  String id = 'a1',
  String name = 'Alpha',
  int contextWindow = 8192,
  String status = 'active',
}) =>
    {
      'id': 1,
      'agent_id': id,
      'name': name,
      'context_window': contextWindow,
      'status': status,
    };

Map<String, dynamic> providerJson({String name = 'openai'}) => {
      'id': 1,
      'name': name,
      'base_url': 'https://api.example.test/v1',
      'models': {'gpt-x': 'GPT X'},
      'auth_type': 'bearer',
      'is_active': true,
    };

Map<String, dynamic> appJson({String appId = 'notes'}) => {
      'id': 1,
      'app_id': appId,
      'name': 'Notes',
      'version': '2.1.0',
    };

Map<String, dynamic> agentAppJson({
  String agentId = 'a1',
  String appId = 'notes',
  bool isEnabled = true,
}) =>
    {
      'id': 1,
      'agent_id': agentId,
      'app_id': appId,
      'is_enabled': isEnabled,
    };

void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
  });

  http.Request requestAt(int index) => fake.requests[index] as http.Request;
  Map<String, dynamic> bodyAt(int index) =>
      jsonDecode(requestAt(index).body) as Map<String, dynamic>;

  group('AgentService', () {
    late AgentService service;
    setUp(() => service = AgentService(client));

    test('getAgents GETs /agents and parses each row', () async {
      fake.jsonGet('/agents', [
        agentJson(id: 'a1', name: 'Alpha'),
        agentJson(id: 'a2', name: 'Beta', status: 'paused'),
      ]);

      final agents = await withFakeHttp(fake, () => service.getAgents());

      expect(fake.requests.single.method, 'GET');
      expect(fake.requests.single.url.path, '/agents');
      expect(agents, hasLength(2));
      expect(agents.map((a) => a.agentId), ['a1', 'a2']);
      expect(agents[1].status, 'paused');
      expect(agents[0].contextWindow, 8192);
    });

    test('getAgent GETs the per-agent path and parses one record', () async {
      fake.jsonGet('/agents/a7', agentJson(id: 'a7', name: 'Seven'));

      final agent = await withFakeHttp(fake, () => service.getAgent('a7'));

      expect(fake.requests.single.method, 'GET');
      expect(fake.requests.single.url.path, '/agents/a7');
      expect(agent.agentId, 'a7');
      expect(agent.name, 'Seven');
    });

    test('createAgent POSTs the supplied body and parses the created record',
        () async {
      fake.jsonPost('/agents', agentJson(id: 'new', name: 'Created'));

      final agent = await withFakeHttp(
        fake,
        () => service.createAgent({'name': 'Created', 'context_window': 4096}),
      );

      expect(fake.requests.single.method, 'POST');
      expect(fake.requests.single.url.path, '/agents');
      expect(bodyAt(0), {'name': 'Created', 'context_window': 4096});
      expect(agent.agentId, 'new');
      expect(agent.name, 'Created');
    });

    test('updateAgent PUTs the body to the per-agent path', () async {
      fake.jsonPut('/agents/a3', agentJson(id: 'a3', name: 'Renamed'));

      final agent = await withFakeHttp(
        fake,
        () => service.updateAgent('a3', {'name': 'Renamed', 'status': 'paused'}),
      );

      expect(fake.requests.single.method, 'PUT');
      expect(fake.requests.single.url.path, '/agents/a3');
      expect(bodyAt(0), {'name': 'Renamed', 'status': 'paused'});
      expect(agent.name, 'Renamed');
    });

    test('deleteAgent DELETEs the per-agent path', () async {
      fake.jsonDelete('/agents/a4');

      await withFakeHttp(fake, () => service.deleteAgent('a4'));

      expect(fake.requests.single.method, 'DELETE');
      expect(fake.requests.single.url.path, '/agents/a4');
    });

    test('a failed response surfaces an ApiException', () async {
      fake.jsonGet('/agents', {'detail': 'nope'}, statusCode: 500);

      await expectLater(
        () => withFakeHttp(fake, () => service.getAgents()),
        throwsA(isA<ApiException>()),
      );
    });
  });

  group('ProviderService', () {
    late ProviderService service;
    setUp(() => service = ProviderService(client));

    test('getProviders GETs /providers and parses each row', () async {
      fake.jsonGet('/providers', [
        providerJson(name: 'openai'),
        providerJson(name: 'anthropic'),
      ]);

      final providers = await withFakeHttp(fake, () => service.getProviders());

      expect(fake.requests.single.url.path, '/providers');
      expect(providers.map((p) => p.name), ['openai', 'anthropic']);
      expect(providers[0].baseUrl, 'https://api.example.test/v1');
      expect(providers[0].models, {'gpt-x': 'GPT X'});
    });

    test('getProvider GETs the per-name path', () async {
      fake.jsonGet('/providers/openai', providerJson());

      final provider =
          await withFakeHttp(fake, () => service.getProvider('openai'));

      expect(fake.requests.single.method, 'GET');
      expect(fake.requests.single.url.path, '/providers/openai');
      expect(provider.name, 'openai');
    });

    test('createProvider POSTs the serialized record', () async {
      fake.jsonPost('/providers', providerJson(name: 'created'));
      final record = ProviderRecord(name: 'created', baseUrl: 'https://x.test');

      final provider =
          await withFakeHttp(fake, () => service.createProvider(record));

      expect(fake.requests.single.method, 'POST');
      expect(fake.requests.single.url.path, '/providers');
      final body = bodyAt(0);
      expect(body['name'], 'created');
      expect(body['base_url'], 'https://x.test');
      expect(body['auth_type'], 'bearer');
      expect(provider.name, 'created');
    });

    test('updateProvider PUTs the serialized record to the per-name path',
        () async {
      fake.jsonPut('/providers/openai', providerJson(name: 'openai'));
      final record = ProviderRecord(name: 'openai', baseUrl: 'https://y.test');

      final provider = await withFakeHttp(
        fake,
        () => service.updateProvider('openai', record),
      );

      expect(fake.requests.single.method, 'PUT');
      expect(fake.requests.single.url.path, '/providers/openai');
      expect(bodyAt(0)['base_url'], 'https://y.test');
      expect(provider.name, 'openai');
    });

    test('deleteProvider DELETEs the per-name path', () async {
      fake.jsonDelete('/providers/openai');

      await withFakeHttp(fake, () => service.deleteProvider('openai'));

      expect(fake.requests.single.method, 'DELETE');
      expect(fake.requests.single.url.path, '/providers/openai');
    });

    test('testProvider POSTs an empty body to the test path', () async {
      fake.jsonPost('/providers/openai/test', {
        'available': true,
        'latency_ms': 42,
      });

      final result =
          await withFakeHttp(fake, () => service.testProvider('openai'));

      expect(fake.requests.single.method, 'POST');
      expect(fake.requests.single.url.path, '/providers/openai/test');
      expect(bodyAt(0), isEmpty);
      expect(result, {'available': true, 'latency_ms': 42});
    });

    test('testModel POSTs to the provider/model test path', () async {
      fake.jsonPost('/providers/openai/test-model/gpt-x', {'available': true});

      final result = await withFakeHttp(
        fake,
        () => service.testModel('openai', 'gpt-x'),
      );

      expect(fake.requests.single.method, 'POST');
      expect(fake.requests.single.url.path,
          '/providers/openai/test-model/gpt-x');
      expect(result, {'available': true});
    });
  });

  group('AppService', () {
    late AppService service;
    setUp(() => service = AppService(client));

    test('getApps defaults to /apps and all=true uses /apps/all', () async {
      fake.jsonGet('/apps', [appJson()]);
      fake.jsonGet('/apps/all', [appJson(), appJson(appId: 'calendar')]);

      final mine = await withFakeHttp(fake, () => service.getApps());
      final all = await withFakeHttp(fake, () => service.getApps(all: true));

      expect(fake.requests[0].url.path, '/apps');
      expect(mine, hasLength(1));
      expect(mine.single.appId, 'notes');
      expect(fake.requests[1].url.path, '/apps/all');
      expect(all.map((a) => a.appId), ['notes', 'calendar']);
    });

    test('getApp GETs the per-app path and parses the record', () async {
      fake.jsonGet('/apps/notes', appJson(appId: 'notes'));

      final app = await withFakeHttp(fake, () => service.getApp('notes'));

      expect(fake.requests.single.method, 'GET');
      expect(fake.requests.single.url.path, '/apps/notes');
      expect(app.appId, 'notes');
      expect(app.version, '2.1.0');
    });

    test('registerApp POSTs the body and parses the created record', () async {
      fake.jsonPost('/apps', appJson(appId: 'newapp'));

      final app = await withFakeHttp(
        fake,
        () => service.registerApp({'app_id': 'newapp', 'name': 'New'}),
      );

      expect(fake.requests.single.method, 'POST');
      expect(fake.requests.single.url.path, '/apps');
      expect(bodyAt(0), {'app_id': 'newapp', 'name': 'New'});
      expect(app.appId, 'newapp');
    });

    test('updateApp PUTs the body to the per-app path', () async {
      fake.jsonPut('/apps/notes', appJson());

      final app = await withFakeHttp(
        fake,
        () => service.updateApp('notes', {'name': 'Renamed'}),
      );

      expect(fake.requests.single.method, 'PUT');
      expect(fake.requests.single.url.path, '/apps/notes');
      expect(bodyAt(0), {'name': 'Renamed'});
      expect(app.appId, 'notes');
    });

    test('unregisterApp DELETEs the per-app path', () async {
      fake.jsonDelete('/apps/notes');

      await withFakeHttp(fake, () => service.unregisterApp('notes'));

      expect(fake.requests.single.method, 'DELETE');
      expect(fake.requests.single.url.path, '/apps/notes');
    });

    test('getAgentApps uses base path and enabledOnly adds /enabled', () async {
      fake.jsonGet('/agents/a1/apps', [agentAppJson()]);
      fake.jsonGet('/agents/a1/apps/enabled', [
        agentAppJson(appId: 'notes'),
        agentAppJson(appId: 'calendar'),
      ]);

      final all = await withFakeHttp(fake, () => service.getAgentApps('a1'));
      final enabled = await withFakeHttp(
        fake,
        () => service.getAgentApps('a1', enabledOnly: true),
      );

      expect(fake.requests[0].url.path, '/agents/a1/apps');
      expect(all.single.appId, 'notes');
      expect(fake.requests[1].url.path, '/agents/a1/apps/enabled');
      expect(enabled.map((a) => a.appId), ['notes', 'calendar']);
    });

    test('getAgentApp GETs the per-agent per-app path', () async {
      fake.jsonGet('/agents/a1/apps/notes', agentAppJson());

      final row =
          await withFakeHttp(fake, () => service.getAgentApp('a1', 'notes'));

      expect(fake.requests.single.method, 'GET');
      expect(fake.requests.single.url.path, '/agents/a1/apps/notes');
      expect(row.appId, 'notes');
      expect(row.isEnabled, isTrue);
    });

    test('installApp POSTs app_id and config', () async {
      fake.jsonPost('/agents/a1/apps',
          agentAppJson(appId: 'notes', isEnabled: false));

      final row = await withFakeHttp(
        fake,
        () => service.installApp('a1', 'notes', config: '{"k":1}'),
      );

      expect(fake.requests.single.method, 'POST');
      expect(fake.requests.single.url.path, '/agents/a1/apps');
      expect(bodyAt(0), {'app_id': 'notes', 'config': '{"k":1}'});
      expect(row.appId, 'notes');
      expect(row.isEnabled, isFalse);
    });

    test('uninstallApp DELETEs the per-agent per-app path', () async {
      fake.jsonDelete('/agents/a1/apps/notes');

      await withFakeHttp(fake, () => service.uninstallApp('a1', 'notes'));

      expect(fake.requests.single.method, 'DELETE');
      expect(fake.requests.single.url.path, '/agents/a1/apps/notes');
    });

    test('enableApp and disableApp PUT their respective action paths',
        () async {
      fake.jsonPut('/agents/a1/apps/notes/enable',
          agentAppJson(isEnabled: true));
      fake.jsonPut('/agents/a1/apps/notes/disable',
          agentAppJson(isEnabled: false));

      final enabled =
          await withFakeHttp(fake, () => service.enableApp('a1', 'notes'));
      final disabled =
          await withFakeHttp(fake, () => service.disableApp('a1', 'notes'));

      expect(fake.requests[0].method, 'PUT');
      expect(fake.requests[0].url.path, '/agents/a1/apps/notes/enable');
      expect(enabled.isEnabled, isTrue);
      expect(fake.requests[1].method, 'PUT');
      expect(fake.requests[1].url.path, '/agents/a1/apps/notes/disable');
      expect(disabled.isEnabled, isFalse);
    });

    test('setAppConfig PUTs the wrapped config to the config path', () async {
      fake.jsonPut('/agents/a1/apps/notes/config', agentAppJson());

      final row = await withFakeHttp(
        fake,
        () => service.setAppConfig('a1', 'notes', {'token': 'abc'}),
      );

      expect(fake.requests.single.method, 'PUT');
      expect(fake.requests.single.url.path, '/agents/a1/apps/notes/config');
      expect(bodyAt(0), {'config': {'token': 'abc'}});
      expect(row.appId, 'notes');
    });
  });
}
