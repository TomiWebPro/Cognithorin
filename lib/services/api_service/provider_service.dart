import 'api_client.dart';
import 'models.dart';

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
    final data = await _client.get('/providers/$name');
    return ProviderRecord.fromJson(data);
  }

  Future<ProviderRecord> createProvider(ProviderRecord record) async {
    final data = await _client.post('/providers', body: record.toJson());
    return ProviderRecord.fromJson(data);
  }

  Future<ProviderRecord> updateProvider(
      String name, ProviderRecord record) async {
    final data =
        await _client.put('/providers/$name', body: record.toJson());
    return ProviderRecord.fromJson(data);
  }

  /// `DELETE /providers/{name}` → `{"deleted": true}`.
  Future<DeleteResult> deleteProvider(String name) async =>
      DeleteResult.fromJson(await _client.delete('/providers/$name'));

  /// `POST /providers/{name}/test`.
  ///
  /// Without [model], the backend runs a provider-level status check and
  /// returns `{provider, available, latency_ms, error, last_checked}`. Supplying
  /// a model makes the backend test that specific model instead, returning the
  /// same shape plus `model` and `output_tokens` (the same fields
  /// [EndpointStatus.fromJson] already parses).
  Future<Map<String, dynamic>> testProvider(
    String name, {
    String? model,
  }) async {
    final body = <String, dynamic>{};
    if (model != null) body['model'] = model;
    return _client.post('/providers/$name/test', body: body);
  }

  Future<Map<String, dynamic>> testModel(String provider, String model) async {
    return _client.post('/providers/$provider/test-model/$model');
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
  /// `output_tokens`, `error` and `last_checked`; [EndpointStatus.fromJson]
  /// parses the full shape. [testModel] remains available for raw-map callers.
  Future<EndpointStatus> testModelStatus(String provider, String model) async =>
      EndpointStatus.fromJson(await testModel(provider, model));
}
