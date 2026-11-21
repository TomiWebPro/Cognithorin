import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Locks the *full* provider-configuration wire contract between the settings
/// UI and the backend (`api_service/routers/providers_router.py` serialises a
/// ProviderRecord via `vars(record)`, i.e. these exact snake_case keys).
///
/// The existing `models_test.dart` only exercises a handful of these fields;
/// a backend key rename (or a dropped `fromJson` mapping) would silently reset
/// streaming, auth, retry/timeout and response-path settings to defaults with
/// no failing assertion. These tests pin every field end-to-end.
void main() {
  /// A realistic backend payload for a custom provider (Anthropic-style),
  /// exercising every non-default branch of `ProviderRecord.fromJson`.
  Map<String, dynamic> fullServerPayload() => {
        'id': 12,
        'name': 'Anthropic',
        'api_key': 'sk-ant-secret',
        'base_url': 'https://api.anthropic.com/v1',
        'endpoint_path': '/v1/messages',
        'models': {'claude': 'Claude 3'},
        'active_models': {'claude': true, 'legacy': false},
        'headers_template': {
          'anthropic-version': '2023-06-01',
          'HTTP-Referer': 'https://example.com',
        },
        'auth_type': 'x-api-key',
        'auth_header_name': 'x-api-key',
        'body_template':
            '{"model": "\${model}", "messages": \${messages_json}, "system": "\${system_prompt}"}',
        'response_content_path': 'content.0.text',
        'response_usage_input_path': 'usage.input_tokens',
        'response_usage_output_path': 'usage.output_tokens',
        'response_usage_cost_path': 'usage.cost',
        'is_streaming': true,
        'is_active': true,
        'max_retries': 7,
        'timeout_seconds': 120,
        'max_concurrent': 11,
      };

  group('ProviderRecord full server-config JSON round-trip', () {
    test('fromJson maps every backend field, including non-default values',
        () {
      final p = ProviderRecord.fromJson(fullServerPayload());

      expect(p.id, 12);
      expect(p.name, 'Anthropic');
      expect(p.apiKey, 'sk-ant-secret');
      expect(p.baseUrl, 'https://api.anthropic.com/v1');
      expect(p.endpointPath, '/v1/messages');
      expect(p.models, {'claude': 'Claude 3'});
      expect(p.activeModels, {'claude': true, 'legacy': false});
      expect(p.headersTemplate, {
        'anthropic-version': '2023-06-01',
        'HTTP-Referer': 'https://example.com',
      });
      expect(p.authType, 'x-api-key');
      expect(p.authHeaderName, 'x-api-key');
      expect(p.bodyTemplate, contains('\${system_prompt}'));
      expect(p.responseContentPath, 'content.0.text');
      expect(p.responseUsageInputPath, 'usage.input_tokens');
      expect(p.responseUsageOutputPath, 'usage.output_tokens');
      expect(p.responseUsageCostPath, 'usage.cost');
      expect(p.isStreaming, isTrue);
      expect(p.isActive, isTrue);
      expect(p.maxRetries, 7);
      expect(p.timeoutSeconds, 120);
      expect(p.maxConcurrent, 11);
    });

    test('toJson emits the exact snake_case keys the backend consumes', () {
      final json = ProviderRecord.fromJson(fullServerPayload()).toJson();

      // Every key the backend router reads on create/update must be present.
      expect(json.keys, containsAll(<String>[
        'name',
        'api_key',
        'base_url',
        'endpoint_path',
        'models',
        'active_models',
        'headers_template',
        'auth_type',
        'auth_header_name',
        'body_template',
        'response_content_path',
        'response_usage_input_path',
        'response_usage_output_path',
        'response_usage_cost_path',
        'is_streaming',
        'is_active',
        'max_retries',
        'timeout_seconds',
        'max_concurrent',
      ]));
      expect(json['id'], 12);
      expect(json['api_key'], 'sk-ant-secret');
      expect(json['auth_type'], 'x-api-key');
      expect(json['auth_header_name'], 'x-api-key');
      expect(json['is_streaming'], isTrue);
      expect(json['max_retries'], 7);
      expect(json['timeout_seconds'], 120);
      expect(json['max_concurrent'], 11);
    });

    test('survives a real JSON encode/decode cycle losslessly', () {
      final original = ProviderRecord.fromJson(fullServerPayload());

      // Simulate the actual wire hop: the client serialises its save body and
      // the backend echoes snake_case JSON back to fromJson.
      final decoded = jsonDecode(jsonEncode(original.toJson()))
          as Map<String, dynamic>;
      final restored = ProviderRecord.fromJson(decoded);

      expect(restored.id, original.id);
      expect(restored.name, original.name);
      expect(restored.apiKey, original.apiKey);
      expect(restored.baseUrl, original.baseUrl);
      expect(restored.endpointPath, original.endpointPath);
      expect(restored.models, original.models);
      expect(restored.activeModels, original.activeModels);
      expect(restored.headersTemplate, original.headersTemplate);
      expect(restored.authType, original.authType);
      expect(restored.authHeaderName, original.authHeaderName);
      expect(restored.bodyTemplate, original.bodyTemplate);
      expect(restored.responseContentPath, original.responseContentPath);
      expect(restored.responseUsageInputPath, original.responseUsageInputPath);
      expect(restored.responseUsageOutputPath, original.responseUsageOutputPath);
      expect(restored.responseUsageCostPath, original.responseUsageCostPath);
      expect(restored.isStreaming, original.isStreaming);
      expect(restored.isActive, original.isActive);
      expect(restored.maxRetries, original.maxRetries);
      expect(restored.timeoutSeconds, original.timeoutSeconds);
      expect(restored.maxConcurrent, original.maxConcurrent);
    });

    test('a redacted api_key echo parses as no key and is omitted on save', () {
      // The backend redacts live secrets to this literal on every response.
      // The client must parse it as "no key supplied" (never mistake it for
      // a real key), and toJson must omit the optional keys when null so a
      // PUT built from a GET keeps the stored key.
      final payload = fullServerPayload()
        ..['api_key'] = '***redacted***'
        ..remove('auth_header_name')
        ..remove('response_usage_cost_path');

      final p = ProviderRecord.fromJson(payload);
      expect(p.apiKey, isNull);
      expect(p.authHeaderName, isNull);
      expect(p.responseUsageCostPath, isNull);

      final json = p.toJson();
      expect(json.containsKey('api_key'), isFalse);
      expect(json.containsKey('auth_header_name'), isFalse);
      expect(json.containsKey('response_usage_cost_path'), isFalse);
    });
  });
}
