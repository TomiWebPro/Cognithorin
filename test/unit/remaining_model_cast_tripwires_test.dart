import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Coercion contracts for the model readers the latest cast-contract batch
/// (`stats_runtime_cast_tripwires_test.dart`) did not reach.
///
/// `parser_coercion_tripwires_test.dart` locks the coerced parsers for
/// `ProviderRecord`/`AppRecord`/`AppParameter`, and the stats/runtime batch
/// covers `PeriodTokenUsage`/`AgentTokenSummary`/`AgentRuntime`. These readers
/// parse the same independently-versioned backend payloads but only ever had
/// their happy-path/default values asserted in `models_test.dart`, so a
/// coercion pass could quietly change their failure contract.
///
/// The `AgentRecord` group below locks the merged fe-api coercion: every field
/// is coerced through the shared helpers exactly like `ProviderRecord`. The
/// remaining groups in this file still build against the *strict* parsers: a
/// wrongly-typed field throws a [TypeError] there. All assertions are pure and
/// hermetic — no I/O or clock.
void main() {
  group('UsageInfo strict-cast tripwires', () {
    test('stringified counters throw on the as int? cast', () {
      for (final key in ['input_tokens', 'output_tokens']) {
        expect(
          () => UsageInfo.fromJson({key: '12'}),
          throwsA(isA<TypeError>()),
          reason: '$key should reject a string echo',
        );
      }
    });

    test('a fractional counter throws on the as int? cast', () {
      expect(
        () => UsageInfo.fromJson({'input_tokens': 12.5}),
        throwsA(isA<TypeError>()),
      );
    });

    test('a stringified cost or duration throws on the as num? cast', () {
      for (final key in ['cost', 'duration_ms']) {
        expect(
          () => UsageInfo.fromJson({key: '1.25'}),
          throwsA(isA<TypeError>()),
          reason: '$key should reject a string echo',
        );
      }
    });

    test('a non-string model throws on the as String? cast', () {
      expect(
        () => UsageInfo.fromJson({'model': 42}),
        throwsA(isA<TypeError>()),
      );
    });

    test('numeric cost and duration are widened to double (contrast)', () {
      final usage = UsageInfo.fromJson({'cost': 5, 'duration_ms': 900});
      expect(usage.cost, 5.0);
      expect(usage.cost, isA<double>());
      expect(usage.durationMs, 900.0);
      expect(usage.durationMs, isA<double>());
    });
  });

  group('DiaryEntry strict-cast tripwires', () {
    // `date` is already pinned in `models_test.dart`; the other string fields
    // use the same `as String?` cast but had no tripwire of their own.
    test('a non-string content throws on the as String? cast', () {
      expect(
        () => DiaryEntry.fromJson({'content': 42}),
        throwsA(isA<TypeError>()),
      );
    });

    test('non-string server timestamps throw on the as String? cast', () {
      for (final key in ['created_at', 'updated_at']) {
        expect(
          () => DiaryEntry.fromJson({key: 123}),
          throwsA(isA<TypeError>()),
          reason: '$key should reject a numeric echo',
        );
      }
    });

    test('an explicit null timestamp stays null (contrast)', () {
      final entry = DiaryEntry.fromJson({
        'created_at': null,
        'updated_at': null,
      });
      expect(entry.createdAt, isNull);
      expect(entry.updatedAt, isNull);
    });
  });

  group('AgentRecord coerced casts', () {
    test('non-string agent_id and name are stringified', () {
      for (final key in ['agent_id', 'name']) {
        final agent = AgentRecord.fromJson({key: 42});
        final value = key == 'agent_id' ? agent.agentId : agent.name;
        expect(value, '42', reason: '$key should stringify a numeric echo');
      }
    });

    test('stringified or fractional counters are coerced to int', () {
      for (final key in ['context_window', 'max_past_actions']) {
        final fromString = AgentRecord.fromJson({key: '4'});
        final fromFraction = AgentRecord.fromJson({key: 4.5});
        final stringValue = key == 'context_window'
            ? fromString.contextWindow
            : fromString.maxPastActions;
        final fractionValue = key == 'context_window'
            ? fromFraction.contextWindow
            : fromFraction.maxPastActions;
        expect(stringValue, 4, reason: '$key should parse a string echo');
        expect(fractionValue, 4,
            reason: '$key should truncate a fractional echo');
      }
    });

    test('non-bool toggles are coerced to bool', () {
      for (final key in [
        'agent_can_change_max_past_actions',
        'show_context_window',
        'show_notes',
        'show_diary',
        'show_time',
      ]) {
        final agent = AgentRecord.fromJson({key: 'true'});
        final value = switch (key) {
          'agent_can_change_max_past_actions' =>
            agent.agentCanChangeMaxPastActions,
          'show_context_window' => agent.showContextWindow,
          'show_notes' => agent.showNotes,
          'show_diary' => agent.showDiary,
          _ => agent.showTime,
        };
        expect(value, isTrue, reason: '$key should coerce a string echo');
      }
    });

    test('a non-string status is stringified', () {
      expect(AgentRecord.fromJson({'status': 7}).status, '7');
    });

    test('non-string optional refs and timestamps are stringified', () {
      for (final key in [
        'model_ref',
        'backup_model_ref',
        'created_at',
        'updated_at',
      ]) {
        final agent = AgentRecord.fromJson({key: 99});
        final value = switch (key) {
          'model_ref' => agent.modelRef,
          'backup_model_ref' => agent.backupModelRef,
          'created_at' => agent.createdAt,
          _ => agent.updatedAt,
        };
        expect(value, '99', reason: '$key should stringify a numeric echo');
      }
    });

    test('a stringified database id is parsed to int', () {
      expect(AgentRecord.fromJson({'id': '7'}).id, 7);
    });
  });

  group('AgentAppRecord strict-cast tripwires', () {
    test('non-string agent_id and app_id throw on the as String? cast', () {
      for (final key in ['agent_id', 'app_id']) {
        expect(
          () => AgentAppRecord.fromJson({key: 1}),
          throwsA(isA<TypeError>()),
          reason: '$key should reject a numeric echo',
        );
      }
    });

    test('a non-bool is_enabled throws on the as bool? cast', () {
      expect(
        () => AgentAppRecord.fromJson({'is_enabled': 1}),
        throwsA(isA<TypeError>()),
      );
    });

    test('non-string config and timestamps throw on as String?', () {
      for (final key in ['config', 'installed_at', 'updated_at']) {
        expect(
          () => AgentAppRecord.fromJson({key: 1}),
          throwsA(isA<TypeError>()),
          reason: '$key should reject a numeric echo',
        );
      }
    });

    test('a stringified database id throws on the as int? cast', () {
      expect(
        () => AgentAppRecord.fromJson({'id': '7'}),
        throwsA(isA<TypeError>()),
      );
    });
  });

  group('EndpointStatus strict-cast tripwires', () {
    test('a non-string provider throws on the as String? cast', () {
      expect(
        () => EndpointStatus.fromJson({'provider': 1}),
        throwsA(isA<TypeError>()),
      );
    });

    test('a non-bool available throws on the as bool? cast', () {
      expect(
        () => EndpointStatus.fromJson({'available': 'true'}),
        throwsA(isA<TypeError>()),
      );
    });

    test('a stringified latency throws on the as num? cast', () {
      expect(
        () => EndpointStatus.fromJson({'latency_ms': '42'}),
        throwsA(isA<TypeError>()),
      );
    });

    test('a non-string error throws on the as String? cast', () {
      expect(
        () => EndpointStatus.fromJson({'error': 1}),
        throwsA(isA<TypeError>()),
      );
    });

    test('a numeric latency is widened to double (contrast)', () {
      final status = EndpointStatus.fromJson({'latency_ms': 42});
      expect(status.latencyMs, 42.0);
      expect(status.latencyMs, isA<double>());
    });
  });
}
