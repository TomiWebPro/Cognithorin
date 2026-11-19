import 'api_client.dart';
import 'models.dart';

class AppService {
  final ApiClient _client;

  AppService(this._client);

  Future<List<AppRecord>> getApps({bool all = false}) async {
    final path = all ? '/apps/all' : '/apps';
    final list = await _client.getList(path);
    return list
        .map((e) => AppRecord.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<AppRecord> getApp(String appId) async {
    final data = await _client.get('/apps/$appId');
    return AppRecord.fromJson(data);
  }

  /// `GET /apps/{app_id}/config-schema` — config fields declared by the app's
  /// manifest. Authenticated, AES-256-GCM encrypted.
  Future<AppConfigSchema> getAppConfigSchema(String appId) async {
    final data = await _client.get('/apps/$appId/config-schema');
    return AppConfigSchema.fromJson(data);
  }

  Future<AppRecord> registerApp(Map<String, dynamic> body) async {
    final data = await _client.post('/apps', body: body);
    return AppRecord.fromJson(data);
  }

  /// Typed variant of [registerApp] for `POST /apps`.
  ///
  /// [AppManifest.toJson] emits exactly the snake_case keys the backend's
  /// register route reads, serialising the nested parameter/output lists (and
  /// their polymorphic `default` values) via [AppParameter.toJson]. The raw
  /// [registerApp] is kept for callers that already build a body map.
  Future<AppRecord> registerAppManifest(AppManifest manifest) =>
      registerApp(manifest.toJson());

  /// `DELETE /apps/{app_id}` → `{"deleted": true}`.
  Future<DeleteResult> unregisterApp(String appId) async =>
      DeleteResult.fromJson(await _client.delete('/apps/$appId'));

  Future<AppRecord> updateApp(String appId, Map<String, dynamic> body) async {
    final data = await _client.put('/apps/$appId', body: body);
    return AppRecord.fromJson(data);
  }

  /// Typed variant of [updateApp] for `PUT /apps/{app_id}`.
  ///
  /// [AppUpdate.toJson] emits only the supplied writable keys with the exact
  /// snake_case names the backend's `update_app` router reads, so a partial
  /// update cannot accidentally clear fields the caller did not intend to
  /// change (the backend keeps omitted columns via `COALESCE(?, column)`).
  /// The raw [updateApp] stays for callers that already build a body map.
  Future<AppRecord> updateAppTyped(String appId, AppUpdate update) =>
      updateApp(appId, update.toJson());

  Future<List<AgentAppRecord>> getAgentApps(String agentId,
      {bool enabledOnly = false}) async {
    final path = enabledOnly
        ? '/agents/$agentId/apps/enabled'
        : '/agents/$agentId/apps';
    final list = await _client.getList(path);
    return list
        .map((e) => AgentAppRecord.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<AgentAppRecord> installApp(
    String agentId,
    String appId, {
    String? config,
  }) async {
    final data = await _client.post(
      '/agents/$agentId/apps',
      body: {
        'app_id': appId,
        'config': config,
      },
    );
    return AgentAppRecord.fromJson(data);
  }

  Future<AgentAppRecord> getAgentApp(String agentId, String appId) async {
    final data = await _client.get('/agents/$agentId/apps/$appId');
    return AgentAppRecord.fromJson(data);
  }

  /// `DELETE /agents/{agent_id}/apps/{app_id}` → `{"deleted": true}`.
  Future<DeleteResult> uninstallApp(String agentId, String appId) async =>
      DeleteResult.fromJson(
          await _client.delete('/agents/$agentId/apps/$appId'));

  Future<AgentAppRecord> enableApp(String agentId, String appId) async {
    final data =
        await _client.put('/agents/$agentId/apps/$appId/enable');
    return AgentAppRecord.fromJson(data);
  }

  Future<AgentAppRecord> disableApp(String agentId, String appId) async {
    final data =
        await _client.put('/agents/$agentId/apps/$appId/disable');
    return AgentAppRecord.fromJson(data);
  }

  Future<AgentAppRecord> setAppConfig(
    String agentId,
    String appId,
    Map<String, dynamic> config,
  ) async {
    final data = await _client.put(
      '/agents/$agentId/apps/$appId/config',
      body: {'config': config},
    );
    return AgentAppRecord.fromJson(data);
  }

  /// `GET /tabs` — informational hint. The backend does not return a tab
  /// list here; callers must use [getAgentTabs] for the actual list.
  Future<Map<String, dynamic>> getTabsInfo() async {
    return _client.get('/tabs');
  }

  /// Typed variant of [getTabsInfo]: parses the backend's hint into [TabsInfo]
  /// (`message`), giving every tab endpoint a correctly parsed service method.
  /// [getTabsInfo] stays raw for callers that read individual keys.
  Future<TabsInfo> getTabsInfoTyped() async =>
      TabsInfo.fromJson(await getTabsInfo());

  /// `GET /agents/{agent_id}/tabs` — list open app tabs for the agent.
  Future<List<TabRecord>> getAgentTabs(String agentId) async {
    final list = await _client.getList('/agents/$agentId/tabs');
    return list
        .map((e) => TabRecord.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// `PATCH /tabs/{tab_id}/persist` — set (or clear) a tab's persistent flag.
  Future<TabPersistenceResult> toggleTabPersistence(
    String tabId, {
    bool persistent = true,
  }) async {
    final data = await _client.patch(
      '/tabs/$tabId/persist',
      body: {'persistent': persistent},
    );
    return TabPersistenceResult.fromJson(data);
  }
}
