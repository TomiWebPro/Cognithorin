import 'dart:convert';

import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Strict-cast tripwires for the two onboarding DTOs that live in
/// `backend_service.dart` rather than `api_service/models.dart`. The sibling
/// `parser_coercion_tripwires_test.dart` already locks this behaviour for the
/// `models.dart` records, but `OnboardingPasskey` and `BackendInfo` had no
/// wrong-typed-field case at all.
///
/// This branch (`build/fe-test`) still builds against the strict `as T?` casts:
/// a wrongly-typed scalar throws a [TypeError]. `OnboardingPasskey.decode`
/// swallows it into `null`, while `BackendInfo.fromJson` lets it escape into
/// `tryConnect`'s catch path. If the `fe-api` coercion work lands here, flip
/// these expectations in the same commit that merges the code.
void main() {
  String encode(Map<String, dynamic> json) =>
      base64.encode(utf8.encode(jsonEncode(json)));

  group('OnboardingPasskey strict-cast tripwires', () {
    test('decode returns null when port is a numeric string', () {
      expect(
        OnboardingPasskey.decode(encode({
          'host': '10.0.0.5',
          'port': '4464',
          'username': 'admin',
          'password': 'pw',
        })),
        isNull,
      );
    });

    test('decode returns null when port is a fractional number', () {
      expect(
        OnboardingPasskey.decode(encode({'host': 'h', 'port': 4464.0})),
        isNull,
      );
    });

    test('decode returns null when encryption_available is not a bool', () {
      expect(
        OnboardingPasskey.decode(encode({
          'host': 'h',
          'encryption_available': 'false',
        })),
        isNull,
      );
      expect(
        OnboardingPasskey.decode(encode({
          'host': 'h',
          'encryption_available': 1,
        })),
        isNull,
      );
    });

    test('decode returns null when a string field is a scalar echo', () {
      for (final key in ['host', 'username', 'password']) {
        final json = <String, dynamic>{
          'host': 'h',
          'username': 'admin',
          'password': 'pw',
        };
        json[key] = 123;

        expect(
          OnboardingPasskey.decode(encode(json)),
          isNull,
          reason: '$key should reject a scalar echo today',
        );
      }
    });

    test('fromJson itself throws on a wrong-typed field (decode only '
        'swallows it)', () {
      expect(
        () => OnboardingPasskey.fromJson({'host': 'h', 'port': '4464'}),
        throwsA(isA<TypeError>()),
      );
      expect(
        () => OnboardingPasskey.fromJson({
          'host': 'h',
          'encryption_available': 1,
        }),
        throwsA(isA<TypeError>()),
      );
    });
  });

  group('BackendInfo strict-cast tripwires', () {
    test('fromJson throws when any string field is a scalar echo', () {
      for (final key in ['message', 'status', 'version', 'timestamp']) {
        expect(
          () => BackendInfo.fromJson({key: 123}),
          throwsA(isA<TypeError>()),
          reason: '$key should reject a scalar echo today',
        );
      }
    });

    test('tryConnect reports a wrong-typed info field as a failed connection',
        () async {
      final fake = FakeHttp();
      final service = BackendConnectionService();
      // A 200 with valid JSON, but the `message` field the factory casts to
      // String arrives as a number. Distinct from the existing
      // "malformed root body" case, which sends unparseable JSON.
      fake.jsonGet('', {'message': 123, 'status': 'ok'});

      final result = await withFakeHttp(
        fake,
        () => service.tryConnect('http://backend.test:4464'),
      );

      expect(result, isFalse);
      expect(service.status, ConnectionStatus.failed);
      // tryConnect stores `e.toString()`: for the strict cast that is the
      // Dart cast diagnostic, not the word "TypeError".
      expect(service.error, contains('is not a subtype of type'));
      expect(service.backendInfo, isNull);
    });
  });
}
