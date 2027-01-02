import 'api_client.dart';
import 'catalog.dart';
import 'models.dart';

/// Percent-encode a value that occupies a single path segment.
///
/// The backend accepts any non-empty string as a provider `name` (its create
/// route only checks truthiness — `providers_router.create_provider`), so names
/// may legitimately contain spaces, `?`, `#`, `%` or non-ASCII characters.
/// Interpolating such a name raw into `'/providers/$name'` lets [Uri.parse]
/// treat `?`/`#` as URL delimiters, truncating the path (e.g. `a?b` becomes
/// path `/providers/a` plus query `b`, and `a#b` becomes `/providers/a`), so the
/// backend looks up the wrong provider and returns 404. Encoding the segment
/// keeps the exact name in the path so the `{name}` route parameter matches.
///
/// A `/` is encoded to `%2F`, which the ASGI server decodes back to `/` before
/// routing, so a name containing `/` still cannot match the single-segment
/// `{name}` route — that is a backend routing limitation, not a client one.
String _pathSegment(String value) => Uri.encodeComponent(value);

class ProviderService {
  final ApiClient _client;

  ProviderService(this._client);

  Future<List<ProviderRecord>> getProviders() async {
    final list = await _client.getList('/providers');
    return list
        .map((e) => ProviderRecord.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<ProviderRecord> getProvider(String name) async {
    final data = await _client.get('/providers/${_pathSegment(name)}');
    return ProviderRecord.fromJson(data);
  }

  Future<ProviderRecord> createProvider(ProviderRecord record) async {
    final data = await _client.post('/providers', body: record.toJson());
    return ProviderRecord.fromJson(data);
  }

  Future<ProviderRecord> updateProvider(
      String name, ProviderRecord record) async {
    final data = await _client.put('/providers/${_pathSegment(name)}',
        body: record.toJson());
    return ProviderRecord.fromJson(data);
  }

  /// `DELETE /providers/{name}` → `{"deleted": true}`.
  Future<DeleteResult> deleteProvider(String name) async =>
      DeleteResult.fromJson(
          await _client.delete('/providers/${_pathSegment(name)}'));

  /// `GET /providers/{name}/catalog`: what the provider offers right now.
  Future<ModelCatalog> getCatalog(String name) async => ModelCatalog.fromJson(
      await _client.get('/providers/${_pathSegment(name)}/catalog'));

  /// `POST /providers/{name}/models`: adds and removes single models. All the
  /// others, the key and the address stay as they are.
  Future<ProviderRecord> changeModels(
    String name, {
    List<String> add = const [],
    List<String> remove = const [],
  }) async =>
      ProviderRecord.fromJson(await _client.post(
        '/providers/${_pathSegment(name)}/models',
        body: {'add': add, 'remove': remove},
      ));

  /// `GET /local-services`: programs for models, pictures and voices that run
  /// on the same computer as the backend.
  Future<List<LocalService>> getLocalServices() async => [
        for (final e in await _client.getList('/local-services'))
          if (e is Map<String, dynamic> && e['id'] is String && e['label'] is String)
            LocalService.fromJson(e),
      ];

  /// `POST /local-services/{id}/connect`: makes one of them a provider, or adds
  /// the models it has got since.
  Future<ProviderRecord> connectLocalService(String id) async =>
      ProviderRecord.fromJson(
          await _client.post('/local-services/${_pathSegment(id)}/connect'));

  /// `GET /plans`: the subscriptions agents can answer on.
  Future<Plans> getPlans() async => Plans.fromJson(await _client.get('/plans'));

  /// `POST /plans/chatgpt/sign-in`: opens OpenAI's page on the computer the
  /// backend runs on. Where that has no browser, `opened` is false.
  Future<({String url, bool opened})> signInToChatGpt({
    bool otherAccount = false,
  }) async {
    final page = await _client.post('/plans/chatgpt/sign-in',
        body: {'other_account': otherAccount});
    return (url: '${page['url']}', opened: page['opened'] == true);
  }

  /// `POST /plans/chatgpt/sign-out`.
  Future<void> signOutOfChatGpt() => _client.post('/plans/chatgpt/sign-out');

  /// `POST /plans/claude-code/connect`: lets agents answer through Claude Code.
  Future<ProviderRecord> connectClaudeCode() async => ProviderRecord.fromJson(
      await _client.post('/plans/claude-code/connect'));

  /// `POST /providers/{name}/test`.
  ///
  /// Without [model], the backend runs a provider-level status check and
  /// returns `{provider, available, latency_ms, error, last_checked}` (`error`
  /// is always present, though it may be null). Supplying a model tests that
  /// specific model instead and returns `{provider, model, available,
  /// latency_ms, output_tokens, last_checked}`: `output_tokens` is added but
  /// `error` is NOT part of the success shape — the backend only adds `error`
  /// when the check fails (`endpoint/manager.py:test_model`).
  /// [EndpointStatus.fromJson] parses both variants.
  Future<Map<String, dynamic>> testProvider(
    String name, {
    String? model,
  }) async {
    final body = <String, dynamic>{};
    if (model != null) body['model'] = model;
    return _client.post('/providers/${_pathSegment(name)}/test', body: body);
  }

  /// `POST /providers/{name}/test-model/{model}`.
  ///
  /// FastAPI's `{model}` path parameter matches a single URL segment, so a
  /// model id containing `/` cannot reach this route: the shipped OpenRouter
  /// defaults use ids like `openai/gpt-4o-mini` and
  /// `anthropic/claude-3.5-sonnet`, and even a percent-encoded `%2F` is decoded
  /// back to `/` by the ASGI server before routing, yielding a 404. The same
  /// problem applies to `?` and `#` — [Uri.parse] reads them as the start of the
  /// query and fragment, silently truncating the path to the characters before
  /// them (e.g. `model#1` becomes `/test-model/model`), so the backend tests a
  /// *different* model (or 404s) while the caller sees a plausible-looking
  /// result. A stray `%` is an invalid escape for the same reason. For any id
  /// containing `/`, `\`, `?`, `#` or `%`, route through the equivalent
  /// body-based `POST /providers/{name}/test` endpoint instead — the backend
  /// calls the same `endpoint_mgr.test_model` there and returns the same
  /// `{provider, model, ...result}` shape, so the raw map (and
  /// [testModelStatus]) are identical while every model id works. Only ids that
  /// are safe as a single path segment use the path route.
  ///
  /// An empty [model] is rejected: the backend's body-based test route treats a
  /// falsy `model` as "no model" and runs a **provider-level** status check
  /// instead (`if model_name:`), which returns a different shape (no `model` /
  /// `output_tokens`) and would silently misreport a provider check as a model
  /// test. The path route cannot match an empty segment either, so no backend
  /// endpoint can test an empty id — fail loudly rather than send a payload the
  /// backend interprets as a different operation.
  Future<Map<String, dynamic>> testModel(String provider, String model) async {
    if (model.isEmpty) {
      throw ArgumentError.value(model, 'model', 'model id must not be empty');
    }
    // These characters either break path-segment routing (`/`, `\`) or are
    // consumed as URL delimiters by Uri.parse (`?`, `#`) / invalid escapes
    // (`%`), truncating or corrupting the id before it reaches the backend.
    // Send them via the body-based test route, which forwards the id verbatim.
    if (model.contains(RegExp(r'[/\\?#%]'))) {
      return testProvider(provider, model: model);
    }
    return _client.post(
      '/providers/${_pathSegment(provider)}/test-model/${_pathSegment(model)}',
    );
  }

  /// Typed variant of [testProvider]: parses the status payload into an
  /// [EndpointStatus].
  ///
  /// [testProvider] stays raw for UI callers that read individual keys. This
  /// method gives the provider-level test a correctly parsed model too; the
  /// backend omits `model`/`output_tokens` on that route, which
  /// [EndpointStatus.fromJson] leaves null.
  Future<EndpointStatus> testProviderStatus(
    String name, {
    String? model,
  }) async =>
      EndpointStatus.fromJson(await testProvider(name, model: model));

  /// Typed variant of [testModel]: parses the model-test payload into an
  /// [EndpointStatus].
  ///
  /// The backend returns `provider`, `model`, `available`, `latency_ms`,
  /// `output_tokens` and `last_checked`; `error` is present only when the check
  /// fails. [EndpointStatus.fromJson] parses the full shape. [testModel]
  /// remains available for raw-map callers.
  Future<EndpointStatus> testModelStatus(String provider, String model) async =>
      EndpointStatus.fromJson(await testModel(provider, model));
}
