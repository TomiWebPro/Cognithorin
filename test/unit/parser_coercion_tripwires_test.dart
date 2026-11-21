import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Coercion contracts for the parser-coercion work the `fe-api` dept merged
/// (commits `38afbac`, `910466c`, `921f96c`, `a0c4f59`, `0e9bcf3`,
/// `0872d14`): scalar echoes of string/bool/int fields and fractional-or-string
/// numerics are coerced instead of rejected.
///
/// These tests lock the merged behaviour: every wrongly-typed field below is
/// coerced to the documented value instead of throwing a `TypeError`.
void main() {
  group('ProviderRecord coerced casts', () {
    test('a non-string name is stringified', () {
      final record = ProviderRecord.fromJson({
        'name': 123,
        'base_url': 'http://x',
      });
      expect(record.name, '123');
    });

    test('a numeric headers_template value is stringified', () {
      final record = ProviderRecord.fromJson({
        'name': 'p',
        'headers_template': {'X-Retry': 3},
      });
      expect(record.headersTemplate, {'X-Retry': '3'});
    });

    test('a numeric models value is stringified', () {
      final record = ProviderRecord.fromJson({
        'name': 'p',
        'models': {'gpt-4o': 1},
      });
      expect(record.models, {'gpt-4o': '1'});
    });

    /// Unlike the casts above, `active_models` used to use `v == true`, so a
    /// scalar truthy echo was silently read as *inactive*. The coercion fix
    /// (`921f96c`) routes values through `_coerceBool`, so truthy scalars
    /// now read as active.
    test('a scalar truthy active_models echo is read as active', () {
      final numeric = ProviderRecord.fromJson({
        'name': 'p',
        'active_models': {'gpt-4o': 1},
      });
      final textual = ProviderRecord.fromJson({
        'name': 'p',
        'active_models': {'gpt-4o': 'true'},
      });

      expect(numeric.activeModels['gpt-4o'], isTrue);
      expect(textual.activeModels['gpt-4o'], isTrue);
    });

    test('numeric is_streaming / is_active flags are coerced to bool', () {
      expect(
        ProviderRecord.fromJson({'name': 'p', 'is_streaming': 1}).isStreaming,
        isTrue,
      );
      expect(
        ProviderRecord.fromJson({'name': 'p', 'is_active': 1}).isActive,
        isTrue,
      );
    });

    test('fractional numeric fields are truncated to int', () {
      for (final key in ['max_retries', 'timeout_seconds', 'max_concurrent']) {
        final record = ProviderRecord.fromJson({'name': 'p', key: 3.0});
        final value = switch (key) {
          'max_retries' => record.maxRetries,
          'timeout_seconds' => record.timeoutSeconds,
          _ => record.maxConcurrent,
        };
        expect(value, 3, reason: '$key should truncate a SQLite REAL encoding');
      }
    });

    test('numeric-string numeric fields are parsed to int', () {
      expect(
        ProviderRecord.fromJson({'name': 'p', 'timeout_seconds': '60'})
            .timeoutSeconds,
        60,
      );
    });
  });

  group('AppRecord / AppParameter coerced casts', () {
    test('a fractional timeout_seconds is truncated to int', () {
      expect(
        AppRecord.fromJson({'app_id': 'clock', 'timeout_seconds': 30.0})
            .timeoutSeconds,
        30,
      );
    });

    test('a numeric-string timeout_seconds is parsed to int', () {
      expect(
        AppRecord.fromJson({'app_id': 'clock', 'timeout_seconds': '30'})
            .timeoutSeconds,
        30,
      );
    });

    test('a scalar required flag is coerced to bool', () {
      expect(
        AppParameter.fromJson({'name': 'op', 'required': 1}).required,
        isTrue,
      );
    });

    test('a numeric manifest default is kept verbatim', () {
      expect(
        AppParameter.fromJson({'name': 'poll', 'default': 20}).defaultValue,
        20,
      );
    });

    test('numeric enum entries are stringified', () {
      expect(
        AppParameter.fromJson({'name': 'op', 'enum': [1, 2]}).enumValues,
        ['1', '2'],
      );
    });
  });

  /// The first tripwire batch locked the *numeric* provider echoes (`name`,
  /// `models`, `headers_template` values, bool flags, numeric fields). Commit
  /// `910466c` (fe-api) also coerces every other string-valued provider field
  /// through `_coerceString`/`?.toString()`: each scalar below stringifies
  /// instead of throwing.
  group('ProviderRecord scalar-string echoes (coerced)', () {
    test('scalar URL / path / template fields are stringified', () {
      for (final key in [
        'base_url',
        'endpoint_path',
        'auth_type',
        'body_template',
        'response_content_path',
        'response_usage_input_path',
        'response_usage_output_path',
      ]) {
        final record = ProviderRecord.fromJson({'name': 'p', key: 3});
        final value = record.toJson()[key];
        expect(value, '3', reason: '$key should stringify a JSON number');
      }
    });

    test('a scalar nullable string field is stringified', () {
      // These two have no `?? fallback`, so fe-api keeps them nullable via
      // `?.toString()`; a scalar still stringifies instead of throwing.
      for (final key in ['auth_header_name', 'response_usage_cost_path']) {
        final record = ProviderRecord.fromJson({'name': 'p', key: 3});
        final value = record.toJson()[key];
        expect(value, '3', reason: '$key should stringify a JSON number');
      }
    });
  });

  /// fe-api's `_coerceStringMap` decodes a JSON-encoded object for the three
  /// map-valued provider fields, mirroring the backend's own row converters
  /// (`_j`/`_jd`/`_jb` in `endpoint/database.py`). A stringified map is
  /// decoded the same way the backend decodes it instead of throwing.
  group('ProviderRecord stringified-map echoes (decoded)', () {
    test('a JSON-encoded models string is decoded to a map', () {
      final record = ProviderRecord.fromJson({
        'name': 'p',
        'models': '{"gpt-4o":"GPT 4o"}',
      });
      expect(record.models, {'gpt-4o': 'GPT 4o'});
    });

    test('a JSON-encoded headers_template string is decoded to a map', () {
      final record = ProviderRecord.fromJson({
        'name': 'p',
        'headers_template': '{"X-Tenant":"acme"}',
      });
      expect(record.headersTemplate, {'X-Tenant': 'acme'});
    });

    test('a JSON-encoded active_models string is decoded to a map', () {
      final record = ProviderRecord.fromJson({
        'name': 'p',
        'active_models': '{"gpt-4o":true}',
      });
      expect(record.activeModels, {'gpt-4o': true});
    });
  });

  /// Commit `0872d14` (fe-api) coerces the remaining AppParameter string
  /// fields and accepts a scalar `enum` as a one-element list via
  /// `_coerceStringList`: scalars stringify and a scalar enum becomes a
  /// single-element list.
  group('AppParameter scalar echoes (coerced)', () {
    test('scalar name / type / description are stringified', () {
      for (final key in ['name', 'type', 'description']) {
        final param = AppParameter.fromJson({key: 3});
        final value = switch (key) {
          'name' => param.name,
          'type' => param.type,
          _ => param.description,
        };
        expect(value, '3', reason: '$key should stringify a JSON number');
      }
    });

    test('a scalar enum becomes a single-element list', () {
      expect(
        AppParameter.fromJson({'name': 'op', 'enum': 'send'}).enumValues,
        ['send'],
      );
    });
  });
}
