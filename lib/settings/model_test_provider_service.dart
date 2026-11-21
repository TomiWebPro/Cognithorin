import '../services/api_service/api_client.dart';
import '../services/api_service/provider_service.dart';

/// Drop-in [ProviderService] whose per-model probe reaches the backend's
/// body-based test route instead of the path-based one.
///
/// `POST /providers/{name}/test-model/{model}` matches `{model}` as a *single*
/// path segment, but the backend's own seeded models use composite names with
/// a slash (`openai/gpt-4o-mini`, `anthropic/claude-3.5-sonnet`, …). Sending
/// `test-model/openai/gpt-4o-mini` adds an extra segment and 404s, so the Test
/// button on every default model failed with a raw "404 Not Found" error.
/// Percent-encoding the slash does not help either: the ASGI server decodes
/// `%2F` before Starlette matches routes, producing the same extra segment.
///
/// `POST /providers/{name}/test` accepts the model in the JSON body
/// (`payload.get("model")`) and calls the very same `endpoint_mgr.test_model`,
/// returning the same result shape (and applying the same routing-flag side
/// effects the callers already snapshot/restore). Encode the provider segment
/// so unusual provider names cannot break the path either.
class ModelTestProviderService extends ProviderService {
  final ApiClient _apiClient;

  ModelTestProviderService(super.client) : _apiClient = client;

  @override
  Future<Map<String, dynamic>> testModel(String provider, String model) {
    return _apiClient.post(
      '/providers/${Uri.encodeComponent(provider)}/test',
      body: <String, dynamic>{'model': model},
    );
  }
}
