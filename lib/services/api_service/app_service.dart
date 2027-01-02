import 'api_client.dart';
import 'models.dart';

/// Percent-encode a value that occupies a single path segment.
///
/// Mirrors `ProviderService._pathSegment`. The backend accepts any non-empty
/// string as a custom app `app_id` (its register route only defaults it from
/// the name — `apps_router.register_app`), so an id may contain spaces, `?`,
/// `#`, `%` or non-ASCII characters. Interpolating such an id raw into
/// `'/apps/$appId'` lets [Uri.parse] treat `?`/`#` as URL delimiters (truncating
/// the path) and `%` as an escape, so the backend looks up the wrong app and
/// returns 404. Encoding the segment keeps the exact id in the path so the
/// `{app_id}` route parameter matches. A `/` cannot be matched by the
/// single-segment route even when encoded — that is a backend routing
/// limitation, not a client one.
String _pathSegment(String value) => Uri.encodeComponent(value);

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
    final data = await _client.get('/apps/${_pathSegment(appId)}');
    return AppRecord.fromJson(data);
  }

  /// `GET /apps/{app_id}/config-schema` — config fields declared by the app's
  /// manifest. Authenticated, AES-256-GCM encrypted.
  Future<AppConfigSchema> getAppConfigSchema(String appId) async {
    final data = await _client.get('/apps/${_pathSegment(appId)}/config-schema');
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
  Future<DeleteResult> unregisterApp(String appId) async => DeleteResult.fromJson(
      await _client.delete('/apps/${_pathSegment(appId)}'));

  Future<AppRecord> updateApp(String appId, Map<String, dynamic> body) async {
    final data = await _client.put('/apps/${_pathSegment(appId)}', body: body);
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
    final aid = _pathSegment(agentId);
    final path = enabledOnly
        ? '/agents/$aid/apps/enabled'
        : '/agents/$aid/apps';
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
      '/agents/${_pathSegment(agentId)}/apps',
      body: {
        'app_id': appId,
        'config': config,
      },
    );
    return AgentAppRecord.fromJson(data);
  }

  /// `GET /app-groups`: apps of one kind, listed as one entry.
  Future<List<AppGroup>> getAppGroups() async => [
        for (final e in await _client.getList('/app-groups'))
          if (e is Map<String, dynamic> && e['id'] is String && e['name'] is String)
            AppGroup(
              id: e['id'] as String,
              name: e['name'] as String,
              description: '${e['description'] ?? ''}',
              appIds: [
                if (e['apps'] case final List<dynamic> apps)
                  for (final app in apps)
                    if (app is Map && app['app_id'] is String) app['app_id'] as String,
              ],
            ),
      ];

  /// `GET /app-sets`: groups of apps to install together.
  Future<List<AppSet>> getAppSets() async => [
        for (final e in await _client.getList('/app-sets'))
          if (e is Map<String, dynamic> && e['id'] is String && e['name'] is String)
            AppSet(
              id: e['id'] as String,
              name: e['name'] as String,
              description: '${e['description'] ?? ''}',
              appIds: _strings(e['app_ids']),
            ),
      ];

  /// `POST /agents/{agent_id}/app-sets/{set_id}`: adds the apps of a set that
  /// the agent lacks and returns their ids. Apps it has stay as they are.
  Future<List<String>> installAppSet(String agentId, String setId) async =>
      _strings((await _client.post(
        '/agents/${_pathSegment(agentId)}/app-sets/${_pathSegment(setId)}',
      ))['installed']);

  static List<String> _strings(Object? value) =>
      value is List ? value.whereType<String>().toList() : const [];

  Future<AgentAppRecord> getAgentApp(String agentId, String appId) async {
    final data = await _client
        .get('/agents/${_pathSegment(agentId)}/apps/${_pathSegment(appId)}');
    return AgentAppRecord.fromJson(data);
  }

  /// `DELETE /agents/{agent_id}/apps/{app_id}` → `{"deleted": true}`.
  Future<DeleteResult> uninstallApp(String agentId, String appId) async =>
      DeleteResult.fromJson(await _client.delete(
          '/agents/${_pathSegment(agentId)}/apps/${_pathSegment(appId)}'));

  Future<AgentAppRecord> enableApp(String agentId, String appId) async {
    final data = await _client
        .put('/agents/${_pathSegment(agentId)}/apps/${_pathSegment(appId)}/enable');
    return AgentAppRecord.fromJson(data);
  }

  Future<AgentAppRecord> disableApp(String agentId, String appId) async {
    final data = await _client
        .put('/agents/${_pathSegment(agentId)}/apps/${_pathSegment(appId)}/disable');
    return AgentAppRecord.fromJson(data);
  }

  Future<AgentAppRecord> setAppConfig(
    String agentId,
    String appId,
    Map<String, dynamic> config,
  ) async {
    final data = await _client.put(
      '/agents/${_pathSegment(agentId)}/apps/${_pathSegment(appId)}/config',
      body: {'config': config},
    );
    return AgentAppRecord.fromJson(data);
  }

  /// `POST /agents/{agent_id}/apps/{app_id}/actions/{action}` — the scoped
  /// human-action gateway (backend issue #354).
  ///
  /// Routes a human composer message through the same backend path as agent
  /// communication (same install/enable gate, same handler `execute`, same
  /// validation/auth/messaging) instead of a parallel path. Only the
  /// communication subset is drivable: `agent_mail` (`inbox`, `sent`, `read`,
  /// `ack`, `send`, `reply`) and `agent_chat` (`poll`, `send`). The backend
  /// 403s anything else; the composer UI never offers non-allowlisted ops.
  /// Returns the raw handler result (`success`, `op`, `id`, `thread`,
  /// `messages`/`message`, `unread_count`/`new_count`, `error`, ...), parsed
  /// by the composer screen into delivery status and world-change deltas.
  Future<Map<String, dynamic>> runHumanAction(
    String agentId,
    String appId,
    String action,
    Map<String, dynamic> params,
  ) {
    return _client.post(
      '/agents/${_pathSegment(agentId)}/apps/${_pathSegment(appId)}/actions/${_pathSegment(action)}',
      body: {'params': params},
    );
  }

  /// `POST /player/apps/{app_id}/actions/{action}` — the same messaging ops as
  /// [runHumanAction], under the human's own address instead of an agent's.
  Future<Map<String, dynamic>> runPlayerAction(
    String appId,
    String action,
    Map<String, dynamic> params,
  ) {
    return _client.post(
      '/player/apps/${_pathSegment(appId)}/actions/${_pathSegment(action)}',
      body: {'params': params},
    );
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
    final list = await _client.getList('/agents/${_pathSegment(agentId)}/tabs');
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
      '/tabs/${_pathSegment(tabId)}/persist',
      body: {'persistent': persistent},
    );
    return TabPersistenceResult.fromJson(data);
  }
}
