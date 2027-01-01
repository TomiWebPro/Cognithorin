import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UsageInfo', () {
    test('fromJson applies zero defaults for a missing payload', () {
      final usage = UsageInfo.fromJson({});

      expect(usage.inputTokens, 0);
      expect(usage.outputTokens, 0);
      expect(usage.cost, 0.0);
      expect(usage.durationMs, 0.0);
      expect(usage.model, '');
    });

    test('fromJson coerces int costs/durations to double', () {
      final usage = UsageInfo.fromJson({
        'input_tokens': 12,
        'output_tokens': 34,
        'cost': 5,
        'duration_ms': 900,
        'model': 'gpt-test',
      });

      expect(usage.inputTokens, 12);
      expect(usage.outputTokens, 34);
      expect(usage.cost, 5.0);
      expect(usage.cost, isA<double>());
      expect(usage.durationMs, 900.0);
      expect(usage.durationMs, isA<double>());
      expect(usage.model, 'gpt-test');
    });
  });

  group('ProviderRecord', () {
    test('constructor defaults match the documented API contract', () {
      final provider = ProviderRecord(name: 'p', baseUrl: 'http://x');

      expect(provider.endpointPath, '/chat/completions');
      expect(provider.authType, 'bearer');
      expect(provider.isStreaming, isFalse);
      expect(provider.isActive, isFalse);
      expect(provider.maxRetries, 3);
      expect(provider.timeoutSeconds, 60);
      expect(provider.maxConcurrent, 5);
      expect(provider.bodyTemplate, contains('\${model}'));
    });

    test('toJson omits null optional fields; fromJson restores them', () {
      final provider = ProviderRecord(
        id: 7,
        name: 'Local',
        baseUrl: 'http://localhost:1234/v1',
        models: {'a': 'Alias A'},
        activeModels: {'a': true, 'b': false},
        responseUsageCostPath: 'usage.cost',
        isActive: true,
      );

      final json = provider.toJson();
      expect(json.containsKey('api_key'), isFalse);
      expect(json.containsKey('auth_header_name'), isFalse);
      expect(json['id'], 7);
      expect(json['response_usage_cost_path'], 'usage.cost');

      final restored = ProviderRecord.fromJson(json);
      expect(restored.id, 7);
      expect(restored.name, 'Local');
      expect(restored.baseUrl, 'http://localhost:1234/v1');
      expect(restored.models, {'a': 'Alias A'});
      expect(restored.activeModels, {'a': true, 'b': false});
      expect(restored.responseUsageCostPath, 'usage.cost');
      expect(restored.isActive, isTrue);
    });

    test('fromJson coerces active_models tolerantly to booleans', () {
      final provider = ProviderRecord.fromJson({
        'name': 'p',
        'active_models': {'yes': true, 'truthy': 1, 'no': 'false'},
      });

      // Numeric 1 and textual 'true'/'1'/'yes' count as active; anything else
      // (including 'false') counts as inactive.
      expect(provider.activeModels, {
        'yes': true,
        'truthy': true,
        'no': false,
      });
    });

    test('fromJson falls back for omitted fields', () {
      final provider = ProviderRecord.fromJson({'name': 'min'});

      expect(provider.baseUrl, '');
      expect(provider.endpointPath, '/chat/completions');
      expect(provider.authType, 'bearer');
      expect(provider.bodyTemplate, '');
      expect(provider.responseContentPath, 'choices.0.message.content');
      expect(provider.maxRetries, 3);
    });
  });

  group('AgentRecord', () {
    test('constructor defaults', () {
      final agent = AgentRecord(agentId: 'a1', name: 'Alpha');

      expect(agent.contextWindow, 1000000);
      expect(agent.maxPastActions, 2000);
      expect(agent.showContextWindow, isTrue);
      expect(agent.showNotes, isTrue);
      expect(agent.showDiary, isTrue);
      expect(agent.showTime, isTrue);
      expect(agent.status, 'active');
    });

    test('toJson excludes server-owned fields; status is mutable', () {
      final agent = AgentRecord(
        agentId: 'a1',
        name: 'Alpha',
        modelRef: 'm1',
        createdAt: '2026-01-01T00:00:00Z',
      );

      final json = agent.toJson();
      expect(json.containsKey('agent_id'), isFalse);
      expect(json.containsKey('created_at'), isFalse);
      expect(json.containsKey('updated_at'), isFalse);
      expect(json['name'], 'Alpha');
      expect(json['model_ref'], 'm1');

      agent.status = 'paused';
      expect(agent.toJson()['status'], 'paused');
    });

    test('fromJson keeps timestamps and boolean toggles', () {
      final agent = AgentRecord.fromJson({
        'id': 3,
        'agent_id': 'a1',
        'name': 'Alpha',
        'show_notes': false,
        'show_time': false,
        'status': 'paused',
        'created_at': 'c',
        'updated_at': 'u',
      });

      expect(agent.id, 3);
      expect(agent.agentId, 'a1');
      expect(agent.showNotes, isFalse);
      expect(agent.showTime, isFalse);
      expect(agent.showContextWindow, isTrue);
      expect(agent.status, 'paused');
      expect(agent.createdAt, 'c');
      expect(agent.updatedAt, 'u');
    });
  });

  group('AppRecord / AgentAppRecord', () {
    test('AppRecord defaults and round-trip', () {
      final app = AppRecord(appId: 'clock', name: 'Clock');
      expect(app.version, '1.0.0');
      expect(app.author, 'system');
      expect(app.type, 'builtin');
      expect(app.icon, '◆');
      expect(app.isAvailable, isTrue);
      expect(app.requiresConfirmation, isFalse);
      expect(app.timeoutSeconds, 30);

      final restored = AppRecord.fromJson(app.toJson());
      expect(restored.appId, 'clock');
      expect(restored.name, 'Clock');
      expect(restored.isAvailable, isTrue);
    });

    test('AgentAppRecord round-trip', () {
      final link = AgentAppRecord(
        agentId: 'a1',
        appId: 'clock',
        isEnabled: false,
        config: '{"tz":"UTC"}',
      );

      final json = link.toJson();
      expect(json.containsKey('installed_at'), isFalse);
      expect(json['is_enabled'], isFalse);

      final restored = AgentAppRecord.fromJson(json);
      expect(restored.agentId, 'a1');
      expect(restored.appId, 'clock');
      expect(restored.isEnabled, isFalse);
      expect(restored.config, '{"tz":"UTC"}');
    });
  });

  group('AgentRuntime', () {
    test('fromJson parses nested agent, counters, lists and defaults', () {
      final runtime = AgentRuntime.fromJson({
        'agent': {'agent_id': 'a1', 'name': 'Alpha', 'context_window': 8192},
        'recent_actions': [
          {'kind': 'run'}
        ],
        'notes': [
          {'text': 'n'}
        ],
        'notes_count': 4,
        'diary_count': 2,
        'latest_diary': 'did stuff',
        'alarms_count': 1,
        'alarms': [
          {'id': 9}
        ],
        'open_tabs': [
          {'url': 'https://x'}
        ],
        'installed_apps_count': 10,
        'enabled_apps_count': 6,
      });

      expect(runtime.agent.agentId, 'a1');
      expect(runtime.agent.contextWindow, 8192);
      expect(runtime.recentActions.length, 1);
      expect(runtime.notes.length, 1);
      expect(runtime.notesCount, 4);
      expect(runtime.diaryCount, 2);
      expect(runtime.latestDiary, 'did stuff');
      expect(runtime.alarmsCount, 1);
      expect(runtime.alarms.single.id, '9');
      expect(runtime.openTabs, hasLength(1));
      expect(runtime.installedAppsCount, 10);
      expect(runtime.enabledAppsCount, 6);
      expect(runtime.contextWindow, 1000000);
    });

    test('fromJson handles an empty payload without throwing', () {
      final runtime = AgentRuntime.fromJson({});

      expect(runtime.agent.name, '');
      expect(runtime.recentActions, isEmpty);
      expect(runtime.notes, isEmpty);
      expect(runtime.alarms, isEmpty);
      expect(runtime.openTabs, isEmpty);
      expect(runtime.contextWindow, 1000000);
    });
  });

  group('token / timing models', () {
    test('TimingBreakdown.fromJson coerces numeric fields to doubles', () {
      final timing = TimingBreakdown.fromJson({
        'generating_ms': 200,
        'harness_ms': 100,
        'wait_requested_ms': 300,
        'total_ms': 1000,
        'runs': 5,
      });

      // JSON integers arrive as int; the factory must widen them to double so
      // the percentage/label getters (which expect doubles) stay type-safe.
      expect(timing.generatingMs, 200.0);
      expect(timing.generatingMs, isA<double>());
      expect(timing.harnessMs, 100.0);
      expect(timing.waitRequestedMs, 300.0);
      expect(timing.totalMs, 1000.0);
      expect(timing.runs, 5);
      expect(timing.idlePct, 40);
    });

    test('PeriodTokenUsage parses and coerces cost', () {
      final period = PeriodTokenUsage.fromJson({
        'input_tokens': 1,
        'output_tokens': 2,
        'cost': 3,
        'runs': 4,
      });
      expect(period.inputTokens, 1);
      expect(period.outputTokens, 2);
      expect(period.cost, 3.0);
      expect(period.runs, 4);
    });

    test('AgentTokenSummary uses agentId as name and excludes _name period', () {
      final summary = AgentTokenSummary.fromJson('agent-x', {
        '_name': 'Nice Name',
        'day': {'input_tokens': 5, 'cost': 0.5, 'runs': 2},
      });

      expect(summary.name, 'Nice Name');
      expect(summary.periods.keys, {'day'});
      expect(summary.periods['day']!.inputTokens, 5);
      expect(summary.periods['day']!.cost, 0.5);

      final unnamed = AgentTokenSummary.fromJson('agent-x', {});
      expect(unnamed.name, 'agent-x');
      expect(unnamed.periods, isEmpty);
    });

    test('TimingBreakdown computes derived metrics and labels', () {
      final timing = TimingBreakdown(
        generatingMs: 200,
        harnessMs: 100,
        waitRequestedMs: 300,
        totalMs: 1000,
        runs: 5,
      );

      // remainingMs excludes generating + harness + requested wait time, and
      // is clamped at zero so an overbooked row cannot show negative idle;
      // idlePct additionally clamps to [0, 100].
      expect(timing.remainingMs, 400.0);
      expect(timing.generatingPct, 20);
      expect(timing.harnessPct, 10);
      expect(timing.waitPct, 30);
      expect(timing.idlePct, 40);
      expect(timing.generatingLabel, '200ms');
      expect(timing.harnessLabel, '100ms');
      expect(timing.waitLabel, '300ms');
      expect(timing.idleLabel, '400ms');
      expect(timing.totalLabel, '1.0s');
    });

    test('TimingBreakdown clamps idlePct and handles zero total', () {
      final overbooked = TimingBreakdown(
        generatingMs: 600,
        harnessMs: 300,
        waitRequestedMs: 200,
        totalMs: 1000,
      );
      expect(overbooked.idlePct, 0);

      final empty = TimingBreakdown.fromJson({});
      expect(empty.generatingPct, 0);
      expect(empty.harnessPct, 0);
      expect(empty.waitPct, 0);
      expect(empty.idlePct, 0);
      expect(empty.totalLabel, '0ms');
      expect(empty.totalMs, 0);
    });

    test('TimingBreakdown formats seconds and minutes', () {
      expect(TimingBreakdown(totalMs: 65000).totalLabel, '1.1m');
      expect(TimingBreakdown(generatingMs: 2500).generatingLabel, '2.5s');
    });
  });

  group('EndpointStatus', () {
    test('fromJson parses availability, latency and error', () {
      final status = EndpointStatus.fromJson({
        'provider': 'p1',
        'available': true,
        'latency_ms': 42,
        'error': null,
      });

      expect(status.provider, 'p1');
      expect(status.available, isTrue);
      expect(status.latencyMs, 42.0);
      expect(status.latencyMs, isA<double>());
      expect(status.error, isNull);
    });

    test('fromJson defaults', () {
      final status = EndpointStatus.fromJson({});
      expect(status.provider, '');
      expect(status.available, isFalse);
      expect(status.latencyMs, isNull);
    });
  });

  group('onboarding / connection models', () {
    test('AppParameter parses enum and default', () {
      final param = AppParameter.fromJson({
        'name': 'mode',
        'type': 'string',
        'required': true,
        'default': 'fast',
        'enum': ['fast', 'slow'],
      });
      expect(param.name, 'mode');
      expect(param.required, isTrue);
      expect(param.defaultValue, 'fast');
      expect(param.enumValues, ['fast', 'slow']);

      final bare = AppParameter.fromJson({});
      expect(bare.name, '');
      expect(bare.type, 'string');
      expect(bare.required, isFalse);
      expect(bare.enumValues, isEmpty);
    });

    test('OnboardingPasskey.decode parses valid base64 JSON', () {
      final raw = jsonEncode({
        'host': '192.168.1.10',
        'port': 4464,
        'username': 'admin',
        'password': 'pw',
        'encryption_available': false,
      });
      final passkey = OnboardingPasskey.decode(base64.encode(utf8.encode(raw)));

      expect(passkey, isNotNull);
      expect(passkey!.host, '192.168.1.10');
      expect(passkey.port, 4464);
      expect(passkey.username, 'admin');
      expect(passkey.password, 'pw');
      expect(passkey.encryptionAvailable, isFalse);
    });

    test('OnboardingPasskey.decode rejects malformed input and applies defaults', () {
      expect(OnboardingPasskey.decode('not-valid-base64!!!'), isNull);
      expect(OnboardingPasskey.decode(base64.encode(utf8.encode('{}'))), isNotNull);

      final minimal = OnboardingPasskey.decode(
        base64.encode(utf8.encode('{"host":"h"}')),
      )!;
      expect(minimal.port, 8000);
      expect(minimal.username, '');
      expect(minimal.password, '');
      expect(minimal.encryptionAvailable, isTrue);
    });

    test('OnboardingPasskey.isPasskeyFormat only checks base64', () {
      expect(OnboardingPasskey.isPasskeyFormat('aGVsbG8='), isTrue);
      expect(OnboardingPasskey.isPasskeyFormat('@@@@'), isFalse);
    });

    test('OnboardingPasskey.decode rejects base64 that is not a JSON object', () {
      // isPasskeyFormat only checks base64 validity, so a payload like this
      // passes the format check but decode() still returns null — the bridge
      // _applyPasskey relies on to show "Invalid passkey format".
      final notJson = base64.encode(utf8.encode('hello'));
      expect(OnboardingPasskey.isPasskeyFormat(notJson), isTrue);
      expect(OnboardingPasskey.decode(notJson), isNull);
    });

    test('BackendInfo.fromJson parses and defaults', () {
      final info = BackendInfo.fromJson({
        'message': 'Cognithor',
        'status': 'ok',
        'version': '1.0.0',
        'timestamp': '2026-01-01',
      });
      expect(info.message, 'Cognithor');
      expect(info.status, 'ok');
      expect(info.version, '1.0.0');
      expect(info.timestamp, '2026-01-01');

      final empty = BackendInfo.fromJson({});
      expect(empty.message, '');
      expect(empty.status, '');
      expect(empty.version, '');
      expect(empty.timestamp, '');
    });
  });

  /// Diary rows are parsed straight from the backend payload in DiaryTab and
  /// had no direct model test. Lock the strict `as String?` contract: absent
  /// values fall back to empty strings, a wrongly-typed field throws a cast
  /// error, and optional server timestamps survive untouched.
  group('DiaryEntry', () {
    test('fromJson parses a full row including server timestamps', () {
      final entry = DiaryEntry.fromJson({
        'date': '2026-02-03',
        'content': 'Shipped the thing',
        'created_at': '2026-02-03T10:00:00Z',
        'updated_at': '2026-02-04T11:30:00Z',
      });

      expect(entry.date, '2026-02-03');
      expect(entry.content, 'Shipped the thing');
      expect(entry.createdAt, '2026-02-03T10:00:00Z');
      expect(entry.updatedAt, '2026-02-04T11:30:00Z');
    });

    test('fromJson defaults a missing or malformed payload', () {
      final empty = DiaryEntry.fromJson({});
      expect(empty.date, '');
      expect(empty.content, '');
      expect(empty.createdAt, isNull);
      expect(empty.updatedAt, isNull);

      // An explicit null still falls back to '' (the `?? ''` branch).
      expect(DiaryEntry.fromJson({'content': null}).content, '');

      // A non-string date, however, does not satisfy `as String?` and the
      // factory throws a cast error — the fallback only handles null, not a
      // wrong runtime type. Lock that strictness so it is not changed silently.
      expect(
        () => DiaryEntry.fromJson({'date': 123}),
        throwsA(isA<TypeError>()),
      );
    });
  });

  /// Backend schema fields that were parsed/serialized by the models but had
  /// no direct assertion anywhere in the suite. They are otherwise only ever
  /// observed as request payloads in widget tests, so a schema change could
  /// silently break the round-trip. These are pure, hermetic unit tests.
  group('AgentRecord schema parsing edges', () {
    test('fromJson parses the model refs, counter toggle and show_diary',
        () {
      final full = AgentRecord.fromJson({
        'agent_id': 'a1',
        'name': 'Alpha',
        'max_past_actions': 42,
        'agent_can_change_max_past_actions': true,
        'model_ref': 'Acme::gpt-4o',
        'backup_model_ref': 'Acme::claude',
        'show_diary': false,
      });

      expect(full.maxPastActions, 42);
      expect(full.agentCanChangeMaxPastActions, isTrue);
      expect(full.modelRef, 'Acme::gpt-4o');
      expect(full.backupModelRef, 'Acme::claude');
      expect(full.showDiary, isFalse);
      // Absent toggles keep their documented defaults.
      expect(full.showNotes, isTrue);
      expect(full.showTime, isTrue);
      expect(full.showContextWindow, isTrue);

      final bare = AgentRecord.fromJson({});
      expect(bare.maxPastActions, 2000);
      expect(bare.agentCanChangeMaxPastActions, isFalse);
      expect(bare.modelRef, isNull);
      expect(bare.backupModelRef, isNull);
      expect(bare.showDiary, isTrue);
    });

    test('toJson round-trips both model refs and the counter toggle', () {
      final agent = AgentRecord(
        agentId: 'a1',
        name: 'Alpha',
        modelRef: 'Acme::gpt-4o',
        backupModelRef: 'Acme::claude',
        maxPastActions: 20,
        agentCanChangeMaxPastActions: true,
        showDiary: false,
      );

      final json = agent.toJson();
      expect(json['model_ref'], 'Acme::gpt-4o');
      expect(json['backup_model_ref'], 'Acme::claude');
      expect(json['max_past_actions'], 20);
      expect(json['agent_can_change_max_past_actions'], isTrue);
      expect(json['show_diary'], isFalse);

      final restored = AgentRecord.fromJson(json);
      expect(restored.modelRef, 'Acme::gpt-4o');
      expect(restored.backupModelRef, 'Acme::claude');
      expect(restored.agentCanChangeMaxPastActions, isTrue);

      // Null model refs are omitted rather than serialized as null.
      final bare = AgentRecord(agentId: 'a1', name: 'Alpha').toJson();
      expect(bare.containsKey('model_ref'), isFalse);
      expect(bare.containsKey('backup_model_ref'), isFalse);
    });
  });

  group('AppRecord schema parsing edges', () {
    test('fromJson honors every server-supplied override', () {
      final app = AppRecord.fromJson({
        'id': 9,
        'app_id': 'clock',
        'name': 'Clock',
        'description': 'Shows time',
        'version': '3.1.4',
        'author': 'community',
        'type': 'python',
        'icon': 'C',
        'manifest': '{"entry":"main.py"}',
        'directory': '/apps/clock',
        'is_available': false,
        'requires_confirmation': true,
        'timeout_seconds': 90,
        'created_at': 'c',
        'updated_at': 'u',
      });

      expect(app.id, 9);
      expect(app.description, 'Shows time');
      expect(app.version, '3.1.4');
      expect(app.author, 'community');
      expect(app.type, 'python');
      expect(app.icon, 'C');
      expect(app.manifest, '{"entry":"main.py"}');
      expect(app.directory, '/apps/clock');
      expect(app.isAvailable, isFalse);
      expect(app.requiresConfirmation, isTrue);
      expect(app.timeoutSeconds, 90);
      expect(app.createdAt, 'c');
      expect(app.updatedAt, 'u');
    });

    test('toJson round-trips manifest/directory and omits null optional fields',
        () {
      final app = AppRecord(
        appId: 'clock',
        name: 'Clock',
        manifest: '{"entry":"main.py"}',
        directory: '/apps/clock',
        requiresConfirmation: true,
        isAvailable: false,
        timeoutSeconds: 90,
      );

      final json = app.toJson();
      expect(json['manifest'], '{"entry":"main.py"}');
      expect(json['directory'], '/apps/clock');
      expect(json['requires_confirmation'], isTrue);
      expect(json['is_available'], isFalse);
      expect(json['timeout_seconds'], 90);
      // Server-owned timestamps are never sent back.
      expect(json.containsKey('created_at'), isFalse);
      expect(json.containsKey('updated_at'), isFalse);

      final restored = AppRecord.fromJson(json);
      expect(restored.manifest, '{"entry":"main.py"}');
      expect(restored.directory, '/apps/clock');
      expect(restored.requiresConfirmation, isTrue);

      final bare = AppRecord(appId: 'clock', name: 'Clock').toJson();
      expect(bare.containsKey('manifest'), isFalse);
      expect(bare.containsKey('directory'), isFalse);
    });
  });

  group('ProviderRecord schema parsing edges', () {
    test('fromJson defaults and coerces usage paths and headers template', () {
      final bare = ProviderRecord.fromJson({'name': 'p'});
      expect(bare.responseUsageInputPath, 'usage.prompt_tokens');
      expect(bare.responseUsageOutputPath, 'usage.completion_tokens');
      expect(bare.headersTemplate, isEmpty);

      final full = ProviderRecord.fromJson({
        'name': 'p',
        'response_usage_input_path': 'usage.input',
        'response_usage_output_path': 'usage.output',
        'headers_template': {'X-Api-Key': 'k', 'X-Tenant': 't'},
      });
      expect(full.responseUsageInputPath, 'usage.input');
      expect(full.responseUsageOutputPath, 'usage.output');
      expect(full.headersTemplate, {'X-Api-Key': 'k', 'X-Tenant': 't'});

      final json = full.toJson();
      expect(json['response_usage_input_path'], 'usage.input');
      expect(json['response_usage_output_path'], 'usage.output');
      expect(json['headers_template'], {'X-Api-Key': 'k', 'X-Tenant': 't'});
    });
  });

  group('AgentRuntime schema parsing edge', () {
    test('fromJson reads top-level context_window independently of the agent',
        () {
      final runtime = AgentRuntime.fromJson({
        'agent': {
          'agent_id': 'a1',
          'name': 'Alpha',
          'context_window': 8192,
        },
        'context_window': 16384,
      });

      expect(runtime.agent.contextWindow, 8192);
      expect(runtime.contextWindow, 16384);
    });
  });
}
