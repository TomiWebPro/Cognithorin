import 'api_client.dart';
import 'models.dart';

/// Simulated-clock configuration service.
///
/// Both routes are authenticated and therefore travel through the encrypted
/// [ApiClient] tier. `GET /time/config` returns the current epoch mapping and
/// ratio; `PUT /time/config` updates any subset of those fields (the backend
/// requires at least one) and returns the full updated config.
class TimeService {
  final ApiClient _client;

  TimeService(this._client);

  /// `GET /time/config` → `{real_epoch, agent_epoch, ratio}`.
  Future<TimeConfig> getConfig() async {
    final data = await _client.get('/time/config');
    return TimeConfig.fromJson(data);
  }

  /// `PUT /time/config` with the supplied subset of fields.
  ///
  /// Only non-null values are sent. The backend rejects a completely empty
  /// payload with 422 ("At least one field required"), so callers must pass at
  /// least one of [realEpoch], [agentEpoch] or [ratio]. The response is parsed
  /// as the full updated [TimeConfig].
  Future<TimeConfig> updateConfig({
    String? realEpoch,
    String? agentEpoch,
    double? ratio,
  }) async {
    final body = <String, dynamic>{};
    if (realEpoch != null) body['real_epoch'] = realEpoch;
    if (agentEpoch != null) body['agent_epoch'] = agentEpoch;
    if (ratio != null) body['ratio'] = ratio;
    final data = await _client.put('/time/config', body: body);
    return TimeConfig.fromJson(data);
  }

  /// Convenience wrapper for a full config replacement.
  Future<TimeConfig> setConfig(TimeConfig config) => updateConfig(
        realEpoch: config.realEpoch,
        agentEpoch: config.agentEpoch,
        ratio: config.ratio,
      );
}
