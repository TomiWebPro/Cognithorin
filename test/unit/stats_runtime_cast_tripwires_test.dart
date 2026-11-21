import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// `parser_coercion_tripwires_test.dart` covers the strict casts in
/// `ProviderRecord`, `AppRecord` and `AppParameter`. The token/timing and
/// runtime readers are just as strict but had no tripwire of their own, even
/// though they parse the same independently-versioned backend payloads that
/// drive the dashboard and stats screens. These tests pin the current
/// "throw a [TypeError] on the wrong runtime type" behaviour so a future
/// coercion pass has to update an explicit expectation.
void main() {
  group('PeriodTokenUsage strict-cast tripwires', () {
    test('stringified integer counters throw on the as int? cast', () {
      for (final key in ['input_tokens', 'output_tokens', 'runs']) {
        expect(
          () => PeriodTokenUsage.fromJson({key: '12'}),
          throwsA(isA<TypeError>()),
          reason: '$key should reject a string echo',
        );
      }
    });

    test('a fractional counter throws on the as int? cast', () {
      expect(
        () => PeriodTokenUsage.fromJson({'input_tokens': 12.5}),
        throwsA(isA<TypeError>()),
      );
    });

    test('a stringified cost throws on the as num? cast', () {
      expect(
        () => PeriodTokenUsage.fromJson({'cost': '1.25'}),
        throwsA(isA<TypeError>()),
      );
    });

    test('a numeric cost is still widened to double', () {
      final usage = PeriodTokenUsage.fromJson({'cost': 3});
      expect(usage.cost, 3.0);
      expect(usage.cost, isA<double>());
    });
  });

  group('AgentTokenSummary strict-cast tripwires', () {
    test('a period whose value is not a map throws', () {
      expect(
        () => AgentTokenSummary.fromJson('agent-1', {'24h': 'not-a-map'}),
        throwsA(isA<TypeError>()),
      );
    });

    test('a non-string _name echo throws', () {
      expect(
        () => AgentTokenSummary.fromJson('agent-1', {'_name': 42}),
        throwsA(isA<TypeError>()),
      );
    });
  });

  group('AgentRuntime strict-cast tripwires', () {
    test('scalar list fields throw on the as List<dynamic>? cast', () {
      for (final key in [
        'recent_actions',
        'notes',
        'alarms',
        'open_tabs',
      ]) {
        expect(
          () => AgentRuntime.fromJson({key: 'not-a-list'}),
          throwsA(isA<TypeError>()),
          reason: '$key should reject a scalar echo',
        );
      }
    });

    test('a list with a non-map element throws', () {
      expect(
        () => AgentRuntime.fromJson({'notes': ['oops']}),
        throwsA(isA<TypeError>()),
      );
    });

    test('stringified or fractional count fields throw on as int?', () {
      for (final key in [
        'notes_count',
        'diary_count',
        'alarms_count',
        'installed_apps_count',
        'enabled_apps_count',
        'context_window',
      ]) {
        expect(
          () => AgentRuntime.fromJson({key: '4'}),
          throwsA(isA<TypeError>()),
          reason: '$key should reject a string echo',
        );
        expect(
          () => AgentRuntime.fromJson({key: 4.5}),
          throwsA(isA<TypeError>()),
          reason: '$key should reject a fractional echo',
        );
      }
    });

    test('a non-map agent payload throws', () {
      expect(
        () => AgentRuntime.fromJson({'agent': 'not-a-map'}),
        throwsA(isA<TypeError>()),
      );
    });
  });
}
