import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// The agent detail switches live on [AgentsTab], but *all* of their state
/// lives on [SettingsScreen._updateAgentField]. The pure-widget suite
/// (`agents_tab_test.dart`) only records the callback payload, so it cannot
/// see the real coordinator rebuild the AgentRecord, PUT the exact API field,
/// or roll the switch back when the write fails. This suite drives the full
/// shell with in-memory HTTP so that end-to-end contract is locked without a
/// socket or a platform channel.
///
/// Only `agent_can_change_max_past_actions` and `show_time` are real switches:
/// PUT /agents/{agent_id} silently ignores the other visibility flags, so the
/// merged tab renders `show_context_window` / `show_notes` / `show_diary` as
/// read-only values instead of switches that would snap back on reload. The
/// old binary pause switch is now a three-state (active/idle/paused) status
/// selector reaching every backend status.
class _FakeBackend extends BackendConnectionService {
  @override
  bool get isConnected => false;

  @override
  BackendInfo? get backendInfo => null;

  @override
  String? get currentUrl => null;

  @override
  String? get error => null;

  @override
  void startMonitoring() {}

  @override
  void stopMonitoring() {}

  @override
  Future<String?> autoDetect() async => null;
}

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  /// Distinct, non-default values for every field the coordinator copies. A
  /// regression that drops one of them while rebuilding the optimistic record
  /// must be caught by the "other fields unchanged" assertions below.
  Map<String, dynamic> agentJson({
    String status = 'active',
    bool agentCanChangeMaxPastActions = false,
    bool showContextWindow = true,
    bool showNotes = true,
    bool showDiary = true,
    bool showTime = true,
  }) => {
    'id': 1,
    'agent_id': 'a1',
    'name': 'Alpha',
    'status': status,
    'context_window': 4096,
    'max_past_actions': 7,
    'model_ref': 'gpt-4o',
    'backup_model_ref': 'claude-3',
    'agent_can_change_max_past_actions': agentCanChangeMaxPastActions,
    'show_context_window': showContextWindow,
    'show_notes': showNotes,
    'show_diary': showDiary,
    'show_time': showTime,
  };

  void registerBaseRoutes() {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[agentJson()]);
    fake.jsonGet('/apps/all', <dynamic>[]);
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  /// Boots the real shell, switches to Agents and expands Alpha.
  Future<void> openAgentDetail(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          apiClient: apiClient,
          backendService: _FakeBackend(),
          onDisconnect: () {},
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('Agents'));
    await settle(tester);
    await tester.tap(find.byType(ExpansionTile).first);
    await settle(tester);
  }

  Finder toggleFinder(String label) {
    final row = find
        .ancestor(of: find.text(label), matching: find.byType(Row))
        .first;
    return find.descendant(of: row, matching: find.byType(Switch));
  }

  /// The status control is a three-state dropdown, not a switch.
  Finder statusDropdown() => find.byWidgetPredicate(
        (w) => w is DropdownButton<String>,
      );

  String fieldValue(WidgetTester tester, String label) {
    final row = find
        .ancestor(of: find.text(label), matching: find.byType(Row))
        .first;
    return tester
        .widget<Text>(
          find.descendant(of: row, matching: find.byType(Text)).last,
        )
        .data!;
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await settle(tester);
    await tester.tap(finder);
    await settle(tester);
  }

  Future<void> selectStatus(WidgetTester tester, String itemLabel) async {
    await tapVisible(tester, statusDropdown());
    await tester.tap(find.text(itemLabel).last);
    await settle(tester);
  }

  Map<String, dynamic> putBody() {
    final request = fake.requests.lastWhere(
      (r) => r.method == 'PUT' && r.url.path == '/agents/a1',
    );
    return jsonDecode((request as http.Request).body) as Map<String, dynamic>;
  }

  /// The four value rows next to the switches. They must survive the
  /// optimistic AgentRecord rebuild byte-for-byte when a different field flips.
  void expectOtherFieldsUnchanged(WidgetTester tester) {
    expect(fieldValue(tester, 'Context Window'), '4096');
    expect(fieldValue(tester, 'Past Actions'), '7');
    expect(fieldValue(tester, 'Primary Model'), 'gpt-4o');
    expect(fieldValue(tester, 'Backup Model'), 'claude-3');
  }

  group('feature switches through the real coordinator', () {
    // label -> {API field, value before, value the tap must send, echoed
    // record}. Only the two flags the backend forwards on PUT are switches;
    // the rest render as read-only values (locked below). The coordinator
    // folds the PUT response back into the row, so the fake echoes the
    // toggled record exactly as the backend would persist it.
    const toggles = <(String, String, bool, bool)>[
      ('Time Tab', 'show_time', true, false),
      ('Agent Edit PA', 'agent_can_change_max_past_actions', false, true),
    ];

    for (final (label, field, initial, expected) in toggles) {
      testWidgets(
        '$label PUTs only {$field: $expected} and flips optimistically',
        (tester) async {
          registerBaseRoutes();
          fake.jsonPut(
            '/agents/a1',
            field == 'show_time'
                ? agentJson(showTime: expected)
                : agentJson(agentCanChangeMaxPastActions: expected),
          );

          await withFakeHttp(fake, () async {
            await openAgentDetail(tester);

            final finder = toggleFinder(label);
            expect(tester.widget<Switch>(finder).value, initial);

            await tapVisible(tester, finder);

            expect(fake.callCount('PUT', '/agents/a1'), 1);
            expect(putBody(), <String, dynamic>{field: expected});
            expect(tester.widget<Switch>(finder).value, expected);
            expectOtherFieldsUnchanged(tester);
          });
        },
      );
    }

    testWidgets('the router-ignored visibility flags render as read-only '
        'values and issue no PUT', (tester) async {
      registerBaseRoutes();
      fake.jsonPut('/agents/a1', agentJson());

      await withFakeHttp(fake, () async {
        await openAgentDetail(tester);

        // The merged labels show the backend state without pretending to be
        // editable: no switch lives in any of these rows.
        expect(fieldValue(tester, 'Context Window Tab'), 'On');
        expect(fieldValue(tester, 'Notes Tab'), 'On');
        expect(fieldValue(tester, 'Diary Tab'), 'On');
        expect(toggleFinder('Context Window Tab'), findsNothing);
        expect(toggleFinder('Notes Tab'), findsNothing);
        expect(toggleFinder('Diary Tab'), findsNothing);
        expect(find.text('CW Tab'), findsNothing);

        expect(fake.callCount('PUT', '/agents/a1'), 0);
      });
    });

    testWidgets('a failed PUT rolls the switch back and shows the API error', (
      tester,
    ) async {
      registerBaseRoutes();
      fake.jsonPut('/agents/a1', {'detail': 'nope'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await openAgentDetail(tester);

        final finder = toggleFinder('Time Tab');
        await tapVisible(tester, finder);

        expect(fake.callCount('PUT', '/agents/a1'), 1);
        // The optimistic flip is reverted to the original record, and the
        // failed write surfaces as an error snackbar (not a silent no-op).
        expect(tester.widget<Switch>(finder).value, isTrue);
        expect(find.textContaining('ApiException(500)'), findsOneWidget);
        expectOtherFieldsUnchanged(tester);
      });
    });
  });

  group('status selector through the real coordinator', () {
    testWidgets(
      'selecting idle PUTs status=idle and shows its hint',
      (tester) async {
        registerBaseRoutes();
        fake.jsonPut('/agents/a1', agentJson(status: 'idle'));

        await withFakeHttp(fake, () async {
          await openAgentDetail(tester);

          expect(
            tester.widget<DropdownButton<String>>(statusDropdown()).value,
            'active',
          );
          expect(find.text('Running normally'), findsOneWidget);

          await selectStatus(tester, 'Idle (sleep)');

          expect(fake.callCount('PUT', '/agents/a1'), 1);
          expect(putBody(), <String, dynamic>{'status': 'idle'});
          expect(
            tester.widget<DropdownButton<String>>(statusDropdown()).value,
            'idle',
          );
          expect(
            find.text('Sleeping — wakes automatically when an alarm fires'),
            findsOneWidget,
          );
        });
      },
    );

    testWidgets('resuming a paused agent PUTs status=active', (tester) async {
      registerBaseRoutes();
      fake.jsonGet('/agents', <dynamic>[agentJson(status: 'paused')]);
      fake.jsonPut('/agents/a1', agentJson(status: 'active'));

      await withFakeHttp(fake, () async {
        await openAgentDetail(tester);

        expect(
          tester.widget<DropdownButton<String>>(statusDropdown()).value,
          'paused',
        );
        expect(find.text('Stopped — will not run until resumed'), findsOneWidget);

        await selectStatus(tester, 'Active');

        expect(fake.callCount('PUT', '/agents/a1'), 1);
        expect(putBody(), <String, dynamic>{'status': 'active'});
        expect(
          tester.widget<DropdownButton<String>>(statusDropdown()).value,
          'active',
        );
        expect(find.text('Running normally'), findsOneWidget);
      });
    });

    testWidgets('a rejected status change rolls the selector back', (
      tester,
    ) async {
      registerBaseRoutes();
      fake.jsonPut('/agents/a1', {'detail': 'denied'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await openAgentDetail(tester);

        await selectStatus(tester, 'Paused');

        expect(putBody(), <String, dynamic>{'status': 'paused'});
        expect(
          tester.widget<DropdownButton<String>>(statusDropdown()).value,
          'active',
        );
        expect(find.text('Running normally'), findsOneWidget);
        expect(find.textContaining('ApiException(500)'), findsOneWidget);
      });
    });
  });
}
