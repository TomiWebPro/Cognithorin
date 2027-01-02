import 'dart:convert';

/// Sentinel the backend returns in place of live secrets (Issue #153).
///
/// `GET /settings`, `GET /providers` and their write responses replace secret
/// values (`api_key`, `secret_key`, `encryption_key`, `frontend_password`) with
/// this marker. It is a "hidden / unchanged" signal, never a real credential —
/// services must not send it back as if it were the stored value.
const String kRedactedSecret = '***redacted***';

/// Server identity returned by the public `GET /` probe (the backend's root
/// route, which is in `EXACT_EXCLUDED` — plain JSON, no JWT and no AES envelope).
/// Used by the server-info service method and the connection layer's
/// connectivity check.
class BackendInfo {
  final String message;
  final String status;
  final String version;
  final String timestamp;

  BackendInfo({
    required this.message,
    required this.status,
    required this.version,
    required this.timestamp,
  });

  factory BackendInfo.fromJson(Map<String, dynamic> json) => BackendInfo(
        message: json['message'] as String? ?? '',
        status: json['status'] as String? ?? '',
        version: json['version'] as String? ?? '',
        timestamp: json['timestamp'] as String? ?? '',
      );
}

/// Usage metadata mirroring the backend's `endpoint.providers.UsageInfo`.
///
/// The first five fields are the ones carried by the REST responses the service
/// layer parses. The remaining three track oversized LLM responses and are part
/// of the same backend model, so they are parsed with their correct types rather
/// than being silently dropped if a payload includes them.
class UsageInfo {
  final int inputTokens;
  final int outputTokens;
  final double cost;
  final double durationMs;
  final String model;
  final int responseBytes;
  final bool contentTruncated;
  final int originalContentChars;

  UsageInfo({
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.cost = 0.0,
    this.durationMs = 0.0,
    this.model = '',
    this.responseBytes = 0,
    this.contentTruncated = false,
    this.originalContentChars = 0,
  });

  factory UsageInfo.fromJson(Map<String, dynamic> json) => UsageInfo(
        inputTokens: json['input_tokens'] as int? ?? 0,
        outputTokens: json['output_tokens'] as int? ?? 0,
        cost: (json['cost'] as num?)?.toDouble() ?? 0.0,
        durationMs: (json['duration_ms'] as num?)?.toDouble() ?? 0.0,
        model: json['model'] as String? ?? '',
        responseBytes: json['response_bytes'] as int? ?? 0,
        contentTruncated: json['content_truncated'] as bool? ?? false,
        originalContentChars: json['original_content_chars'] as int? ?? 0,
      );
}

/// Response of `POST /token` — the login tier of the three-tier security model.
///
/// The credentials travel as plain JSON (never the AES envelope) and the backend
/// answers with the freshly minted JWT plus its (lowercase) token type. Keeping
/// both in a typed model means the login endpoint has the same correctly parsed
/// result as every other backend route; [AuthService.login] still consumes it
/// to install the token on `ApiClient` (which re-derives the AES key).
class LoginResult {
  final String accessToken;
  final String tokenType;

  const LoginResult({
    this.accessToken = '',
    this.tokenType = 'bearer',
  });

  factory LoginResult.fromJson(Map<String, dynamic> json) => LoginResult(
        accessToken: json['access_token'] as String? ?? '',
        tokenType: json['token_type'] as String? ?? 'bearer',
      );
}

/// Identity of the currently authenticated user, returned by `GET /users/me`.
class UserInfo {
  final String username;

  const UserInfo({this.username = ''});

  factory UserInfo.fromJson(Map<String, dynamic> json) => UserInfo(
        username: json['username'] as String? ?? '',
      );
}

/// A row of `GET /settings/users`.
class UserRecord {
  final String username;
  final String? createdAt;

  const UserRecord({
    required this.username,
    this.createdAt,
  });

  factory UserRecord.fromJson(Map<String, dynamic> json) => UserRecord(
        username: json['username'] as String? ?? '',
        createdAt: json['created_at'] as String?,
      );
}

/// Acknowledgement returned by `POST /settings/users`.
class UserCreateResult {
  final String username;
  final bool created;

  const UserCreateResult({
    this.username = '',
    this.created = false,
  });

  factory UserCreateResult.fromJson(Map<String, dynamic> json) =>
      UserCreateResult(
        // POST /settings/users echoes `username` straight from the request
        // payload; the backend only checks truthiness (`if not username: 400`)
        // and stores it in a TEXT column, so a truthy non-string JSON value is
        // accepted and returned unchanged in the immediate create response
        // (only GET re-reads it as text). A strict `as String?` cast would throw
        // a TypeError and take down create-user response parsing for such a
        // payload. Coerce through toString() like the other verbatim echoes
        // (ProviderRecord.name, NoteRecord.title, AlarmCreateResult.time).
        username: _coerceString(json['username'], ''),
        created: json['created'] as bool? ?? false,
      );
}

/// Acknowledgement returned by `PUT /settings/users/me/password`.
class PasswordChangeResult {
  final bool updated;

  const PasswordChangeResult({this.updated = false});

  factory PasswordChangeResult.fromJson(Map<String, dynamic> json) =>
      PasswordChangeResult(
        updated: json['updated'] as bool? ?? false,
      );
}

/// Response of `POST /settings/token/refresh`.
///
/// The backend returns the newly-issued JWT alongside its type and lifetime.
/// [expiresInMinutes] arrives from the config store as text/num, so it is
/// parsed via [num] to a [double] to be robust to either JSON encoding.
class TokenRefreshResult {
  final String accessToken;
  final String tokenType;
  final double expiresInMinutes;

  const TokenRefreshResult({
    this.accessToken = '',
    this.tokenType = 'bearer',
    this.expiresInMinutes = 0,
  });

  factory TokenRefreshResult.fromJson(Map<String, dynamic> json) {
    // The TTL comes from the same config value that `GET /settings/security`
    // returns as text (e.g. "10"), so a plain `as num?` cast would throw a
    // TypeError if this endpoint ever echoes it unparsed. Handle both the
    // numeric (current float) and string encodings, mirroring
    // `SecuritySettings.fromJson`.
    final rawTtl = json['expires_in_minutes'];
    return TokenRefreshResult(
      accessToken: json['access_token'] as String? ?? '',
      tokenType: json['token_type'] as String? ?? 'bearer',
      expiresInMinutes: rawTtl is num
          ? rawTtl.toDouble()
          : double.tryParse(rawTtl as String? ?? '') ?? 0,
    );
  }
}

/// Typed view of the flat key/value config returned by `GET`/`PUT /settings`.
///
/// The backend stores every config value as a string and replaces live secrets
/// with [kRedactedSecret], so the complete map is preserved verbatim in [values]
/// (new/custom keys survive a round-trip). The typed getters cover the fixed
/// keys the backend seeds in `DEFAULT_CONFIG`, using the same fallbacks the
/// backend does, so callers need not re-parse them from a raw map.
class AppSettings {
  final Map<String, String> values;

  AppSettings(Map<String, String> values)
      : values = Map<String, String>.unmodifiable(values);

  /// Build from the raw `GET /settings` response, coercing values to strings
  /// exactly as `SettingsService.getSettings()` does (all config values are
  /// strings on the backend).
  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
        json.map((k, v) => MapEntry(k, v?.toString() ?? '')),
      );

  Map<String, String> toJson() => Map<String, String>.from(values);

  String get apiHost => values['api_host'] ?? '0.0.0.0';
  int get apiPort => int.tryParse(values['api_port'] ?? '') ?? 4464;
  String get algorithm => values['algorithm'] ?? 'HS256';
  String get appName => values['app_name'] ?? 'Cognithor';
  String get appVersion => values['app_version'] ?? '0.1.0';
  double get accessTokenExpireMinutes =>
      double.tryParse(values['access_token_expire_minutes'] ?? '') ?? 10.0;

  /// True when the backend hid the given secret behind [kRedactedSecret] —
  /// i.e. a stored-but-hidden value, never a real credential to send back.
  bool isRedacted(String key) => values[key] == kRedactedSecret;

  bool get isSecretKeyRedacted => isRedacted('secret_key');
  bool get isEncryptionKeyRedacted => isRedacted('encryption_key');
  bool get isFrontendPasswordRedacted => isRedacted('frontend_password');

  /// Body for `PUT /settings` built from a GET response. `secret_key` is never
  /// writable (the backend 400s) and redacted echoes are ignored, so dropping
  /// both here keeps a GET → PUT round-trip safe (#153).
  Map<String, String> toUpdateBody() => Map<String, String>.from(values)
    ..removeWhere((key, value) =>
        key == 'secret_key' || value == kRedactedSecret);
}

class ProviderRecord {
  final int? id;
  final String name;
  final String? apiKey;
  final String baseUrl;
  final String endpointPath;
  final Map<String, String> models;
  final Map<String, bool> activeModels;
  final Map<String, String> headersTemplate;
  final String authType;

  /// Answers come from the user's subscription, so there is no key.
  bool get onPlan => authType == 'chatgpt_plan' || authType == 'claude_code';
  final String? authHeaderName;
  final String bodyTemplate;
  final String responseContentPath;
  final String responseUsageInputPath;
  final String responseUsageOutputPath;
  final String? responseUsageCostPath;
  bool isStreaming;
  bool isActive;
  final int maxRetries;
  final int timeoutSeconds;
  final int maxConcurrent;

  ProviderRecord({
    this.id,
    required this.name,
    this.apiKey,
    required this.baseUrl,
    this.endpointPath = '/chat/completions',
    this.models = const {},
    this.activeModels = const {},
    this.headersTemplate = const {},
    this.authType = 'bearer',
    this.authHeaderName,
    this.bodyTemplate = '{"model": "\${model}", "messages": \${messages_json}, "temperature": \${temperature}, "max_tokens": \${max_tokens}}',
    this.responseContentPath = 'choices.0.message.content',
    this.responseUsageInputPath = 'usage.prompt_tokens',
    this.responseUsageOutputPath = 'usage.completion_tokens',
    this.responseUsageCostPath,
    this.isStreaming = false,
    this.isActive = false,
    this.maxRetries = 3,
    this.timeoutSeconds = 60,
    this.maxConcurrent = 5,
  });

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'name': name,
        if (apiKey != null) 'api_key': apiKey,
        'base_url': baseUrl,
        'endpoint_path': endpointPath,
        'models': models,
        'active_models': activeModels,
        'headers_template': headersTemplate,
        'auth_type': authType,
        if (authHeaderName != null) 'auth_header_name': authHeaderName,
        'body_template': bodyTemplate,
        'response_content_path': responseContentPath,
        'response_usage_input_path': responseUsageInputPath,
        'response_usage_output_path': responseUsageOutputPath,
        if (responseUsageCostPath != null)
          'response_usage_cost_path': responseUsageCostPath,
        'is_streaming': isStreaming,
        'is_active': isActive,
        'max_retries': maxRetries,
        'timeout_seconds': timeoutSeconds,
        'max_concurrent': maxConcurrent,
      };

  factory ProviderRecord.fromJson(Map<String, dynamic> json) {
    // #153: the backend hides a stored key behind a redaction sentinel. Parse
    // that as "no key supplied" so callers never mistake it for a real key (and
    // a PUT built from a GET omits api_key, which makes the backend keep the
    // stored key). A genuinely new/rotated key is sent through untouched.
    // Every echoed string field goes through [_coerceString] below: the
    // provider create/update routers echo the submitted record verbatim with
    // no validation, so a scalar encoding in a write response must not throw.
    final rawKey = json['api_key']?.toString();
    return ProviderRecord(
        id: json['id'] as int?,
        // The provider create/update routers echo the submitted record verbatim
        // (`_redact_provider(record)` -> `dict(vars(record))`) instead of
        // re-reading it from the store the way the app/agent routers do. Their
        // only check on `name` is truthiness (`if not name: 422`), so any truthy
        // JSON scalar is accepted and echoed unchanged — the stored row is
        // stringified later by SQLite's TEXT affinity on GET, but the immediate
        // POST/PUT response is not. A strict `as String` cast here would throw a
        // TypeError and take down provider create/update parsing for such a
        // payload. Coerce through toString() like the other polymorphic fields
        // (models/headers_template/default) so every provider response parses.
        name: _coerceString(json['name'], ''),
        apiKey: (rawKey == null || rawKey == kRedactedSecret) ? null : rawKey,
        baseUrl: _coerceString(json['base_url'], ''),
        endpointPath:
            _coerceString(json['endpoint_path'], '/chat/completions'),
        // The backend's provider store coerces `models` values to str and
        // `active_models` values to bool on read, but `headers_template` is a
        // raw JSON map: the create/update routers accept it verbatim, so a
        // header value may be a number/bool (e.g. {"X-Retry": 3}). A strict
        // `v as String` cast throws a TypeError on such rows and takes down
        // GET /providers (and every provider form) parsing. Coerce through
        // toString() like AppParameter.default/enum, preserving the string
        // values the backend normally sends while tolerating JSON scalars.
        // The map itself goes through [_coerceStringMap]: the write routers echo
        // it verbatim and the backend's own row converters accept a
        // JSON-encoded string for these fields, so such an echo must not make
        // the strict `as Map` cast throw.
        models: _coerceStringMap(json['models'])
            .map((k, v) => MapEntry(k, v.toString())),
        // The create/update provider routers echo `active_models` verbatim from
        // the request payload (`payload.get("active_models", {})`) — only the
        // GET path re-reads it from the store, where `_jb()` coerces every value
        // with `bool(v)`. A write response can therefore carry raw JSON scalars
        // (e.g. 1 or "true") whose `v == true` check would wrongly report the
        // model as inactive. Coerce through [_coerceBool] so both the echoed and
        // the stored encodings produce the correct flag.
        activeModels: _coerceStringMap(json['active_models'])
            .map((k, v) => MapEntry(k, _coerceBool(v))),
        headersTemplate: _coerceStringMap(json['headers_template'])
            .map((k, v) => MapEntry(k, v.toString())),
        authType: _coerceString(json['auth_type'], 'bearer'),
        authHeaderName: json['auth_header_name']?.toString(),
        bodyTemplate: _coerceString(json['body_template'], ''),
        responseContentPath:
            _coerceString(json['response_content_path'], 'choices.0.message.content'),
        responseUsageInputPath: _coerceString(
            json['response_usage_input_path'], 'usage.prompt_tokens'),
        responseUsageOutputPath: _coerceString(
            json['response_usage_output_path'], 'usage.completion_tokens'),
        responseUsageCostPath: json['response_usage_cost_path']?.toString(),
        // Same unvalidated echo as the numeric fields below: the create/update
        // routers take `is_streaming`/`is_active` straight from the request dict
        // and echo them in the response, while GET re-reads them through
        // `bool(row[...])`. A strict `as bool?` cast would throw a TypeError on
        // a scalar encoding in a write response, taking down provider parsing.
        isStreaming: _coerceBool(json['is_streaming']),
        isActive: _coerceBool(json['is_active']),
        // The create/update provider routers read these straight from the
        // request dict with no validation (`payload.get("max_retries", 3)`),
        // and SQLite's INTEGER affinity stores a fractional JSON number (e.g.
        // 3.0 / 2.5) as REAL rather than coercing it. Such a row comes back
        // from GET /providers as a num that a strict `as int?` cast rejects,
        // taking down the whole provider list. Coerce through num/int.tryParse
        // like the other numeric fields so any JSON encoding parses safely.
        maxRetries: _coerceInt(json['max_retries'], 3),
        timeoutSeconds: _coerceInt(json['timeout_seconds'], 60),
        maxConcurrent: _coerceInt(json['max_concurrent'], 5),
      );
  }
}

/// Parse a string-valued backend field that may arrive as a non-string JSON
/// scalar. The provider create/update routers echo the submitted record
/// verbatim (`_redact_provider(record)` -> `dict(vars(record))`) with no
/// validation beyond truthiness, so any string field may come back in a write
/// response as a number/bool (e.g. `{"base_url": 3}`). A strict `as String?`
/// cast throws a TypeError and takes down GET /providers / the provider form
/// parsing. Coerce through toString(), preserving the backend's normal string
/// values while tolerating scalar echoes, like the polymorphic
/// models/headers_template/default fields. Returns [fallback] for a null value.
String _coerceString(Object? value, String fallback) =>
    value?.toString() ?? fallback;

/// Parse a list-valued backend field that may arrive as a non-list JSON scalar.
///
/// The `POST /apps` router builds `AppParameter(**p)` straight from the request
/// payload and stores the manifest verbatim, and `GET /apps/{app_id}/config-schema`
/// passes the stored `config_schema` array through unchanged. A caller can
/// therefore supply `enum` as a scalar (e.g. `"send"`), which a strict
/// `as List<dynamic>?` cast rejects with a TypeError. Treat a scalar as a
/// single-element list and preserve the per-element `toString()` coercion the
/// models already apply, so one oddly-typed entry cannot break the response.
List<String> _coerceStringList(Object? value) {
  if (value is List) return value.map((e) => e.toString()).toList();
  if (value == null) return const [];
  return [value.toString()];
}

/// Parse a backend-emitted array of JSON objects, skipping any entry that is
/// not an object instead of throwing a `TypeError` on a strict `as Map` cast.
///
/// Used by [AgentRuntime.fromJson] for the four arrays the runtime routers
/// assemble from several services (`recent_actions`, `notes`, `alarms`,
/// `open_tabs`). Those payloads are built by `agents_router.py` from rows
/// supplied by other services — notably the alarms path, which is already
/// known to read the wrong state key (`alarm_service` vs `alarm_svc`) — so a
/// single scalar/null entry must not take down the whole `/agents/runtime`
/// (dashboard) or `/agents/{id}/runtime` decode. Each map is normalised via
/// `Map<String, dynamic>.from` so a `Map<dynamic, dynamic>` from `jsonDecode`
/// is accepted too.
List<T> _parseObjectList<T>(
  Object? value,
  T Function(Map<String, dynamic> json) build,
) {
  if (value is! List) return <T>[];
  return value
      .whereType<Map>()
      .map((e) => build(Map<String, dynamic>.from(e)))
      .toList();
}

/// Parse a map-valued provider field that the create/update routers echo
/// verbatim from the request payload (`payload.get("models", {})`, etc.).
///
/// On the GET path the backend's own row converters (`_j`, `_jd`, `_jb` in
/// `endpoint/database.py`) accept **either** a real JSON object **or** a
/// JSON-encoded string (`json.loads(val)`) for these columns. A write response
/// skips that conversion and echoes whatever the caller sent, so a
/// string-encoded map — or any other scalar — can appear in the same field.
/// A strict `as Map<String, dynamic>?` cast would throw a `TypeError` and take
/// down GET /providers / provider create-update parsing. Accept the normal map,
/// decode stringified JSON maps the same way the backend does, and fall back to
/// an empty map for anything else. Values are left as raw JSON objects; the
/// callers coerce them to String/bool as appropriate.
Map<String, dynamic> _coerceStringMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is String && value.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      // Fall through: a non-JSON string is not a usable map.
    }
  }
  return {};
}

/// Parse an integer-valued backend field that may arrive as an int, a
/// fractional num (SQLite REAL), or a numeric string. Returns [fallback] for
/// null/unparseable values so a malformed row never takes down list parsing.
int _coerceInt(Object? value, int fallback) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

/// Parse a boolean-valued backend field that may arrive as a bool, a numeric
/// SQLite flag (`0`/`1`), or a textual flag (`"true"`/`"1"`/`"yes"`).
///
/// The provider write routers echo such fields verbatim from the request
/// payload, while GET responses pass them through `bool(...)` in the backend's
/// row converter. Accepting all three encodings keeps a write response from
/// throwing a `TypeError` (or misreporting an active model as inactive) when a
/// caller supplies a non-bool JSON scalar — mirroring the backend's own
/// `.lower() in ("true", "1", "yes")` parsing for config flags.
bool _coerceBool(Object? value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    return value.toLowerCase() == 'true' ||
        value == '1' ||
        value.toLowerCase() == 'yes';
  }
  return false;
}

/// Nullable-string counterpart of [_coerceString]: keeps an absent/null field
/// null (for optional fields such as `model_ref`) but stringifies any echoed
/// scalar so a write response cannot throw a TypeError.
String? _coerceStringOrNull(Object? value) => value?.toString();

/// Like [_coerceBool], but preserves the caller's default when the field is
/// absent. Used by `AgentRecord` flags whose backend default is `true`
/// (`show_context_window`, `show_notes`, `show_diary`, `show_time`) — feeding a
/// null through [_coerceBool] directly would yield `false` instead.
bool _coerceBoolOrDefault(Object? value, bool fallback) =>
    value == null ? fallback : _coerceBool(value);

/// Typed request payload for `POST /agents` and `PUT /agents/{agent_id}`.
///
/// Mirrors exactly the keys the backend's `create_agent`/`update_agent` routers
/// read from the encrypted body. Read-only/derived fields carried by
/// [AgentRecord] (`agent_id`, `last_context`, timestamps, …) are deliberately
/// not emitted — the backend ignores them on write. Fields are nullable so an
/// update can be a true partial update (omitted keys mean "leave unchanged"),
/// while [toCreateJson] lets the backend apply its documented defaults for any
/// field the caller leaves unset.
class AgentMutation {
  final String name;
  final int? contextWindow;
  final String? modelRef;
  final String? backupModelRef;
  final int? maxPastActions;
  final bool? agentCanChangeMaxPastActions;
  final bool? showTime;
  final String? status;

  const AgentMutation({
    this.name = '',
    this.contextWindow,
    this.modelRef,
    this.backupModelRef,
    this.maxPastActions,
    this.agentCanChangeMaxPastActions,
    this.showTime,
    this.status,
  });

  /// Body for `POST /agents`. `name` is always sent (the backend rejects an
  /// empty/missing name with 422); omitted fields fall back to the backend's
  /// defaults (`context_window=1000000`, `max_past_actions=15`, `show_time=true`).
  Map<String, dynamic> toCreateJson() => <String, dynamic>{
        'name': name,
        if (contextWindow != null) 'context_window': contextWindow,
        if (modelRef != null) 'model_ref': modelRef,
        if (backupModelRef != null) 'backup_model_ref': backupModelRef,
        if (maxPastActions != null) 'max_past_actions': maxPastActions,
        if (agentCanChangeMaxPastActions != null)
          'agent_can_change_max_past_actions': agentCanChangeMaxPastActions,
        if (showTime != null) 'show_time': showTime,
      };

  /// Body for `PUT /agents/{agent_id}` — a partial update of the supplied keys.
  /// Only non-null fields are emitted; `name` is included only when non-empty
  /// (the backend treats an absent name as "leave unchanged"). `status` is
  /// writable here but not on create, matching the backend routers.
  Map<String, dynamic> toUpdateJson() => <String, dynamic>{
        if (name.isNotEmpty) 'name': name,
        if (contextWindow != null) 'context_window': contextWindow,
        if (modelRef != null) 'model_ref': modelRef,
        if (backupModelRef != null) 'backup_model_ref': backupModelRef,
        if (maxPastActions != null) 'max_past_actions': maxPastActions,
        if (agentCanChangeMaxPastActions != null)
          'agent_can_change_max_past_actions': agentCanChangeMaxPastActions,
        if (showTime != null) 'show_time': showTime,
        if (status != null) 'status': status,
      };
}

class AgentRecord {
  final int? id;
  final String agentId;
  final String name;
  final int contextWindow;
  final String? modelRef;
  final String? backupModelRef;
  final int maxPastActions;
  final bool agentCanChangeMaxPastActions;
  final bool showContextWindow;
  final bool showNotes;
  final bool showDiary;
  final bool showTime;
  String status;
  final String? lastContext;
  final String? lastContextUpdatedAt;
  final String? createdAt;
  final String? updatedAt;

  AgentRecord({
    this.id,
    required this.agentId,
    required this.name,
    this.contextWindow = 4096,
    this.modelRef,
    this.backupModelRef,
    this.maxPastActions = 15,
    this.agentCanChangeMaxPastActions = false,
    this.showContextWindow = true,
    this.showNotes = true,
    this.showDiary = true,
    this.showTime = true,
    this.status = 'active',
    this.lastContext,
    this.lastContextUpdatedAt,
    this.createdAt,
    this.updatedAt,
  });

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'name': name,
        'context_window': contextWindow,
        if (modelRef != null) 'model_ref': modelRef,
        if (backupModelRef != null) 'backup_model_ref': backupModelRef,
        'max_past_actions': maxPastActions,
        'agent_can_change_max_past_actions': agentCanChangeMaxPastActions,
        'show_context_window': showContextWindow,
        'show_notes': showNotes,
        'show_diary': showDiary,
        'show_time': showTime,
        'status': status,
      };

  /// The write routers echo `name`/`model_ref`/`backup_model_ref`, the
  /// `agent_can_change_max_past_actions`/`show_time` flags and `status`
  /// verbatim from the request body (no validation), and SQLite INTEGER
  /// columns can read back as fractional nums. Strict `as` casts here were the
  /// only ones left in the record models, so one oddly-typed echoed field
  /// threw a TypeError and took down the whole agents list / runtime parse.
  /// Coerce every field through the shared helpers exactly like
  /// [ProviderRecord] / [AppRecord] / [NoteRecord] already do.
  factory AgentRecord.fromJson(Map<String, dynamic> json) => AgentRecord(
        id: json['id'] == null ? null : _coerceInt(json['id'], 0),
        agentId: _coerceString(json['agent_id'], ''),
        name: _coerceString(json['name'], ''),
        contextWindow: _coerceInt(json['context_window'], 4096),
        modelRef: _coerceStringOrNull(json['model_ref']),
        backupModelRef: _coerceStringOrNull(json['backup_model_ref']),
        maxPastActions: _coerceInt(json['max_past_actions'], 15),
        agentCanChangeMaxPastActions: _coerceBoolOrDefault(
            json['agent_can_change_max_past_actions'], false),
        showContextWindow:
            _coerceBoolOrDefault(json['show_context_window'], true),
        showNotes: _coerceBoolOrDefault(json['show_notes'], true),
        showDiary: _coerceBoolOrDefault(json['show_diary'], true),
        showTime: _coerceBoolOrDefault(json['show_time'], true),
        status: _coerceString(json['status'], 'active'),
        lastContext: _coerceStringOrNull(json['last_context']),
        lastContextUpdatedAt:
            _coerceStringOrNull(json['last_context_updated_at']),
        createdAt: _coerceStringOrNull(json['created_at']),
        updatedAt: _coerceStringOrNull(json['updated_at']),
      );
}

/// Response of the authenticated health probe `GET /health/secured`.
///
/// Unlike the public `/health` route, this endpoint requires a JWT Bearer
/// token and is not in the backend's encryption-exclusion list, so its body
/// arrives as an AES-256-GCM envelope that `ApiClient` decrypts before parsing.
class SecuredHealthStatus {
  final String status;
  final String timestamp;
  final String version;
  final bool authenticated;

  const SecuredHealthStatus({
    this.status = '',
    this.timestamp = '',
    this.version = '',
    this.authenticated = false,
  });

  factory SecuredHealthStatus.fromJson(Map<String, dynamic> json) =>
      SecuredHealthStatus(
        status: json['status'] as String? ?? '',
        timestamp: json['timestamp'] as String? ?? '',
        version: json['version'] as String? ?? '',
        authenticated: json['authenticated'] as bool? ?? false,
      );
}

/// Response of the public plain `GET /health` heartbeat.
///
/// Unlike [SecuredHealthStatus], this route needs no JWT and is excluded from
/// the encryption middleware, so its body arrives as plain JSON. This closes
/// the coverage gap where `GET /health` was the only backend endpoint whose
/// response had no typed model (the connection layer previously used only its
/// status code and discarded the body).
class PublicHealthStatus {
  final String status;
  final String timestamp;
  final String version;

  const PublicHealthStatus({
    this.status = '',
    this.timestamp = '',
    this.version = '',
  });

  factory PublicHealthStatus.fromJson(Map<String, dynamic> json) =>
      PublicHealthStatus(
        status: json['status'] as String? ?? '',
        timestamp: json['timestamp'] as String? ?? '',
        version: json['version'] as String? ?? '',
      );
}

class DiaryEntry {
  final String date;
  final String content;
  final String? createdAt;
  final String? updatedAt;

  DiaryEntry({
    required this.date,
    required this.content,
    this.createdAt,
    this.updatedAt,
  });

  factory DiaryEntry.fromJson(Map<String, dynamic> json) => DiaryEntry(
        date: json['date'] as String? ?? '',
        content: json['content'] as String? ?? '',
        createdAt: json['created_at'] as String?,
        updatedAt: json['updated_at'] as String?,
      );
}

/// Acknowledgement returned by `POST /agents/{agent_id}/diary`.
///
/// The append route does not return a [DiaryEntry]; it confirms the write and
/// reports the date that was appended to.
class DiaryAppendResult {
  final bool success;
  final String date;
  final String type;
  final String pastActionSummary;

  DiaryAppendResult({
    this.success = false,
    this.date = '',
    this.type = '',
    this.pastActionSummary = '',
  });

  factory DiaryAppendResult.fromJson(Map<String, dynamic> json) =>
      DiaryAppendResult(
        success: json['success'] as bool? ?? false,
        date: json['date'] as String? ?? '',
        type: json['type'] as String? ?? '',
        pastActionSummary: json['past_action_summary'] as String? ?? '',
      );
}

/// A persistent note attached to an agent.
///
/// Backend responses use `note_id` as the identifier (not `id`). Several
/// endpoints return only a subset of the row:
///  * `GET /agents/{agent_id}/notes` list rows omit `agent_id` (the owner is
///    only on the enclosing wrapper), so [NotesService.getNotes] supplies it.
///  * `POST /agents/{agent_id}/notes` returns an acknowledgement with no
///    `max_interactions`, so [NotesService.createNote] supplies the requested
///    budget.
///
/// [fromJson] therefore accepts optional [agentId]/[maxInteractions] overrides
/// for values the service already knows from the request context. A value
/// present in the JSON always wins, so full rows (`GET /notes/{note_id}`) parse
/// unchanged.
class NoteRecord {
  final String noteId;
  final String agentId;
  final String title;
  final String content;
  final int maxInteractions;
  final int interactionCount;
  final String? createdAt;
  final String? updatedAt;

  NoteRecord({
    required this.noteId,
    required this.agentId,
    this.title = '',
    this.content = '',
    this.maxInteractions = 10,
    this.interactionCount = 0,
    this.createdAt,
    this.updatedAt,
  });

  factory NoteRecord.fromJson(
    Map<String, dynamic> json, {
    String? agentId,
    int? maxInteractions,
  }) =>
      NoteRecord(
        noteId: (json['note_id'] ?? json['id']) as String? ?? '',
        agentId: json['agent_id'] as String? ?? agentId ?? '',
        // The create router echoes `title`/`content` straight from the request
        // payload (`payload.get("title", "")`, no validation), so a scalar JSON
        // value in a write response must not throw a TypeError and take down
        // the notes list/create parsing. Coerce through toString() like the
        // other polymorphic fields (ProviderRecord, AppParameter.default).
        title: _coerceString(json['title'], ''),
        content: _coerceString(json['content'], ''),
        // The create router takes `max_interactions` straight from the request
        // payload with no validation and the DB column is INTEGER-affinity, so
        // a fractional JSON number is stored as REAL and read back as a `num`.
        // Coerce through num (as for the provider numeric fields) so a single
        // such row cannot throw a TypeError and take down the whole notes list.
        // A value present in the JSON still wins over the request-context
        // override.
        maxInteractions: json['max_interactions'] != null
            ? _coerceInt(json['max_interactions'], maxInteractions ?? 10)
            : (maxInteractions ?? 10),
        interactionCount: _coerceInt(json['interaction_count'], 0),
        createdAt: json['created_at'] as String?,
        updatedAt: json['updated_at'] as String?,
      );
}

/// Acknowledgement returned by `POST /notes/{note_id}/extend`.
///
/// The extend route confirms the new interaction budget rather than returning a
/// full [NoteRecord], so it is parsed with its own model like the other
/// write-acknowledgement endpoints (diary append, alarm create/cancel).
class NoteExtendResult {
  final String noteId;
  final int maxInteractions;
  final String status;

  const NoteExtendResult({
    this.noteId = '',
    this.maxInteractions = 10,
    this.status = '',
  });

  factory NoteExtendResult.fromJson(Map<String, dynamic> json) =>
      NoteExtendResult(
        noteId: (json['note_id'] ?? json['id']) as String? ?? '',
        // The extend router echoes `max_interactions` verbatim from the payload
        // (no validation), so a fractional JSON number comes back as a `num`.
        maxInteractions: _coerceInt(json['max_interactions'], 10),
        status: json['status'] as String? ?? '',
      );
}

/// Acknowledgement returned by `PUT /notes/{note_id}`.
///
/// The update route confirms the write with only `{note_id, content, title}` —
/// it does not echo the full note row, so it carries no `agent_id`,
/// `max_interactions` or timestamps. Parsing it as a [NoteRecord] would leave
/// [NoteRecord.agentId] empty; this model mirrors the other write-acknowledgement
/// endpoints ([NoteExtendResult], `DiaryAppendResult`, `AlarmCreateResult`).
/// [title] is nullable because the backend sends `null` when the update omits it.
class NoteUpdateResult {
  final String noteId;
  final String content;
  final String? title;

  const NoteUpdateResult({
    this.noteId = '',
    this.content = '',
    this.title,
  });

  factory NoteUpdateResult.fromJson(Map<String, dynamic> json) =>
      NoteUpdateResult(
        noteId: (json['note_id'] ?? json['id']) as String? ?? '',
        // PUT /notes/{note_id} echoes `content`/`title` verbatim from the
        // request (no validation). Coerce scalars so an echoed non-string
        // cannot throw; `title` stays nullable because a null means "omit".
        content: _coerceString(json['content'], ''),
        title: json['title']?.toString(),
      );
}

/// Generic acknowledgement returned by the backend's DELETE routes.
///
/// The backend uses two response shapes for successful deletes:
///  * `{"deleted": true}` — `DELETE /agents/{agent_id}`, `/providers/{name}`,
///    `/apps/{app_id}` and `/agents/{agent_id}/apps/{app_id}`;
///  * `{"note_id": ..., "status": "deleted"}` — `DELETE /notes/{note_id}`
///    (the analogous alarm route returns `{"alarm_id", "status":"cancelled"}`,
///    parsed by [AlarmCancelResult]).
///
/// These bodies used to be discarded (`Future<void>`), throwing away the
/// server's confirmation. Parsing them gives every delete endpoint a typed
/// result consistent with the other write acknowledgements
/// ([NoteExtendResult], [NoteUpdateResult], [DiaryAppendResult], …).
class DeleteResult {
  /// True for the `{"deleted": true}` shape. For status-shaped responses it is
  /// inferred from a non-empty [status].
  final bool deleted;

  /// `deleted` / `cancelled` for status-shaped responses, empty otherwise.
  final String status;

  /// Deleted entity id, when the backend echoes one (`note_id`/`alarm_id`/`id`).
  final String? id;

  const DeleteResult({
    this.deleted = false,
    this.status = '',
    this.id,
  });

  factory DeleteResult.fromJson(Map<String, dynamic> json) {
    final status = json['status'] as String? ?? '';
    return DeleteResult(
      deleted: json['deleted'] as bool? ?? status.isNotEmpty,
      status: status,
      id: (json['note_id'] ?? json['alarm_id'] ?? json['id']) as String?,
    );
  }
}

/// An alarm belonging to an agent, as returned by
/// `GET /agents/{agent_id}/alarms`.
///
/// List rows use `id` and `alarm_time`; the create acknowledgement uses
/// `alarm_id` and `time`. Both spellings are accepted so parsing is robust.
class AlarmRecord {
  final String id;
  final String agentId;
  final String alarmTime;
  final String timeType;
  final String message;
  final bool triggered;
  final String? createdAt;

  AlarmRecord({
    required this.id,
    required this.agentId,
    required this.alarmTime,
    this.timeType = 'agent',
    this.message = '',
    this.triggered = false,
    this.createdAt,
  });

  factory AlarmRecord.fromJson(Map<String, dynamic> json) => AlarmRecord(
        // The list/batch rows use `id`/`alarm_time`, while the create
        // acknowledgement uses `alarm_id`/`time` — and `POST
        // /agents/{agent_id}/alarms` echoes `time`/`message` straight from the
        // request with no validation beyond truthiness. Coerce every field
        // through the shared helpers exactly like AgentRecord/NoteRecord/
        // AppRecord, so a scalar encoding in any response (or in RuntimeService's
        // alarm backfill) cannot throw a TypeError and take down the parse.
        id: _coerceString(json['id'] ?? json['alarm_id'], ''),
        agentId: _coerceString(json['agent_id'], ''),
        alarmTime: _coerceString(json['alarm_time'] ?? json['time'], ''),
        timeType: _coerceString(json['time_type'], 'agent'),
        message: _coerceString(json['message'], ''),
        // `triggered` is `bool()` on the backend list/batch rows, but an echoed
        // or forwarded flag may be stringified ("true"/"1"); _coerceBool accepts
        // the same spellings the backend's config parser does.
        triggered: _coerceBool(json['triggered']),
        createdAt: _coerceStringOrNull(json['created_at']),
      );
}

/// Acknowledgement returned by `POST /agents/{agent_id}/alarms`.
class AlarmCreateResult {
  final String alarmId;
  final String agentId;
  final String time;
  final String message;

  AlarmCreateResult({
    required this.alarmId,
    required this.agentId,
    required this.time,
    required this.message,
  });

  factory AlarmCreateResult.fromJson(Map<String, dynamic> json) =>
      AlarmCreateResult(
        alarmId: (json['alarm_id'] ?? json['id']) as String? ?? '',
        agentId: json['agent_id'] as String? ?? '',
        // POST /agents/{agent_id}/alarms echoes `time`/`message` straight from
        // the payload with no validation, so a scalar JSON value must not
        // throw a TypeError and break alarm-create parsing.
        time: _coerceString(json['time'] ?? json['alarm_time'], ''),
        message: _coerceString(json['message'], ''),
      );
}

/// Acknowledgement returned by `DELETE /alarms/{alarm_id}`.
class AlarmCancelResult {
  final String alarmId;
  final String status;

  AlarmCancelResult({required this.alarmId, required this.status});

  factory AlarmCancelResult.fromJson(Map<String, dynamic> json) =>
      AlarmCancelResult(
        alarmId: (json['alarm_id'] ?? json['id']) as String? ?? '',
        status: json['status'] as String? ?? '',
      );
}

/// A manifest parameter/output declared by an app.
///
/// Backend manifests (`AppParameter` in `apps_service/models.py`) declare
/// defaults polymorphically: `"poll"` (string), `20` (int) and `False` (bool)
/// all occur in shipped manifests. Keeping [defaultValue] as [Object?] and
/// passing the raw JSON value through mirrors [AppConfigField] and avoids a
/// `TypeError` from a `as String?` cast on numeric/boolean defaults.
class AppParameter {
  final String name;
  final String type;
  final String description;
  final bool required;
  final Object? defaultValue;
  final List<String> enumValues;

  AppParameter({
    this.name = '',
    this.type = 'string',
    this.description = '',
    this.required = false,
    this.defaultValue,
    this.enumValues = const [],
  });

  factory AppParameter.fromJson(Map<String, dynamic> json) => AppParameter(
        // The backend stores a registered app's manifest verbatim: the
        // `POST /apps` router builds `AppParameter(**p)` straight from the
        // request payload with no validation, and `_manifest_to_json` dumps
        // those values unchanged. A caller can therefore supply any of these
        // fields as a JSON scalar (e.g. `{"name": 3, "enum": "send"}`). Strict
        // `as String?` / `as List<dynamic>?` casts would throw a TypeError and
        // take down the whole manifest / config-schema response. Coerce through
        // [_coerceString]/[_coerceStringList] (as for the `required` flag below)
        // so every verbatim echo stays parseable regardless of its JSON type.
        name: _coerceString(json['name'], ''),
        type: _coerceString(json['type'], 'string'),
        description: _coerceString(json['description'], ''),
        required: _coerceBool(json['required']),
        defaultValue: json['default'],
        enumValues: _coerceStringList(json['enum']),
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'type': type,
        'description': description,
        'required': required,
        if (defaultValue != null) 'default': defaultValue,
        if (enumValues.isNotEmpty) 'enum': enumValues,
      };
}

/// Typed request payload for `POST /apps` (register a custom app).
///
/// Mirrors the keys the backend's `register_app` router reads from the
/// encrypted body (`apps_service/models.py` `AppManifest` plus the router's
/// `directory` field). Building the body with [toJson] instead of a hand-written
/// map keeps the snake_case keys, the nested [AppParameter] parameter/output
/// lists and their polymorphic `default` values correctly typed.
///
/// The backend derives `app_id` from [name] when it is empty and always forces
/// `type` to `"custom"`, so neither needs to be supplied. `config_schema` is
/// likewise not read by the register route and is omitted on purpose.
class AppManifest {
  final String appId;
  final String name;
  final String description;
  final String version;
  final String author;
  final String icon;
  final List<AppParameter> parameters;
  final List<AppParameter> outputs;
  final bool requiresConfirmation;
  final int timeoutSeconds;
  final String? directory;

  const AppManifest({
    this.appId = '',
    required this.name,
    this.description = '',
    this.version = '1.0.0',
    this.author = 'custom',
    this.icon = '◆',
    this.parameters = const [],
    this.outputs = const [],
    this.requiresConfirmation = false,
    this.timeoutSeconds = 30,
    this.directory,
  });

  Map<String, dynamic> toJson() => {
        if (appId.isNotEmpty) 'app_id': appId,
        'name': name,
        'description': description,
        'version': version,
        'author': author,
        'icon': icon,
        'parameters': parameters.map((p) => p.toJson()).toList(),
        'outputs': outputs.map((p) => p.toJson()).toList(),
        'requires_confirmation': requiresConfirmation,
        'timeout_seconds': timeoutSeconds,
        if (directory != null) 'directory': directory,
      };
}

/// Typed request payload for `PUT /apps/{app_id}`.
///
/// Mirrors exactly the keys the backend's `update_app` router reads from the
/// encrypted body. Every field is nullable so an update is a true partial
/// update: omitted keys are not emitted, and the backend's
/// `COALESCE(?, column)` keeps their stored values. Unlike [AppManifest] (the
/// create payload), the backend does not derive or force any field here —
/// notably `app_id`, `type`, `author`, `manifest` and `directory` are not read
/// by the update route and are deliberately absent.
///
/// An empty string is a meaningful value (e.g. clearing `description`), so it
/// is emitted as-is; only `null` means "leave unchanged".
class AppUpdate {
  final String? name;
  final String? description;
  final String? version;
  final String? icon;
  final bool? isAvailable;
  final bool? requiresConfirmation;
  final int? timeoutSeconds;

  const AppUpdate({
    this.name,
    this.description,
    this.version,
    this.icon,
    this.isAvailable,
    this.requiresConfirmation,
    this.timeoutSeconds,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (name != null) 'name': name,
        if (description != null) 'description': description,
        if (version != null) 'version': version,
        if (icon != null) 'icon': icon,
        if (isAvailable != null) 'is_available': isAvailable,
        if (requiresConfirmation != null)
          'requires_confirmation': requiresConfirmation,
        if (timeoutSeconds != null) 'timeout_seconds': timeoutSeconds,
      };
}

/// A single configurable field advertised by an app manifest's `config_schema`.
///
/// Returned by `GET /apps/{app_id}/config-schema`. Defaults are polymorphic in
/// the backend manifests (string, int or bool), so [defaultValue] is kept raw.
/// Select fields also advertise an allowed-value list under `enum`
/// (e.g. an `op` field restricted to `send|inbox|sent`); [enumValues] preserves
/// it so callers can render a constrained picker instead of a free-text input.
class AppConfigField {
  final String name;
  final String type;
  final String label;
  final String description;
  final bool required;
  final Object? defaultValue;
  final List<String> enumValues;

  const AppConfigField({
    required this.name,
    this.type = 'string',
    this.label = '',
    this.description = '',
    this.required = false,
    this.defaultValue,
    this.enumValues = const [],
  });

  factory AppConfigField.fromJson(Map<String, dynamic> json) => AppConfigField(
        // `GET /apps/{app_id}/config-schema` passes the stored manifest's
        // `config_schema` array through verbatim (no normalisation on the
        // backend), and `POST /apps` stores caller-supplied entries unchanged.
        // Any of these fields can therefore arrive as a JSON scalar. Strict
        // casts would throw a TypeError and take down the whole schema
        // response, so coerce the strings/enum list and the flag (below) the
        // same way every other verbatim echoed field is handled.
        name: _coerceString(json['name'], ''),
        type: _coerceString(json['type'], 'string'),
        label: _coerceString(json['label'], ''),
        description: _coerceString(json['description'], ''),
        required: _coerceBool(json['required']),
        defaultValue: json['default'],
        enumValues: _coerceStringList(json['enum']),
      );
}

/// Response of `GET /apps/{app_id}/config-schema`.
class AppConfigSchema {
  final String appId;
  final List<AppConfigField> fields;

  const AppConfigSchema({
    required this.appId,
    this.fields = const [],
  });

  factory AppConfigSchema.fromJson(Map<String, dynamic> json) => AppConfigSchema(
        appId: json['app_id'] as String? ?? '',
        // The backend passes the stored manifest's `config_schema` through
        // verbatim (`GET /apps/{app_id}/config-schema` does no normalisation),
        // so the value itself can be a non-list scalar as well as containing
        // scalar entries. A strict `as List<dynamic>?` cast on the top level
        // would throw a TypeError and take down the whole schema response — the
        // same failure mode the entry-level coercion in AppConfigField and the
        // shared _parseObjectList helper exist to prevent. Reuse that helper so
        // both the container and its entries are validated: a malformed
        // `config_schema` degrades to an empty field list instead of crashing
        // the decode.
        fields: _parseObjectList(
          json['config_schema'],
          AppConfigField.fromJson,
        ),
      );
}

class AppRecord {
  final int? id;
  final String appId;
  final String name;
  final String description;
  final String version;
  final String author;
  final String type;
  final String icon;
  final String? manifest;
  final String? directory;
  final bool isAvailable;
  final bool requiresConfirmation;
  final int timeoutSeconds;
  final String? createdAt;
  final String? updatedAt;

  AppRecord({
    this.id,
    required this.appId,
    required this.name,
    this.description = '',
    this.version = '1.0.0',
    this.author = 'system',
    this.type = 'builtin',
    this.icon = '◆',
    this.manifest,
    this.directory,
    this.isAvailable = true,
    this.requiresConfirmation = false,
    this.timeoutSeconds = 30,
    this.createdAt,
    this.updatedAt,
  });

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'app_id': appId,
        'name': name,
        'description': description,
        'version': version,
        'author': author,
        'type': type,
        'icon': icon,
        if (manifest != null) 'manifest': manifest,
        if (directory != null) 'directory': directory,
        'is_available': isAvailable,
        'requires_confirmation': requiresConfirmation,
        'timeout_seconds': timeoutSeconds,
      };

  factory AppRecord.fromJson(Map<String, dynamic> json) => AppRecord(
        id: json['id'] as int?,
        appId: json['app_id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        description: json['description'] as String? ?? '',
        version: json['version'] as String? ?? '1.0.0',
        author: json['author'] as String? ?? 'system',
        type: json['type'] as String? ?? 'builtin',
        icon: json['icon'] as String? ?? '◆',
        manifest: json['manifest'] as String?,
        directory: json['directory'] as String?,
        isAvailable: json['is_available'] as bool? ?? true,
        requiresConfirmation: json['requires_confirmation'] as bool? ?? false,
        // The register/update app routers take `timeout_seconds` straight from
        // the request dict with no validation (`payload.get("timeout_seconds",
        // 30)`) and the column has INTEGER affinity. A fractional JSON number is
        // therefore stored as REAL and read back as a `num`, which a strict
        // `as int?` cast rejects with a TypeError — taking down GET /apps and
        // /apps/all list parsing. Coerce through num/int.tryParse like the
        // provider numeric fields and note interaction counts so any JSON
        // encoding parses safely.
        timeoutSeconds: _coerceInt(json['timeout_seconds'], 30),
        createdAt: json['created_at'] as String?,
        updatedAt: json['updated_at'] as String?,
      );
}

class AgentAppRecord {
  final int? id;
  final String agentId;
  final String appId;
  final bool isEnabled;
  final String? config;
  final String? installedAt;
  final String? updatedAt;

  AgentAppRecord({
    this.id,
    required this.agentId,
    required this.appId,
    this.isEnabled = true,
    this.config,
    this.installedAt,
    this.updatedAt,
  });

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'agent_id': agentId,
        'app_id': appId,
        'is_enabled': isEnabled,
        if (config != null) 'config': config,
      };

  factory AgentAppRecord.fromJson(Map<String, dynamic> json) => AgentAppRecord(
        id: json['id'] as int?,
        agentId: json['agent_id'] as String? ?? '',
        appId: json['app_id'] as String? ?? '',
        isEnabled: json['is_enabled'] as bool? ?? true,
        config: json['config'] as String?,
        installedAt: json['installed_at'] as String?,
        updatedAt: json['updated_at'] as String?,
      );
}

/// A group of apps to install together (`GET /app-sets`).
class AppSet {
  const AppSet({
    required this.id,
    required this.name,
    this.description = '',
    this.appIds = const [],
  });

  final String id, name, description;
  final List<String> appIds;
}

/// Apps of one kind, shown as one entry (`GET /app-groups`). Each app keeps its
/// own id, settings and tabs.
class AppGroup {
  const AppGroup({
    required this.id,
    required this.name,
    this.description = '',
    this.appIds = const [],
  });

  final String id, name, description;
  final List<String> appIds;
}

/// A recent harness action embedded in the agent runtime summaries
/// (`GET /agents/runtime`, `GET /agents/{agent_id}/runtime`).
///
/// The backend truncates [content] to 200 characters for these embedded rows.
class RecentAction {
  final String role;
  final String summary;
  final String content;
  final String? createdAt;

  const RecentAction({
    this.role = '',
    this.summary = '',
    this.content = '',
    this.createdAt,
  });

  factory RecentAction.fromJson(Map<String, dynamic> json) => RecentAction(
        role: json['role'] as String? ?? '',
        summary: json['summary'] as String? ?? '',
        content: json['content'] as String? ?? '',
        createdAt: json['created_at'] as String?,
      );
}

/// A truncated note row embedded in the agent runtime summaries.
///
/// The backend emits the note id under `id` (not `note_id`) and caps [content]
/// at 200 characters, so this is a dedicated model rather than a full
/// [NoteRecord]. [fromJson] accepts both id spellings for robustness.
class RuntimeNote {
  final String noteId;
  final String title;
  final String content;
  final String? createdAt;

  const RuntimeNote({
    required this.noteId,
    this.title = '',
    this.content = '',
    this.createdAt,
  });

  factory RuntimeNote.fromJson(Map<String, dynamic> json) => RuntimeNote(
        noteId: (json['note_id'] ?? json['id']) as String? ?? '',
        title: json['title'] as String? ?? '',
        content: json['content'] as String? ?? '',
        createdAt: json['created_at'] as String?,
      );
}

class AgentRuntime {
  final AgentRecord agent;
  final List<RecentAction> recentActions;
  final List<RuntimeNote> notes;
  final int notesCount;
  final int diaryCount;
  final String? latestDiary;
  final int alarmsCount;
  final List<AlarmRecord> alarms;
  final List<TabRecord> openTabs;
  final int installedAppsCount;
  final int enabledAppsCount;
  final int contextWindow;

  AgentRuntime({
    required this.agent,
    this.recentActions = const [],
    this.notes = const [],
    this.notesCount = 0,
    this.diaryCount = 0,
    this.latestDiary,
    this.alarmsCount = 0,
    this.alarms = const [],
    this.openTabs = const [],
    this.installedAppsCount = 0,
    this.enabledAppsCount = 0,
    this.contextWindow = 4096,
  });

  /// Return a copy with selected fields replaced.
  ///
  /// Used by [RuntimeService] to backfill [alarms]/[alarmsCount] from the
  /// authoritative owner-scoped alarms endpoint: both backend runtime routes
  /// currently emit an empty `alarms` list because they look the service up
  /// under `app.state.alarm_service` while it is registered as `alarm_svc`, so
  /// the value parsed here cannot be trusted as-is.
  AgentRuntime copyWith({
    List<AlarmRecord>? alarms,
    int? alarmsCount,
  }) =>
      AgentRuntime(
        agent: agent,
        recentActions: recentActions,
        notes: notes,
        notesCount: notesCount,
        diaryCount: diaryCount,
        latestDiary: latestDiary,
        alarmsCount: alarmsCount ?? this.alarmsCount,
        alarms: alarms ?? this.alarms,
        openTabs: openTabs,
        installedAppsCount: installedAppsCount,
        enabledAppsCount: enabledAppsCount,
        contextWindow: contextWindow,
      );

  factory AgentRuntime.fromJson(Map<String, dynamic> json) {
    final agentJson = json['agent'] as Map<String, dynamic>? ?? {};
    return AgentRuntime(
      agent: AgentRecord.fromJson(agentJson),
      // The runtime routers assemble these arrays from rows supplied by other
      // services (past actions, notes, alarms, tabs). A non-list value or a
      // scalar entry must not throw a TypeError and take down the whole runtime
      // decode — especially the alarms array, whose backend source path is
      // already known to be broken (`alarm_service` vs `alarm_svc`).
      recentActions:
          _parseObjectList(json['recent_actions'], RecentAction.fromJson),
      notes: _parseObjectList(json['notes'], RuntimeNote.fromJson),
      notesCount: json['notes_count'] as int? ?? 0,
      diaryCount: json['diary_count'] as int? ?? 0,
      latestDiary: json['latest_diary'] as String?,
      alarmsCount: json['alarms_count'] as int? ?? 0,
      alarms: _parseObjectList(json['alarms'], AlarmRecord.fromJson),
      openTabs: _parseObjectList(json['open_tabs'], TabRecord.fromJson),
      installedAppsCount: json['installed_apps_count'] as int? ?? 0,
      enabledAppsCount: json['enabled_apps_count'] as int? ?? 0,
      // The runtime routers emit this verbatim from the uncast SQLite column
      // (agents_router.py `result["context_window"] = a.context_window`, from
      // agents_service/database.py `context_window=row["context_window"]`),
      // just like the nested `agent` object that AgentRecord parses. Coerce it
      // the same way so a fractional REAL / numeric string cannot throw a
      // TypeError and take down the whole /agents/runtime decode.
      contextWindow: _coerceInt(json['context_window'], 4096),
    );
  }
}

class PeriodTokenUsage {
  final int inputTokens;
  final int outputTokens;
  final double cost;
  final int runs;

  PeriodTokenUsage({
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.cost = 0.0,
    this.runs = 0,
  });

  factory PeriodTokenUsage.fromJson(Map<String, dynamic> json) =>
      PeriodTokenUsage(
        inputTokens: json['input_tokens'] as int? ?? 0,
        outputTokens: json['output_tokens'] as int? ?? 0,
        cost: (json['cost'] as num?)?.toDouble() ?? 0.0,
        runs: json['runs'] as int? ?? 0,
      );
}

class AgentTokenSummary {
  final String name;
  final Map<String, PeriodTokenUsage> periods;

  AgentTokenSummary({required this.name, required this.periods});

  factory AgentTokenSummary.fromJson(
          String agentId, Map<String, dynamic> json) =>
      AgentTokenSummary(
        name: json['_name'] as String? ?? agentId,
        periods: json.entries
            .where((e) => e.key != '_name')
            .fold<Map<String, PeriodTokenUsage>>({}, (map, e) {
          map[e.key] = PeriodTokenUsage.fromJson(
              e.value as Map<String, dynamic>);
          return map;
        }),
      );
}

/// Idle breakdown returned alongside `GET /stats/timing` in the `idle` object.
///
/// The backend derives these from the gaps between agent runs over the first
/// requested period's window: [totalGapMs] is the whole gap, [waitingMs] is the
/// portion where the agent explicitly waited, and [idleMs] is the remainder.
class IdleBreakdown {
  final double idleMs;
  final double waitingMs;
  final double totalGapMs;

  const IdleBreakdown({
    this.idleMs = 0.0,
    this.waitingMs = 0.0,
    this.totalGapMs = 0.0,
  });

  factory IdleBreakdown.fromJson(Map<String, dynamic> json) => IdleBreakdown(
        idleMs: (json['idle_ms'] as num?)?.toDouble() ?? 0.0,
        waitingMs: (json['waiting_ms'] as num?)?.toDouble() ?? 0.0,
        totalGapMs: (json['total_gap_ms'] as num?)?.toDouble() ?? 0.0,
      );
}

/// Typed form of the `GET /stats/timing` response.
///
/// The endpoint returns `{"periods": {...}, "idle": {...}}`; keeping the two
/// parts together lets callers consume both without re-parsing raw maps.
class TimingSnapshot {
  final Map<String, TimingBreakdown> periods;
  final IdleBreakdown idle;

  const TimingSnapshot({
    this.periods = const {},
    this.idle = const IdleBreakdown(),
  });

  factory TimingSnapshot.fromJson(Map<String, dynamic> json) => TimingSnapshot(
        periods: (json['periods'] as Map<String, dynamic>?)?.map(
              (k, v) => MapEntry(
                k,
                TimingBreakdown.fromJson(v as Map<String, dynamic>),
              ),
            ) ??
            {},
        idle: json['idle'] is Map<String, dynamic>
            ? IdleBreakdown.fromJson(json['idle'] as Map<String, dynamic>)
            : const IdleBreakdown(),
      );
}

/// Per-agent row of `GET /stats/timing/by-agent`.
///
/// The backend mixes a special `_name` key into the same map as the period
/// rows, so [fromJson] strips it out of [periods] and exposes it as [name].
class AgentTimingSummary {
  final String name;
  final Map<String, TimingBreakdown> periods;

  AgentTimingSummary({required this.name, required this.periods});

  factory AgentTimingSummary.fromJson(
          String agentId, Map<String, dynamic> json) =>
      AgentTimingSummary(
        name: json['_name'] as String? ?? agentId,
        periods: json.entries
            .where((e) => e.key != '_name')
            .fold<Map<String, TimingBreakdown>>({}, (map, e) {
          map[e.key] = TimingBreakdown.fromJson(e.value as Map<String, dynamic>);
          return map;
        }),
      );
}

class TimingBreakdown {
  final double generatingMs;
  final double harnessMs;
  final double waitRequestedMs;
  final double totalMs;
  final int runs;

  TimingBreakdown({
    this.generatingMs = 0.0,
    this.harnessMs = 0.0,
    this.waitRequestedMs = 0.0,
    this.totalMs = 0.0,
    this.runs = 0,
  });

  factory TimingBreakdown.fromJson(Map<String, dynamic> json) =>
      TimingBreakdown(
        generatingMs: (json['generating_ms'] as num?)?.toDouble() ?? 0.0,
        harnessMs: (json['harness_ms'] as num?)?.toDouble() ?? 0.0,
        waitRequestedMs:
            (json['wait_requested_ms'] as num?)?.toDouble() ?? 0.0,
        totalMs: (json['total_ms'] as num?)?.toDouble() ?? 0.0,
        runs: json['runs'] as int? ?? 0,
      );

  /// Portion of [totalMs] that is genuine idle time — the "Idle" slice shown
  /// next to "Waiting" in the stats legend.
  ///
  /// The backend's `total_duration_ms` is the whole run's wall-clock time and
  /// already includes `wait_requested_ms` (`core/agent/runner.py` records all
  /// four from the same run). Subtracting only generating + harness therefore
  /// left the requested wait folded into this value, so the "Idle" duration
  /// double-counted the separately displayed "Waiting" duration while
  /// [idlePct] correctly excluded it. Match [idlePct]'s accounting and clamp
  /// at zero so an out-of-order/rounded row cannot show negative idle time.
  double get remainingMs {
    final idle = totalMs - generatingMs - harnessMs - waitRequestedMs;
    return idle > 0 ? idle : 0.0;
  }
  double get generatingPct =>
      totalMs > 0 ? (generatingMs / totalMs) * 100 : 0;
  double get harnessPct => totalMs > 0 ? (harnessMs / totalMs) * 100 : 0;
  double get waitPct =>
      totalMs > 0 ? (waitRequestedMs / totalMs) * 100 : 0;
  double get idlePct {
    final accounted = generatingMs + harnessMs + waitRequestedMs;
    return totalMs > 0
        ? ((totalMs - accounted) / totalMs).clamp(0, 1) * 100
        : 0;
  }

  String get generatingLabel => _fmtMs(generatingMs);
  String get harnessLabel => _fmtMs(harnessMs);
  String get waitLabel => _fmtMs(waitRequestedMs);
  String get idleLabel => _fmtMs(remainingMs);
  String get totalLabel => _fmtMs(totalMs);

  static String _fmtMs(double ms) {
    if (ms >= 60000) return '${(ms / 60000).toStringAsFixed(1)}m';
    if (ms >= 1000) return '${(ms / 1000).toStringAsFixed(1)}s';
    return '${ms.toStringAsFixed(0)}ms';
  }
}

/// Status returned by the provider endpoint tests.
///
/// The two backend routes share this shape but fill different subsets:
/// `POST /providers/{name}/test` (no model) returns
/// `{provider, available, latency_ms, error?, last_checked}`, while
/// `POST /providers/{name}/test-model/{model}` also returns `model` and
/// `output_tokens`. All fields are therefore optional except [provider].
class EndpointStatus {
  final String provider;
  final String? model;
  final bool available;
  final double? latencyMs;
  final int? outputTokens;
  final String? error;
  final String? lastChecked;

  EndpointStatus({
    required this.provider,
    this.model,
    this.available = false,
    this.latencyMs,
    this.outputTokens,
    this.error,
    this.lastChecked,
  });

  factory EndpointStatus.fromJson(Map<String, dynamic> json) => EndpointStatus(
        provider: json['provider'] as String? ?? '',
        // POST /providers/{name}/test echoes `model` straight from the request
        // payload (`model_name = payload.get("model")`); the router only checks
        // truthiness (`if model_name:`) and returns it unchanged in every model
        // branch — including the non-ValueError exception fallback. A truthy
        // non-string JSON scalar is therefore accepted and echoed, which a
        // strict `as String?` cast would throw a TypeError on and take down
        // provider-test result parsing. Coerce through toString() like the other
        // verbatim echoes (ProviderRecord.name, NoteRecord.title, ...); the
        // provider-level check omits `model`, and ?. preserves that as null.
        model: json['model']?.toString(),
        available: json['available'] as bool? ?? false,
        latencyMs: (json['latency_ms'] as num?)?.toDouble(),
        // The backend reflects `usage.output_tokens` verbatim from the
        // provider's configurable `response_usage_output_path` (see
        // `endpoint/manager.py:test_model`). The built-in HTTP provider coerces
        // it to int, but a custom provider's response path can yield any JSON
        // number (e.g. 1.0), which a strict `as int?` cast rejects with a
        // TypeError. Coerce through num like the other numeric fields above so
        // a fractional encoding cannot crash the provider-test result parsing.
        outputTokens: (json['output_tokens'] as num?)?.toInt(),
        error: json['error'] as String?,
        lastChecked: json['last_checked'] as String?,
      );
}

/// Simulated-clock configuration returned by `GET /time/config`.
///
/// The backend maps a real-world [realEpoch] onto an agent-facing [agentEpoch]
/// and advances agent time at [ratio] times real time. Defaults mirror the
/// backend's `TimeConfig` defaults so partial responses still parse safely.
class TimeConfig {
  final String realEpoch;
  final String agentEpoch;
  final double ratio;

  const TimeConfig({
    this.realEpoch = '1970-01-01T00:00:00+00:00',
    this.agentEpoch = '1970-01-01T00:00:00+00:00',
    this.ratio = 1.0,
  });

  factory TimeConfig.fromJson(Map<String, dynamic> json) => TimeConfig(
        realEpoch:
            json['real_epoch'] as String? ?? '1970-01-01T00:00:00+00:00',
        agentEpoch:
            json['agent_epoch'] as String? ?? '1970-01-01T00:00:00+00:00',
        ratio: (json['ratio'] as num?)?.toDouble() ?? 1.0,
      );

  /// Full body accepted by `PUT /time/config`.
  Map<String, dynamic> toJson() => {
        'real_epoch': realEpoch,
        'agent_epoch': agentEpoch,
        'ratio': ratio,
      };
}

/// Typed form of the `GET /agents/{agent_id}/context` response.
///
/// The backend returns the agent's last persisted context string alongside the
/// timestamp it was last updated. Providing this model gives callers a parsed
/// alternative to the raw map returned by `RuntimeService.getAgentContext()`,
/// matching the typed variants available for the stats and provider-test
/// endpoints.
class AgentContext {
  final String context;
  final String? lastUpdated;

  const AgentContext({
    this.context = '',
    this.lastUpdated,
  });

  factory AgentContext.fromJson(Map<String, dynamic> json) => AgentContext(
        context: json['context'] as String? ?? '',
        lastUpdated: json['last_updated'] as String?,
      );
}

/// Typed form of the `GET /settings/security` response.
///
/// The backend mixes a string-valued TTL with boolean capability flags and
/// nullable keyring identifiers in a single object. Parsing each field here
/// keeps callers from re-deriving its type from a raw map. The TTL arrives as
/// text (e.g. `"0.5"`, `"10"`) because the backend stores config values as
/// strings, but it is a numeric minutes value, so it is parsed to [double].
class SecuritySettings {
  final double accessTokenExpireMinutes;
  final bool databaseEncryptionEnabled;
  final bool databaseEncryptionAvailable;
  final bool keyringAvailable;
  final String? keyringServiceName;
  final String? keyringKeyName;

  const SecuritySettings({
    this.accessTokenExpireMinutes = 10,
    this.databaseEncryptionEnabled = false,
    this.databaseEncryptionAvailable = false,
    this.keyringAvailable = false,
    this.keyringServiceName,
    this.keyringKeyName,
  });

  factory SecuritySettings.fromJson(Map<String, dynamic> json) {
    final rawTtl = json['access_token_expire_minutes'];
    return SecuritySettings(
      accessTokenExpireMinutes: rawTtl is num
          ? rawTtl.toDouble()
          : double.tryParse(rawTtl as String? ?? '') ?? 10,
      databaseEncryptionEnabled:
          json['database_encryption_enabled'] as bool? ?? false,
      databaseEncryptionAvailable:
          json['database_encryption_available'] as bool? ?? false,
      keyringAvailable: json['keyring_available'] as bool? ?? false,
      keyringServiceName: json['keyring_service_name'] as String?,
      keyringKeyName: json['keyring_key_name'] as String?,
    );
  }

  /// Body for `PUT /settings/security`, whose payload is `dict[str, str]`.
  ///
  /// Both keys must be strings: the backend parses the TTL with `float()` and
  /// the encryption flag with `.lower() in ("true", "1", "yes")`. Sending a
  /// Dart bool directly would send a JSON boolean and fail on the backend.
  ///
  /// This emits both fields, which is safe for an intentional full round-trip.
  /// For a targeted write use [toPartialUpdateBody] instead: the backend
  /// treats the *presence* of `database_encryption_enabled` as a request to
  /// run `toggle_encryption`, so echoing an unchanged flag would trigger an
  /// unnecessary toggle (and a 409 while another change is in progress).
  Map<String, String> toUpdateBody() => {
        'access_token_expire_minutes': accessTokenExpireMinutes.toString(),
        'database_encryption_enabled': databaseEncryptionEnabled.toString(),
      };

  /// Body for a partial `PUT /settings/security` that emits only the supplied
  /// fields. The backend applies each present key and leaves the rest alone:
  /// `access_token_expire_minutes` is parsed with `float()` and range-checked,
  /// while the *presence* of `database_encryption_enabled` runs
  /// `toggle_encryption` (which also re-encrypts the companion log DB and
  /// holds an `encryption_in_progress` lock). Passing only the field being
  /// changed therefore avoids toggling database encryption on a TTL-only
  /// write. Both values are emitted as strings — a Dart bool would be sent as
  /// a JSON boolean and rejected by the backend's `.lower()` check.
  Map<String, String> toPartialUpdateBody({
    double? accessTokenExpireMinutes,
    bool? databaseEncryptionEnabled,
  }) =>
      <String, String>{
        if (accessTokenExpireMinutes != null)
          'access_token_expire_minutes': accessTokenExpireMinutes.toString(),
        if (databaseEncryptionEnabled != null)
          'database_encryption_enabled': databaseEncryptionEnabled.toString(),
      };
}

/// Acknowledgement returned by `PUT /settings/security`.
///
/// The backend replies `{"updated": true}` (or 400/409 on validation/in-flight
/// conflicts). Parsing it gives the settings write the same typed result as the
/// other write endpoints (`UserCreateResult`, `PasswordChangeResult`, …).
class SecuritySettingsUpdateResult {
  final bool updated;

  const SecuritySettingsUpdateResult({this.updated = false});

  factory SecuritySettingsUpdateResult.fromJson(Map<String, dynamic> json) =>
      SecuritySettingsUpdateResult(
        updated: json['updated'] as bool? ?? false,
      );
}

/// A single open app tab for an agent, as returned by
/// `GET /agents/{agent_id}/tabs`.
class TabRecord {
  final String tabId;
  final String appId;
  final String? tabLabel;
  final bool isPersistent;

  const TabRecord({
    required this.tabId,
    required this.appId,
    this.tabLabel,
    this.isPersistent = false,
  });

  factory TabRecord.fromJson(Map<String, dynamic> json) => TabRecord(
        tabId: json['tab_id'] as String? ?? '',
        appId: json['app_id'] as String? ?? '',
        // `/agents/{agent_id}/tabs` uses `tab_label`/`is_persistent`, while the
        // `open_tabs` rows embedded in `/agents/runtime` and
        // `/agents/{agent_id}/runtime` use the shorter `label`/`persistent`
        // spellings. Accept both so the same entity parses correctly from
        // every endpoint that returns it.
        tabLabel: (json['tab_label'] ?? json['label']) as String?,
        isPersistent:
            (json['is_persistent'] ?? json['persistent']) as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
        'tab_id': tabId,
        'app_id': appId,
        if (tabLabel != null) 'tab_label': tabLabel,
        'is_persistent': isPersistent,
      };
}

/// Informational payload returned by `GET /tabs`.
///
/// The backend does not return a tab list from this route — it returns a hint
/// telling callers to supply an `agent_id` and use `/agents/{agent_id}/tabs`.
/// [message] carries that hint. [TabsInfo.fromJson] gives the tab hint a
/// correctly parsed service method; together with [PublicHealthStatus] (the
/// public `/health` heartbeat), every backend endpoint now has a typed model.
class TabsInfo {
  final String message;

  const TabsInfo({this.message = ''});

  factory TabsInfo.fromJson(Map<String, dynamic> json) => TabsInfo(
        message: json['message'] as String? ?? '',
      );
}

/// Acknowledgement returned by `PATCH /tabs/{tab_id}/persist`.
class TabPersistenceResult {
  final String tabId;

  /// Null when the response omits `is_persistent`: a partial/hand-edited reply
  /// must not overwrite the caller's optimistic switch value with `false`.
  /// Coerced like other wire flags so a stringified `"true"`/`"1"` cannot throw
  /// a TypeError on the strict `as bool?` cast.
  final bool? isPersistent;

  const TabPersistenceResult({
    required this.tabId,
    this.isPersistent,
  });

  factory TabPersistenceResult.fromJson(Map<String, dynamic> json) =>
      TabPersistenceResult(
        tabId: json['tab_id'] as String? ?? '',
        isPersistent: json.containsKey('is_persistent')
            ? _coerceBool(json['is_persistent'])
            : null,
      );
}
