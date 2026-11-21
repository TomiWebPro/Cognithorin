import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// `parser_coercion_tripwires_test.dart` covers the coerced casts in
/// `ProviderRecord`, `AppRecord` and `AppParameter`. The token/timing and
/// runtime readers are mostly strict but had no tripwire of their own, even
/// though they parse the same independently-versioned backend payloads that
/// drive the dashboard and stats screens. These tests pin the current
/// behaviour — a [TypeError] on the wrong runtime type for the strict fields,
/// and the coerced value for the fields the runtime coercion pass now
/// tolerates — so a future coercion change has to update an explicit
/// expectation.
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

  group('AgentRuntime list fields (tolerant)', () {
    test('scalar list fields decode to empty lists', () {
      final runtime = AgentRuntime.fromJson({
        'recent_actions': 'not-a-list',
        'notes': 'not-a-list',
        'alarms': 'not-a-list',
        'open_tabs': 'not-a-list',
      });
      // The runtime routers assemble these arrays from other services, so a
      // non-list value degrades to an empty list instead of throwing.
      expect(runtime.recentActions, isEmpty);
      expect(runtime.notes, isEmpty);
      expect(runtime.alarms, isEmpty);
      expect(runtime.openTabs, isEmpty);
    });

    test('a list with a non-map element skips that element', () {
      final runtime = AgentRuntime.fromJson({
        'notes': ['oops'],
      });
      expect(runtime.notes, isEmpty);
    });

    test('stringified or fractional count fields throw on as int?', () {
      // The top-level context_window is emitted verbatim from the uncast
      // SQLite column, so it is coerced; the other counters keep their strict
      // `as int?` casts.
      for (final key in [
        'notes_count',
        'diary_count',
        'alarms_count',
        'installed_apps_count',
        'enabled_apps_count',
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

    test('a stringified or fractional context_window is coerced to int', () {
      expect(AgentRuntime.fromJson({'context_window': '4'}).contextWindow, 4);
      expect(AgentRuntime.fromJson({'context_window': 4.5}).contextWindow, 4);
    });

    test('a non-map agent payload throws', () {
      expect(
        () => AgentRuntime.fromJson({'agent': 'not-a-map'}),
        throwsA(isA<TypeError>()),
      );
    });
  });
}
