import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// The five feature switches and the pause/resume switch live on [AgentsTab],
/// but *all* of their state lives on [SettingsScreen._updateAgentField]. The
/// pure-widget suite (`agents_tab_test.dart`) only records the callback payload,
/// so it cannot see the real coordinator rebuild the AgentRecord, PUT the exact
/// API field, or roll the switch back when the write fails. This suite drives
/// the full shell with in-memory HTTP so that end-to-end contract is locked
/// without a socket or a platform channel.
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

  /// Only the pause/resume switch sets [Switch.activeTrackColor].
  Finder pauseToggleFinder() =>
      find.byWidgetPredicate((w) => w is Switch && w.activeTrackColor != null);

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await settle(tester);
    await tester.tap(finder);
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
    String fieldValue(String label) {
      final row = find
          .ancestor(of: find.text(label), matching: find.byType(Row))
          .first;
      return tester
          .widget<Text>(
            find.descendant(of: row, matching: find.byType(Text)).last,
          )
          .data!;
    }

    expect(fieldValue('Context Window'), '4096');
    expect(fieldValue('Past Actions'), '7');
    expect(fieldValue('Primary Model'), 'gpt-4o');
    expect(fieldValue('Backup Model'), 'claude-3');
  }

  group('feature switches through the real coordinator', () {
    // label -> {API field, value before, value the tap must send}.
    const toggles = <(String, String, bool, bool)>[
      ('Notes Tab', 'show_notes', true, false),
      ('CW Tab', 'show_context_window', true, false),
      ('Diary Tab', 'show_diary', true, false),
      ('Time Tab', 'show_time', true, false),
      ('Agent Edit PA', 'agent_can_change_max_past_actions', false, true),
    ];

    for (final (label, field, initial, expected) in toggles) {
      testWidgets(
        '$label PUTs only {$field: $expected} and flips optimistically',
        (tester) async {
          registerBaseRoutes();
          fake.jsonPut('/agents/a1', agentJson());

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

    testWidgets('a failed PUT rolls the switch back and shows the API error', (
      tester,
    ) async {
      registerBaseRoutes();
      fake.jsonPut('/agents/a1', {'detail': 'nope'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await openAgentDetail(tester);

        final finder = toggleFinder('Notes Tab');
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

  group('pause/resume through the real coordinator', () {
    testWidgets(
      'pausing an active agent PUTs status=paused and flips the row',
      (tester) async {
        registerBaseRoutes();
        fake.jsonPut('/agents/a1', agentJson(status: 'paused'));

        await withFakeHttp(fake, () async {
          await openAgentDetail(tester);

          expect(find.text('Pause Agent'), findsOneWidget);
          expect(tester.widget<Switch>(pauseToggleFinder()).value, isTrue);

          await tapVisible(tester, pauseToggleFinder());

          expect(fake.callCount('PUT', '/agents/a1'), 1);
          expect(putBody(), <String, dynamic>{'status': 'paused'});
          expect(find.text('Resume Agent'), findsOneWidget);
          expect(tester.widget<Switch>(pauseToggleFinder()).value, isFalse);
        });
      },
    );

    testWidgets('resuming a paused agent PUTs status=active', (tester) async {
      registerBaseRoutes();
      fake.jsonGet('/agents', <dynamic>[agentJson(status: 'paused')]);
      fake.jsonPut('/agents/a1', agentJson(status: 'active'));

      await withFakeHttp(fake, () async {
        await openAgentDetail(tester);

        expect(find.text('Resume Agent'), findsOneWidget);
        expect(tester.widget<Switch>(pauseToggleFinder()).value, isFalse);

        await tapVisible(tester, pauseToggleFinder());

        expect(fake.callCount('PUT', '/agents/a1'), 1);
        expect(putBody(), <String, dynamic>{'status': 'active'});
        expect(find.text('Pause Agent'), findsOneWidget);
        expect(tester.widget<Switch>(pauseToggleFinder()).value, isTrue);
      });
    });

    testWidgets('a rejected pause rolls the switch and label back', (
      tester,
    ) async {
      registerBaseRoutes();
      fake.jsonPut('/agents/a1', {'detail': 'denied'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await openAgentDetail(tester);

        await tapVisible(tester, pauseToggleFinder());

        expect(putBody(), <String, dynamic>{'status': 'paused'});
        expect(find.text('Pause Agent'), findsOneWidget);
        expect(tester.widget<Switch>(pauseToggleFinder()).value, isTrue);
        expect(find.textContaining('ApiException(500)'), findsOneWidget);
      });
    });
  });
}
