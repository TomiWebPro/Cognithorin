import 'dart:async';

import 'package:cognithor_frontend/dashboard/agent_world_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/loading_indicator.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// A hermetic test for the read-only Agent World observer. Every request is
/// served by [FakeHttp], so each pane is exercised through the real typed
/// service methods ([AppService.getAgentTabs],
/// [RuntimeService.getAgentContextTyped], [RuntimeService.getAgentRuntime],
/// [NotesService.getNotes] and [DiaryService.getDiary]) and therefore through
/// [ApiClient] — no URI, token or decryption logic is re-implemented by the
/// screen (issue #359), and no plaintext credential ever crosses the wire
/// (issue #360).

AgentRecord _agent(String id, String name) =>
    AgentRecord(agentId: id, name: name);

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp()
      ..jsonGet('/agents/a1/runs', {'run': null})
      ..jsonGet('/agents/b2/runs', {'run': null});
    apiClient = ApiClient();
    // An authenticated client proves the reads carry the session bearer token
    // via ApiClient's single header path rather than a hand-rolled request.
    apiClient.setToken('test-jwt');

    fake.jsonGet('/agents/a1/tabs', <dynamic>[
      {
        'tab_id': 't1',
        'app_id': 'shell',
        'tab_label': 'Shell',
        'is_persistent': true,
      },
      {
        'tab_id': 't2',
        'app_id': 'notes',
        'tab_label': 'Notes',
        'is_persistent': false,
      },
    ]);
    fake.jsonGet('/agents/a1/context', {
      'context': 'The agent remembers the deploy checklist.',
      'last_updated': '2026-11-25T10:30:45Z',
    });
    fake.jsonGet('/agents/b2/tabs', <dynamic>[
      {
        'tab_id': 't3',
        'app_id': 'calendar',
        'tab_label': 'Calendar',
        'is_persistent': false,
      },
    ]);
    fake.jsonGet('/agents/b2/context', {'context': 'Bravo context', 'last_updated': null});

    // The composed world also reads the backend's aggregate runtime snapshot.
    // RuntimeService backfills alarms from the owner-scoped alarms route, so
    // both endpoints are served here to keep the snapshot deterministic.
    fake.jsonGet('/agents/a1/runtime', <String, dynamic>{
      'agent': <String, dynamic>{
        'agent_id': 'a1',
        'name': 'Alpha',
        'status': 'active',
        'model_ref': 'gpt-4o',
        'backup_model_ref': 'gpt-4o-mini',
        'context_window': 4096,
        'max_past_actions': 12,
        'agent_can_change_max_past_actions': true,
        'show_notes': true,
        'show_diary': false,
        'show_time': true,
        'show_context_window': false,
      },
      'recent_actions': <dynamic>[
        <String, dynamic>{
          'role': 'assistant',
          'summary': 'Reviewed the deploy checklist',
          'content': 'truncated excerpt',
          'created_at': '2026-11-25T09:00:00Z',
        },
      ],
      'notes': <dynamic>[],
      'notes_count': 2,
      'diary_count': 3,
      'latest_diary': 'Deployed to staging',
      'alarms_count': 1,
      'alarms': <dynamic>[],
      'open_tabs': <dynamic>[],
      'installed_apps_count': 4,
      'enabled_apps_count': 3,
      'context_window': 4096,
    });
    fake.jsonGet('/agents/a1/alarms', <String, dynamic>{
      'agent_id': 'a1',
      'alarms': <dynamic>[
        <String, dynamic>{
          'id': 'al1',
          'alarm_time': '2026-11-26T09:00:00Z',
          'message': 'Standup',
          'time_type': 'agent',
        },
      ],
    });
    fake.jsonGet('/agents/b2/runtime', <String, dynamic>{
      'agent': <String, dynamic>{
        'agent_id': 'b2',
        'name': 'Bravo',
        'status': 'idle',
      },
      'notes_count': 0,
      'diary_count': 0,
      'installed_apps_count': 0,
      'enabled_apps_count': 0,
      'context_window': 4096,
    });
    fake.jsonGet('/agents/b2/alarms', <String, dynamic>{
      'agent_id': 'b2',
      'alarms': <dynamic>[],
    });

    // The composed Time & Alarms pane reads the global clock mapping through
    // TimeService; alarms are already served above for both agents.
    fake.jsonGet('/time/config', <String, dynamic>{
      'real_epoch': '2026-11-26T08:00:00Z',
      'agent_epoch': '2026-11-26T10:00:00Z',
      'ratio': 2.0,
    });

    // The composed Memory pane reads both of the agent's memory tiers through
    // their own typed services. Serve them for both agents so a successful
    // memory load never masquerades as an unrelated pane's failure.
    fake.jsonGet('/agents/a1/notes', <String, dynamic>{
      'agent_id': 'a1',
      'notes': <dynamic>[
        <String, dynamic>{
          'note_id': 'n1',
          'title': 'Deploy checklist',
          'content': 'Verify staging before release',
          'interaction_count': 2,
          'max_interactions': 10,
          'updated_at': '2026-11-25T10:30:45Z',
        },
      ],
    });
    fake.jsonGet('/agents/a1/diary', <String, dynamic>{
      'agent_id': 'a1',
      'entries': <dynamic>[
        <String, dynamic>{
          'date': '2026-11-25',
          'content': 'Deployed to staging',
          'created_at': '2026-11-25T09:00:00Z',
        },
      ],
    });
    fake.jsonGet('/agents/b2/notes', <String, dynamic>{
      'agent_id': 'b2',
      'notes': <dynamic>[],
    });
    fake.jsonGet('/agents/b2/diary', <String, dynamic>{
      'agent_id': 'b2',
      'entries': <dynamic>[],
    });

    // Installed Capabilities joins this agent's installation rows with the
    // global catalog (all: true). Both are real backend endpoints served
    // through the same typed AppService the screen already uses for tabs.
    fake.jsonGet('/agents/a1/apps', <dynamic>[
      <String, dynamic>{
        'id': 1,
        'agent_id': 'a1',
        'app_id': 'notes_cap',
        'is_enabled': true,
        'config': '{}',
        'installed_at': '2026-11-25T10:30:45Z',
      },
      <String, dynamic>{
        'id': 2,
        'agent_id': 'a1',
        'app_id': 'shell_cap',
        'is_enabled': false,
        'installed_at': '2026-11-24T09:00:00Z',
      },
    ]);
    fake.jsonGet('/agents/b2/apps', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[
      <String, dynamic>{
        'app_id': 'notes_cap',
        'name': 'Notes Capability',
        'version': '1.2.0',
        'is_available': true,
        'requires_confirmation': true,
        'timeout_seconds': 30,
      },
      <String, dynamic>{
        'app_id': 'shell_cap',
        'name': 'Shell Capability',
        'is_available': true,
        'requires_confirmation': false,
        'timeout_seconds': 10,
      },
      // Catalog-only capabilities: the shelf must surface them even though
      // this agent has not installed them, so nothing silently disappears.
      <String, dynamic>{
        'app_id': 'calendar_cap',
        'name': 'Calendar Capability',
        'version': '0.9.0',
        'is_available': true,
      },
      <String, dynamic>{
        'app_id': 'legacy_cap',
        'name': 'Legacy Capability',
        'is_available': false,
      },
    ]);

    // Each installed app's declared config fields are a real backend snapshot
    // (AppService.getAppConfigSchema). Serve them through the same typed path
    // so the world projects them without inventing a field or a default.
    fake.jsonGet('/apps/notes_cap/config-schema', <String, dynamic>{
      'app_id': 'notes_cap',
      'config_schema': <dynamic>[
        <String, dynamic>{
          'name': 'max_rows',
          'type': 'integer',
          'label': 'Max rows',
          'default': 20,
        },
        <String, dynamic>{
          'name': 'allow_external',
          'type': 'boolean',
          'label': 'Allow external',
          'required': true,
          'enum': <dynamic>['yes', 'no'],
        },
      ],
    });
    fake.jsonGet('/apps/shell_cap/config-schema', <String, dynamic>{
      'app_id': 'shell_cap',
      'config_schema': <dynamic>[],
    });
  });

  Future<void> start(
    WidgetTester tester, {
    List<AgentRecord>? agents,
    String? initialAgentId,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AgentWorldScreen(
          apiClient: apiClient,
          agents: agents ?? <AgentRecord>[_agent('a1', 'Alpha'), _agent('b2', 'Bravo')],
          initialAgentId: initialAgentId,
        ),
      ),
    );
    await pumpSettled(tester);
  }

  testWidgets('renders both endpoint panes through the typed services',
      (tester) async {
    await withFakeHttp(fake, () async {
      await start(tester);

      // Observer chrome and the two side-by-side panes.
      expect(find.text('Agent World'), findsOneWidget);
      expect(find.text('Observing Alpha'), findsOneWidget);
      expect(find.text('Open Tabs'), findsOneWidget);
      expect(find.text('Persisted Context'), findsOneWidget);

      // Typed TabRecord / AgentContext values reach the surface.
      expect(find.text('Shell'), findsOneWidget);
      expect(find.text('Notes'), findsOneWidget);
      expect(find.textContaining('App: shell  ·  Tab:'), findsOneWidget);
      expect(find.text('The agent remembers the deploy checklist.'), findsOneWidget);
      expect(find.textContaining('Last updated:'), findsOneWidget);

      // The composed world snapshot is rendered from the real runtime endpoint.
      expect(find.text('World Status'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Status: active')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Model: gpt-4o')), findsOneWidget);
      expect(find.textContaining('Notes: 2'), findsOneWidget);
      expect(find.textContaining('Apps: 3 of 4 enabled'), findsOneWidget);
      expect(find.text('Reviewed the deploy checklist'), findsOneWidget);

      // Core agent configuration is read from the same runtime snapshot —
      // no new endpoint and no client-invented default or toggle. Visibility
      // describes the agent's context, not this owner-facing observer.
      expect(find.text('Agent configuration'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Backup model: gpt-4o-mini')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('Visible to agent: Notes: shown  ·  '
            'Diary: hidden  ·  Time: shown  ·  Context window: hidden')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('Past-action budget: Up to 12 excerpts; '
            'agent can change the limit')),
        findsOneWidget,
      );

      // Memory is composed from the agent's real notes and diary tiers, plus
      // the backend's truncated past-action excerpts from the runtime snapshot.
      // None of them is invented from the snapshot's counts.
      expect(find.text('Memory'), findsOneWidget);
      expect(find.text('Deploy checklist'), findsOneWidget);
      expect(find.text('Deployed to staging'), findsOneWidget);
      expect(find.text('Past actions'), findsOneWidget);
      expect(find.text('Reviewed the deploy checklist'), findsOneWidget);
      expect(find.textContaining('truncated excerpt'), findsOneWidget);

      // Time & Alarms renders the real clock config and the owner-scoped
      // alarms list — no ticking clock, no countdown and no cancel control.
      expect(find.text('Time & Alarms'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Real epoch: 26 Nov 2026, 08:00:00 UTC')),
        findsOneWidget,
      );
      expect(find.text('2× real time'), findsOneWidget);
      expect(find.text('Standup'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Alarm Standup.*read only')),
        findsOneWidget,
      );

      // Installed Capabilities composes the agent's real installation rows
      // with the global catalog, showing enablement and the only permission
      // hints the backend exposes. Effective scopes are named as unavailable.
      expect(find.text('Installed Capabilities'), findsOneWidget);
      // Installed names also appear once in the capability shelf below.
      expect(find.text('Notes Capability'), findsNWidgets(2));
      expect(find.text('Shell Capability'), findsNWidgets(2));
      expect(find.text('1 of 2 installed apps enabled'), findsOneWidget);
      expect(find.textContaining('Confirmation: required'), findsOneWidget);
      expect(find.textContaining('Timeout: 30s'), findsOneWidget);
      expect(find.textContaining('no backend permission API'), findsOneWidget);

      // The stable capability shelf adds catalog-only capabilities with the
      // reason each is present or absent for this agent, read only.
      expect(find.text('Capability Shelf'), findsOneWidget);
      expect(find.text('Calendar Capability'), findsOneWidget);
      expect(find.text('Legacy Capability'), findsOneWidget);
      expect(find.text('Enabled apps: 1'), findsOneWidget);
      expect(find.text('Disabled apps: 1'), findsOneWidget);
      expect(find.text('Available apps: 1'), findsOneWidget);
      expect(find.text('Unavailable apps: 1'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
            RegExp('Capability Calendar Capability.*Available.*read only')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
            RegExp('Capability Legacy Capability.*Unavailable.*read only')),
        findsOneWidget,
      );
      expect(find.textContaining('no backend capability API'), findsOneWidget);

      // Only the selected agent's panes were fetched; the other agent's were
      // not. Each pane reads its own endpoint via a typed service, never a
      // hand-rolled request.
      expect(fake.callCount('GET', '/agents/a1/tabs'), 1);
      expect(fake.callCount('GET', '/agents/a1/context'), 1);
      expect(fake.callCount('GET', '/agents/a1/runtime'), 1);
      expect(fake.wasCalled('GET', '/agents/a1/alarms'), isTrue);
      expect(fake.callCount('GET', '/agents/a1/notes'), 1);
      expect(fake.callCount('GET', '/agents/a1/diary'), 1);
      expect(fake.callCount('GET', '/time/config'), 1);
      expect(fake.callCount('GET', '/agents/a1/apps'), 1);
      expect(fake.callCount('GET', '/apps/all'), 1);
      expect(fake.wasCalled('GET', '/agents/b2/tabs'), isFalse);
      expect(fake.wasCalled('GET', '/agents/b2/context'), isFalse);
      expect(fake.wasCalled('GET', '/agents/b2/runtime'), isFalse);
      expect(fake.wasCalled('GET', '/agents/b2/notes'), isFalse);
      expect(fake.wasCalled('GET', '/agents/b2/diary'), isFalse);
      expect(fake.wasCalled('GET', '/agents/b2/apps'), isFalse);

      // Every read went through ApiClient: bearer header present, no request
      // body, no mutating verb and no credential field on the wire.
      final reads = fake.requests.where((r) => <String>[
            '/agents/a1/tabs',
            '/agents/a1/context',
            '/agents/a1/notes',
            '/agents/a1/diary',
            '/time/config',
            '/agents/a1/apps',
            '/apps/all',
          ].contains(r.url.path));
      expect(reads.length, 7);
      for (final request in reads) {
        expect(request.method, 'GET');
        expect(request.headers['Authorization'], 'Bearer test-jwt');
        expect((request as http.Request).body, isEmpty);
      }
    });
  });

  testWidgets('renders stored config from the real installation snapshot',
      (tester) async {
    // The backend already returns each installation's config JSON. Change only
    // that one snapshot; no endpoint, service or client default is added.
    fake.jsonGet('/agents/a1/apps', <dynamic>[
      <String, dynamic>{
        'id': 1,
        'agent_id': 'a1',
        'app_id': 'notes_cap',
        'is_enabled': true,
        'config': '{"max_rows":30,"legacy_flag":true}',
        'installed_at': '2026-11-25T10:30:45Z',
      },
    ]);

    await withFakeHttp(fake, () async {
      await start(tester);

      // Real values reach the surface, labelled by the backend schema where
      // one exists and by the raw key where the descriptor does not declare it.
      expect(find.text('· Max rows: 30'), findsOneWidget);
      expect(find.text('· legacy_flag: true'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Stored setting Max rows: 30, read only')),
        findsOneWidget,
      );

      // One typed installation read, no new endpoint and no mutation.
      expect(fake.callCount('GET', '/agents/a1/apps'), 1);
      expect(fake.requests.every((r) => r.method == 'GET'), isTrue);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(Switch), findsNothing);
    });
  });

  testWidgets('observes tabs without direct tab or command controls', (tester) async {
    await withFakeHttp(fake, () async {
      await start(tester);

      // The agent picker is a read selector, not a control plane. There are no
      // buttons, text fields or toggles that could open/execute/close a tab or
      // send a command, and no persistence toggle on a tab row.
      // The only buttons lead elsewhere: what the agent did, and writing to
      // it as yourself.
      expect(find.byType(IconButton), findsNWidgets(2));
      expect(find.byTooltip('History'), findsOneWidget);
      expect(find.byTooltip('Write as yourself'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.byType(Switch), findsNothing);
      expect(find.textContaining('Close tab'), findsNothing);
      expect(find.textContaining('Execute'), findsNothing);
      expect(find.textContaining('Send command'), findsNothing);
      expect(find.byTooltip('Open tab'), findsNothing);
      expect(find.byTooltip('Close tab'), findsNothing);

      // Only reads; the persistence PATCH endpoint is never touched.
      expect(fake.requests.every((r) => r.method == 'GET'), isTrue);
      expect(fake.wasCalled('PATCH', '/tabs/t1/persist'), isFalse);
    });
  });

  testWidgets('shows honest empty states when the backend has nothing',
      (tester) async {
    fake.jsonGet('/agents/a1/tabs', <dynamic>[]);
    fake.jsonGet('/agents/a1/context', {'context': '', 'last_updated': null});

    await withFakeHttp(fake, () async {
      await start(tester);

      expect(find.text('No open tabs'), findsOneWidget);
      expect(find.text('No persisted context'), findsOneWidget);
      expect(find.text('Shell'), findsNothing);
    });
  });

  testWidgets('each pane retries independently after a failed load',
      (tester) async {
    var tabsShouldFail = true;
    var contextShouldFail = true;
    fake.handle('GET', '/agents/a1/tabs', (_) async => tabsShouldFail
        ? FakeHttp.json(500, {'detail': 'tabs down'})
        : FakeHttp.json(200, <dynamic>[
            {
              'tab_id': 't1',
              'app_id': 'shell',
              'tab_label': 'Shell',
              'is_persistent': true,
            },
          ]));
    fake.handle('GET', '/agents/a1/context', (_) async => contextShouldFail
        ? FakeHttp.json(500, {'detail': 'context down'})
        : FakeHttp.json(200, {
            'context': 'Recovered context',
            'last_updated': '2026-11-25T10:30:45Z',
          }));

    await withFakeHttp(fake, () async {
      await start(tester);

      // Both panes expose a functional error state with their own Retry.
      expect(find.byType(ErrorWithRetry), findsNWidgets(2));
      expect(find.textContaining('tabs down'), findsOneWidget);
      expect(find.textContaining('context down'), findsOneWidget);

      tabsShouldFail = false;
      contextShouldFail = false;

      // Retrying the tabs pane must not reset or duplicate the context guard.
      // The composed world is taller, so scroll each retry into view first.
      await tester.ensureVisible(find.text('Retry').first);
      await tester.tap(find.text('Retry').first);
      await pumpSettled(tester);
      expect(find.text('Shell'), findsOneWidget);
      expect(find.byType(ErrorWithRetry), findsOneWidget);
      expect(fake.callCount('GET', '/agents/a1/context'), 1);

      await tester.ensureVisible(find.text('Retry'));
      await tester.tap(find.text('Retry'));
      await pumpSettled(tester);
      expect(find.text('Recovered context'), findsOneWidget);
      expect(find.byType(ErrorWithRetry), findsNothing);
      expect(fake.callCount('GET', '/agents/a1/tabs'), 2);
      expect(fake.callCount('GET', '/agents/a1/context'), 2);
    });
  });

  testWidgets('switching agent reloads both panes and drops stale results',
      (tester) async {
    final tabsGate = Completer<http.StreamedResponse>();
    final contextGate = Completer<http.StreamedResponse>();
    fake.handle('GET', '/agents/a1/tabs', (_) => tabsGate.future);
    fake.handle('GET', '/agents/a1/context', (_) => contextGate.future);

    await withFakeHttp(fake, () async {
      await start(tester, initialAgentId: 'a1');
      expect(find.byType(LoadingIndicator), findsNWidgets(2));

      // Hand off to the second agent while the first one's requests are slow.
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Bravo (b2)').last);
      await pumpSettled(tester);

      expect(find.text('Calendar'), findsOneWidget);
      expect(find.text('Bravo context'), findsOneWidget);
      expect(find.byType(LoadingIndicator), findsNothing);

      // Late responses for the previously selected agent must not overwrite
      // the freshly loaded panes.
      tabsGate.complete(FakeHttp.json(200, <dynamic>[
        {'tab_id': 't1', 'app_id': 'shell', 'tab_label': 'Shell', 'is_persistent': true},
      ]));
      contextGate.complete(FakeHttp.json(200, {'context': 'Stale Alpha context', 'last_updated': null}));
      await pumpSettled(tester);

      expect(find.text('Calendar'), findsOneWidget);
      expect(find.text('Bravo context'), findsOneWidget);
      expect(find.text('Shell'), findsNothing);
      expect(find.text('Stale Alpha context'), findsNothing);
    });
  });

  testWidgets('shows the empty state when no agents are configured',
      (tester) async {
    await withFakeHttp(fake, () async {
      await start(tester, agents: <AgentRecord>[]);

      expect(find.text('No agents configured'), findsOneWidget);
      expect(find.text('Open Tabs'), findsNothing);
      expect(fake.requests, isEmpty);
    });
  });

  testWidgets('marks panes with no backend API as explicitly unavailable',
      (tester) async {
    await withFakeHttp(fake, () async {
      await start(tester);

      // The backend has no run/event stream, no approval API and no per-tab
      // interface API. Those panes are named and explained, not fabricated and
      // not silently omitted.
      expect(
        find.text('Live model tokens — unavailable: run events report inference phases.'),
        findsOneWidget,
      );
      expect(
        find.text('Run history across restarts — unavailable: event replay is in memory.'),
        findsOneWidget,
      );
      expect(
        find.text('Approvals / confirmations — unavailable: no backend approval API.'),
        findsOneWidget,
      );
      expect(
        find.text('Per-tab interface / tab content — unavailable: no backend '
            'interface API (Open Tabs lists metadata only).'),
        findsOneWidget,
      );
      expect(
        find.text('See Run activity for the latest run'),
        findsOneWidget,
      );
      // App-contributed and tool-observation panes are also absent from the
      // backend, so the composed world names them rather than dropping them.
      expect(
        find.text('App-contributed tasks and progress — unavailable: '
            'no backend surface API.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Tool-call detail (parameters, results, errors, '
            'retries) — unavailable:'),
        findsOneWidget,
      );

      // Past actions are shown honestly as backend-truncated excerpts, never
      // as a complete replayable history.
      expect(find.textContaining('truncated by backend'), findsWidgets);
    });
  });

  testWidgets('status pane retries independently and drops a stale snapshot',
      (tester) async {
    final runtimeGate = Completer<http.StreamedResponse>();
    var shouldFail = true;
    fake.handle('GET', '/agents/a1/runtime', (_) {
      if (shouldFail) {
        return Future.value(FakeHttp.json(500, {'detail': 'runtime down'}));
      }
      return runtimeGate.future;
    });

    await withFakeHttp(fake, () async {
      await start(tester);

      // One failed runtime read affects both consumers of that snapshot:
      // World Status and the past-actions memory tier. Tabs, context and the
      // other memory tiers are unaffected.
      expect(find.byType(ErrorWithRetry), findsNWidgets(2));
      expect(find.textContaining('runtime down'), findsNWidgets(2));
      expect(find.text('Shell'), findsOneWidget);
      expect(find.text('Deployed to staging'), findsOneWidget);

      shouldFail = false;
      await tester.ensureVisible(find.text('Retry').first);
      await tester.tap(find.text('Retry').first);
      await pumpSettled(tester);
      expect(find.byType(ErrorWithRetry), findsNothing);
      expect(
        find.bySemanticsLabel(RegExp('Loading world status')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('Loading past actions')),
        findsOneWidget,
      );

      // Switch agents while the retried a1 snapshot is still in flight. The
      // retry above scrolled the tall composed world, so bring the picker back
      // into view first.
      await tester.ensureVisible(find.byType(DropdownButtonFormField<String>));
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Bravo (b2)').last);
      await pumpSettled(tester);
      expect(find.bySemanticsLabel(RegExp('Status: idle')), findsOneWidget);

      // The late a1 response must not overwrite b2's freshly loaded status.
      runtimeGate.complete(FakeHttp.json(200, <String, dynamic>{
        'agent': <String, dynamic>{
          'agent_id': 'a1',
          'name': 'Alpha',
          'status': 'active',
        },
        'notes_count': 99,
      }));
      await pumpSettled(tester);
      expect(find.bySemanticsLabel(RegExp('Status: idle')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Status: active')), findsNothing);
      expect(find.textContaining('Notes: 99'), findsNothing);
    });
  });

  testWidgets('memory tiers fail and retry independently through their typed services',
      (tester) async {
    var notesShouldFail = true;
    fake.handle('GET', '/agents/a1/notes', (_) async => notesShouldFail
        ? FakeHttp.json(500, {'detail': 'notes down'})
        : FakeHttp.json(200, <String, dynamic>{
            'notes': <dynamic>[
              <String, dynamic>{
                'note_id': 'n9',
                'title': 'Recovered note',
                'content': 'Back online',
              },
            ],
          }));

    await withFakeHttp(fake, () async {
      await start(tester);

      // The diary tier succeeded on its own; one failed tier does not blank
      // the other and does not add a second error to the world.
      expect(find.textContaining('notes down'), findsOneWidget);
      expect(find.text('Deployed to staging'), findsOneWidget);
      expect(find.byType(ErrorWithRetry), findsOneWidget);

      notesShouldFail = false;
      await tester.ensureVisible(find.text('Retry'));
      await tester.tap(find.text('Retry'));
      await pumpSettled(tester);

      expect(find.text('Recovered note'), findsOneWidget);
      expect(find.text('Deployed to staging'), findsOneWidget);
      expect(find.byType(ErrorWithRetry), findsNothing);
      expect(fake.callCount('GET', '/agents/a1/notes'), 2);
      expect(fake.callCount('GET', '/agents/a1/diary'), 1);
    });
  });

  testWidgets('time and alarms sections fail and retry independently',
      (tester) async {
    var timeShouldFail = true;
    var alarmsShouldFail = true;
    fake.handle('GET', '/time/config', (_) async => timeShouldFail
        ? FakeHttp.json(500, {'detail': 'clock down'})
        : FakeHttp.json(200, <String, dynamic>{
            'real_epoch': '2026-11-26T08:00:00Z',
            'agent_epoch': '2026-11-26T10:00:00Z',
            'ratio': 2.0,
          }));
    // RuntimeService also reads this route for its own alarm backfill and
    // swallows failures, so a broken alarm route must not blank World Status.
    fake.handle('GET', '/agents/a1/alarms', (_) async => alarmsShouldFail
        ? FakeHttp.json(500, {'detail': 'alarms down'})
        : FakeHttp.json(200, <String, dynamic>{
            'agent_id': 'a1',
            'alarms': <dynamic>[
              <String, dynamic>{
                'id': 'al9',
                'alarm_time': '2026-11-26T14:00:00Z',
                'message': 'Recovered alarm',
                'time_type': 'real',
              },
            ],
          }));

    await withFakeHttp(fake, () async {
      await start(tester);

      expect(find.byType(ErrorWithRetry), findsNWidgets(2));
      expect(find.textContaining('clock down'), findsOneWidget);
      expect(find.textContaining('alarms down'), findsOneWidget);
      // Healthy panes are unaffected by either failure.
      expect(find.text('Shell'), findsOneWidget);
      expect(find.text('World Status'), findsOneWidget);

      timeShouldFail = false;
      alarmsShouldFail = false;

      // The clock section is above the alarms section, so its Retry is first.
      await tester.ensureVisible(find.text('Retry').first);
      await tester.tap(find.text('Retry').first);
      await pumpSettled(tester);
      expect(find.text('2× real time'), findsOneWidget);
      expect(find.byType(ErrorWithRetry), findsOneWidget);
      expect(fake.callCount('GET', '/time/config'), 2);

      await tester.ensureVisible(find.text('Retry'));
      await tester.tap(find.text('Retry'));
      await pumpSettled(tester);
      expect(find.text('Recovered alarm'), findsOneWidget);
      expect(find.byType(ErrorWithRetry), findsNothing);
      // One initial pane read, then one retry. Runtime includes its own alarms.
      expect(fake.callCount('GET', '/agents/a1/alarms'), 2);
    });
  });

  testWidgets('capabilities snapshots fail and retry independently',
      (tester) async {
    var appsShouldFail = true;
    var catalogShouldFail = true;
    fake.handle('GET', '/agents/a1/apps', (_) async => appsShouldFail
        ? FakeHttp.json(500, {'detail': 'apps endpoint down'})
        : FakeHttp.json(200, <dynamic>[
            <String, dynamic>{
              'agent_id': 'a1',
              'app_id': 'notes',
              'is_enabled': true,
            },
          ]));
    fake.handle('GET', '/apps/all', (_) async => catalogShouldFail
        ? FakeHttp.json(500, {'detail': 'catalog endpoint down'})
        : FakeHttp.json(200, <dynamic>[
            <String, dynamic>{
              'app_id': 'notes',
              'name': 'Recovered Capability',
              'requires_confirmation': false,
              'timeout_seconds': 30,
            },
          ]));

    await withFakeHttp(fake, () async {
      await start(tester);

      // Only the capabilities pane is failing; the healthy panes are intact.
      expect(find.byType(ErrorWithRetry), findsNWidgets(2));
      expect(find.textContaining('apps endpoint down'), findsOneWidget);
      expect(find.textContaining('catalog endpoint down'), findsOneWidget);
      expect(find.text('Shell'), findsOneWidget);
      expect(find.text('World Status'), findsOneWidget);

      appsShouldFail = false;
      await tester.ensureVisible(find.text('Retry').first);
      await tester.tap(find.text('Retry').first);
      await pumpSettled(tester);

      // Installations recovered while the catalog is still down: the app id
      // is shown and the missing metadata is stated explicitly.
      expect(find.text('notes'), findsOneWidget);
      expect(find.textContaining('Catalog metadata unavailable'), findsOneWidget);
      expect(find.byType(ErrorWithRetry), findsOneWidget);

      catalogShouldFail = false;
      await tester.ensureVisible(find.text('Retry'));
      await tester.tap(find.text('Retry'));
      await pumpSettled(tester);

      // The recovered catalog name now appears in both the installed rows and
      // the shelf; neither pane invents a second app record.
      expect(find.text('Recovered Capability'), findsNWidgets(2));
      expect(find.byType(ErrorWithRetry), findsNothing);
      expect(fake.callCount('GET', '/agents/a1/apps'), 2);
      expect(fake.callCount('GET', '/apps/all'), 2);
    });
  });

  testWidgets('a late installed-apps response cannot overwrite the new agent',
      (tester) async {
    final appsGate = Completer<http.StreamedResponse>();
    fake.handle('GET', '/agents/a1/apps', (_) => appsGate.future);

    await withFakeHttp(fake, () async {
      await start(tester, initialAgentId: 'a1');

      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Bravo (b2)').last);
      await pumpSettled(tester);
      expect(find.text('No installed apps'), findsOneWidget);

      appsGate.complete(FakeHttp.json(200, <dynamic>[
        <String, dynamic>{
          'agent_id': 'a1',
          'app_id': 'notes',
          'is_enabled': true,
        },
      ]));
      await pumpSettled(tester);

      expect(find.text('No installed apps'), findsOneWidget);
      expect(find.text('notes'), findsNothing);
    });
  });

  testWidgets('the capability shelf reflects the selected agent, read only',
      (tester) async {
    await withFakeHttp(fake, () async {
      await start(tester, initialAgentId: 'a1');

      // a1 has two installations; the shelf annotates them and adds the two
      // catalog-only capabilities from the same real catalog snapshot.
      expect(
        find.bySemanticsLabel(
            RegExp('Capability Notes Capability.*Enabled.*read only')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
            RegExp('Capability Legacy Capability.*Unavailable.*read only')),
        findsOneWidget,
      );

      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Bravo (b2)').last);
      await pumpSettled(tester);

      // b2 has no installations, so the same catalog capabilities are now
      // available/unavailable: the shelf is agent-scoped, never a static list.
      expect(find.text('No installed apps'), findsOneWidget);
      expect(find.text('Enabled apps: 0'), findsOneWidget);
      expect(find.text('Disabled apps: 0'), findsOneWidget);
      expect(find.text('Available apps: 3'), findsOneWidget);
      expect(find.text('Unavailable apps: 1'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
            RegExp('Capability Notes Capability.*Available.*read only')),
        findsOneWidget,
      );
    });
  });

  testWidgets('projects declared config schemas through the real typed endpoint',
      (tester) async {
    await withFakeHttp(fake, () async {
      await start(tester);

      // Fields come from GET /apps/{id}/config-schema, not from a client form.
      expect(find.text('Declared settings:'), findsOneWidget);
      expect(
        find.textContaining('Max rows (integer · default: 20)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Allow external (boolean · required · options: yes, no)'),
        findsOneWidget,
      );
      expect(find.text('No config fields declared by this app.'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
            RegExp('Declared setting Max rows.*default: 20.*read only')),
        findsOneWidget,
      );

      // Two authenticated GETs through ApiClient, one per installation, with
      // no request body — the world still performs reads only.
      expect(fake.callCount('GET', '/apps/notes_cap/config-schema'), 1);
      expect(fake.callCount('GET', '/apps/shell_cap/config-schema'), 1);
      final reads = fake.requests
          .where((r) => r.url.path.endsWith('/config-schema'))
          .toList();
      expect(reads.length, 2);
      for (final request in reads) {
        expect(request.method, 'GET');
        expect(request.headers['Authorization'], 'Bearer test-jwt');
        expect((request as http.Request).body, isEmpty);
      }

      // Rendering a schema must not add an edit/save/toggle affordance.
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(Switch), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.text('Save'), findsNothing);
    });
  });

  testWidgets('a failed config-schema read is named without hiding installations',
      (tester) async {
    fake.handle('GET', '/apps/notes_cap/config-schema', (_) async =>
        FakeHttp.json(500, {'detail': 'schema endpoint down'}));

    await withFakeHttp(fake, () async {
      await start(tester);

      // The failed surface is stated in place; the installation rows and the
      // other app's successful schema remain visible.
      expect(find.textContaining('Declared settings unavailable:'), findsOneWidget);
      expect(find.textContaining('schema endpoint down'), findsOneWidget);
      expect(find.text('Notes Capability'), findsNWidgets(2));
      expect(
        find.textContaining('Allow external (boolean · required'),
        findsNothing,
      );
      expect(find.byType(ErrorWithRetry), findsNothing);
    });
  });

  testWidgets('a late config-schema response cannot overwrite the new agent',
      (tester) async {
    final schemaGate = Completer<http.StreamedResponse>();
    fake.handle('GET', '/apps/notes_cap/config-schema', (_) => schemaGate.future);

    await withFakeHttp(fake, () async {
      await start(tester, initialAgentId: 'a1');

      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Bravo (b2)').last);
      await pumpSettled(tester);
      expect(find.text('No installed apps'), findsOneWidget);

      schemaGate.complete(FakeHttp.json(200, <String, dynamic>{
        'app_id': 'notes_cap',
        'config_schema': <dynamic>[
          <String, dynamic>{
            'name': 'max_rows',
            'label': 'Max rows',
            'default': 99,
          },
        ],
      }));
      await pumpSettled(tester);

      expect(find.text('No installed apps'), findsOneWidget);
      expect(find.text('Max rows'), findsNothing);
      expect(find.textContaining('default: 99'), findsNothing);
    });
  });

  testWidgets('a late alarms response cannot overwrite the new agent',
      (tester) async {
    final alarmsGate = Completer<http.StreamedResponse>();
    fake.handle('GET', '/agents/a1/alarms', (_) => alarmsGate.future);

    await withFakeHttp(fake, () async {
      await start(tester, initialAgentId: 'a1');

      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Bravo (b2)').last);
      await pumpSettled(tester);
      expect(find.text('No alarms'), findsOneWidget);

      alarmsGate.complete(FakeHttp.json(200, <String, dynamic>{
        'agent_id': 'a1',
        'alarms': <dynamic>[
          <String, dynamic>{
            'id': 'al1',
            'alarm_time': '2026-11-26T09:00:00Z',
            'message': 'Standup',
          },
        ],
      }));
      await pumpSettled(tester);

      expect(find.text('No alarms'), findsOneWidget);
      expect(find.text('Standup'), findsNothing);
    });
  });
}
