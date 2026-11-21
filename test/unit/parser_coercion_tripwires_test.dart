import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tripwires for the parser-coercion work the `fe-api` dept has merged into
/// `build/frontend` (commits `38afbac`, `910466c`, `921f96c`, `a0c4f59`,
/// `0e9bcf3`, `0872d14`): scalar echoes of string/bool/int fields and
/// fractional-or-string numerics are coerced there instead of rejected.
///
/// This branch (`build/fe-test`) still builds against the *strict* parsers, so
/// these tests lock what the app actually does today: a `TypeError` for a
/// wrongly-typed field, or a silently-wrong flag. They are deliberately
/// tripwires, not endorsement of the behaviour. When the `fe-api` coercion
/// changes land on this branch, flip each expectation to the coerced value in
/// the same commit that merges the code (the way the existing
/// `service_response_edges_test.dart` tripwires are written).
void main() {
  group('ProviderRecord strict-cast tripwires (fe-api coercion pending)', () {
    test('a non-string name throws on the required as String cast', () {
      expect(
        () => ProviderRecord.fromJson({
          'name': 123,
          'base_url': 'http://x',
        }),
        throwsA(isA<TypeError>()),
      );
    });

    test('a numeric headers_template value throws on the as String cast', () {
      expect(
        () => ProviderRecord.fromJson({
          'name': 'p',
          'headers_template': {'X-Retry': 3},
        }),
        throwsA(isA<TypeError>()),
      );
    });

    test('a numeric models value throws on the as String cast', () {
      expect(
        () => ProviderRecord.fromJson({
          'name': 'p',
          'models': {'gpt-4o': 1},
        }),
        throwsA(isA<TypeError>()),
      );
    });

    /// Unlike the casts above, `active_models` uses `v == true`, so a scalar
    /// truthy echo does not throw — it is silently read as *inactive*. This is
    /// the exact bug `fe-api` commit `921f96c` fixes; lock the wrong result so
    /// the coercion change is forced to update this expectation.
    test('a scalar truthy active_models echo is silently read as inactive', () {
      final numeric = ProviderRecord.fromJson({
        'name': 'p',
        'active_models': {'gpt-4o': 1},
      });
      final textual = ProviderRecord.fromJson({
        'name': 'p',
        'active_models': {'gpt-4o': 'true'},
      });

      expect(numeric.activeModels['gpt-4o'], isFalse);
      expect(textual.activeModels['gpt-4o'], isFalse);
    });

    test('numeric is_streaming / is_active flags throw on the as bool? cast',
        () {
      expect(
        () => ProviderRecord.fromJson({'name': 'p', 'is_streaming': 1}),
        throwsA(isA<TypeError>()),
      );
      expect(
        () => ProviderRecord.fromJson({'name': 'p', 'is_active': 1}),
        throwsA(isA<TypeError>()),
      );
    });

    test('fractional numeric fields throw on the strict as int? cast', () {
      for (final key in ['max_retries', 'timeout_seconds', 'max_concurrent']) {
        expect(
          () => ProviderRecord.fromJson({'name': 'p', key: 3.0}),
          throwsA(isA<TypeError>()),
          reason: '$key should reject a SQLite REAL encoding today',
        );
      }
    });

    test('numeric-string numeric fields throw on the strict as int? cast', () {
      expect(
        () => ProviderRecord.fromJson({'name': 'p', 'timeout_seconds': '60'}),
        throwsA(isA<TypeError>()),
      );
    });
  });

  group('AppRecord / AppParameter strict-cast tripwires (fe-api coercion '
      'pending)', () {
    test('a fractional timeout_seconds throws on the strict as int? cast', () {
      expect(
        () => AppRecord.fromJson({'app_id': 'clock', 'timeout_seconds': 30.0}),
        throwsA(isA<TypeError>()),
      );
    });

    test('a numeric-string timeout_seconds throws on the strict as int? cast',
        () {
      expect(
        () => AppRecord.fromJson({'app_id': 'clock', 'timeout_seconds': '30'}),
        throwsA(isA<TypeError>()),
      );
    });

    test('a scalar required flag throws on the strict as bool? cast', () {
      expect(
        () => AppParameter.fromJson({'name': 'op', 'required': 1}),
        throwsA(isA<TypeError>()),
      );
    });

    test('a numeric manifest default throws on the strict as String? cast', () {
      expect(
        () => AppParameter.fromJson({'name': 'poll', 'default': 20}),
        throwsA(isA<TypeError>()),
      );
    });

    test('a numeric enum entry throws on the strict as String cast', () {
      expect(
        () => AppParameter.fromJson({'name': 'op', 'enum': [1, 2]}),
        throwsA(isA<TypeError>()),
      );
    });
  });

  /// The first tripwire batch locked the *numeric* provider echoes (`name`,
  /// `models`, `headers_template` values, bool flags, numeric fields). Commit
  /// `910466c` (fe-api) also coerces every other string-valued provider field
  /// through `_coerceString`/`?.toString()`, but this branch still uses a
  /// strict `as String?` cast for each one. Lock that strictness here so the
  /// coercion merge has to update these expectations instead of silently
  /// changing what a malformed provider row does.
  group('ProviderRecord scalar-string echoes (fe-api _coerceString pending)',
      () {
    test('scalar URL / path / template fields throw on the as String? cast',
        () {
      // `_coerceString(value, fallback)` in fe-api turns each of these into
      // `value.toString()` (e.g. 3 -> '3'); today the strict cast throws.
      for (final key in [
        'base_url',
        'endpoint_path',
        'auth_type',
        'body_template',
        'response_content_path',
        'response_usage_input_path',
        'response_usage_output_path',
      ]) {
        expect(
          () => ProviderRecord.fromJson({'name': 'p', key: 3}),
          throwsA(isA<TypeError>()),
          reason: '$key should reject a JSON number today',
        );
      }
    });

    test('a scalar nullable string field throws on the as String? cast', () {
      // These two have no `?? fallback`, so fe-api keeps them nullable via
      // `?.toString()`; the strict cast on this branch still throws.
      for (final key in ['auth_header_name', 'response_usage_cost_path']) {
        expect(
          () => ProviderRecord.fromJson({'name': 'p', key: 3}),
          throwsA(isA<TypeError>()),
          reason: '$key should reject a JSON number today',
        );
      }
    });
  });

  /// fe-api's `_coerceStringMap` decodes a JSON-encoded object for the three
  /// map-valued provider fields, mirroring the backend's own row converters
  /// (`_j`/`_jd`/`_jb` in `endpoint/database.py`). The strict `as Map` cast on
  /// this branch rejects such a scalar echo with a TypeError. Lock the three
  /// fields separately so a partial coercion merge is caught.
  group('ProviderRecord stringified-map echoes (fe-api _coerceStringMap '
      'pending)', () {
    test('a JSON-encoded models string throws on the strict as Map cast', () {
      expect(
        () => ProviderRecord.fromJson({
          'name': 'p',
          'models': '{"gpt-4o":"GPT 4o"}',
        }),
        throwsA(isA<TypeError>()),
      );
    });

    test('a JSON-encoded headers_template string throws on the strict as Map '
        'cast', () {
      expect(
        () => ProviderRecord.fromJson({
          'name': 'p',
          'headers_template': '{"X-Tenant":"acme"}',
        }),
        throwsA(isA<TypeError>()),
      );
    });

    test('a JSON-encoded active_models string throws on the strict as Map cast',
        () {
      expect(
        () => ProviderRecord.fromJson({
          'name': 'p',
          'active_models': '{"gpt-4o":true}',
        }),
        throwsA(isA<TypeError>()),
      );
    });
  });

  /// Commit `0872d14` (fe-api) coerces the remaining AppParameter string
  /// fields and accepts a scalar `enum` as a one-element list via
  /// `_coerceStringList`. This branch casts all four strictly, so lock the
  /// TypeError until that merge lands and these expectations are flipped to
  /// the coerced values ('3' / ['send']).
  group('AppParameter scalar echoes (fe-api coercion pending)', () {
    test('scalar name / type / description throw on the as String? cast', () {
      for (final key in ['name', 'type', 'description']) {
        expect(
          () => AppParameter.fromJson({key: 3}),
          throwsA(isA<TypeError>()),
          reason: '$key should reject a JSON number today',
        );
      }
    });

    test('a scalar enum (not a list) throws on the as List<dynamic>? cast', () {
      expect(
        () => AppParameter.fromJson({'name': 'op', 'enum': 'send'}),
        throwsA(isA<TypeError>()),
      );
    });
  });
}
