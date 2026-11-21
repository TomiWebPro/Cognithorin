import 'dart:async';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Locks the Settings -> Agents -> "Diary" action-chip flow end to end.
///
/// `agents_tab_test.dart` only asserts that the chip fires a callback carrying
/// the agent id. The merged flow navigates instead of opening a dialog: the
/// chip calls `SettingsScreen._openAgentSection(agentId, 'diary')`, which
/// focuses that agent and animates to the Diary tab, where `DiaryTab` issues
/// `GET /agents/{id}/diary` and renders the entries inline (or its empty
/// state on failure). These tests drive that whole path through the real
/// [SettingsScreen] with all traffic on the in-memory [FakeHttp], so the flow
/// stays hermetic and socket-free.
class FakeBackend extends BackendConnectionService {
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

Map<String, dynamic> _agentJson(String id, String name) => {
      'id': 1,
      'agent_id': id,
      'name': name,
      'status': 'active',
      'context_window': 4096,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late FakeBackend backend;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    backend = FakeBackend();
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  /// The chip sits near the bottom of a tall card; scroll it into view first
  /// so the tap lands (the same off-screen guard the AgentsTab tests use).
  Future<void> tapDiaryChip(WidgetTester tester) async {
    final finder = find.widgetWithText(ActionChip, 'Diary');
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
  }

  /// Seeds the three init lists with a single agent, opens Settings, switches
  /// to the Agents tab and expands the agent card so its action chips show.
  Future<void> openAgentDiaryChip(
    WidgetTester tester, {
    String agentId = 'agent-42',
    String agentName = 'Alpha',
  }) async {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[_agentJson(agentId, agentName)]);
    fake.jsonGet('/apps/all', <dynamic>[]);

    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            apiClient: apiClient,
            backendService: backend,
            onDisconnect: () {},
          ),
        ),
      );
      await settle(tester);
      await tester.tap(find.text('Agents'));
      await settle(tester);
      await tester.tap(find.byType(ExpansionTile).first);
      await settle(tester);
      expect(find.widgetWithText(ActionChip, 'Diary'), findsOneWidget);
    });
  }

  /// The Diary tab sits past the Apps/Notes tabs, which fetch on mount when
  /// the tab animation passes through them. Stub those so the flow stays
  /// hermetic; the assertions below only concern the diary fetch.
  void stubTransitTabs(String agentId) {
    fake.jsonGet('/agents/$agentId/notes', {'notes': <dynamic>[]});
    fake.jsonGet('/agents/$agentId/tabs', <dynamic>[]);
  }

  group('SettingsScreen agent diary view', () {
    testWidgets('tapping Diary navigates to the Diary tab and lists that '
        'agent\'s entries', (tester) async {
      stubTransitTabs('agent-42');
      fake.jsonGet('/agents/agent-42/diary', {
        'entries': [
          {'date': '2026-11-01', 'content': 'First note'},
          {'date': '2026-11-02', 'content': 'Second note'},
        ],
      });
      await openAgentDiaryChip(tester);

      await withFakeHttp(fake, () async {
        await tapDiaryChip(tester);
        await settle(tester);
      });

      // The request targets the tapped agent's id, not a hard-coded one, and
      // the Diary tab lands focused on that agent.
      expect(fake.callCount('GET', '/agents/agent-42/diary'), 1);
      expect(find.text('Alpha (agent-42)'), findsOneWidget);
      expect(find.text('Date filter (YYYY-MM-DD)'), findsOneWidget);
      expect(find.text('2026-11-01'), findsOneWidget);
      expect(find.text('First note'), findsOneWidget);
      expect(find.text('2026-11-02'), findsOneWidget);
      expect(find.text('Second note'), findsOneWidget);
      expect(find.text('No diary entries'), findsNothing);
    });

    testWidgets('a diary with no entries shows the empty state', (tester) async {
      stubTransitTabs('agent-42');
      fake.jsonGet('/agents/agent-42/diary', {'entries': <dynamic>[]});
      await openAgentDiaryChip(tester);

      await withFakeHttp(fake, () async {
        await tapDiaryChip(tester);
        await settle(tester);
      });

      expect(fake.callCount('GET', '/agents/agent-42/diary'), 1);
      expect(find.text('Alpha (agent-42)'), findsOneWidget);
      expect(find.text('No diary entries'), findsOneWidget);
    });

    testWidgets('a missing entries key is treated as an empty diary',
        (tester) async {
      // The backend normally sends `entries`, but a cached/shaped body without
      // it must not throw on the `as List<dynamic>?` cast path.
      stubTransitTabs('agent-42');
      fake.jsonGet('/agents/agent-42/diary', <String, dynamic>{});
      await openAgentDiaryChip(tester);

      await withFakeHttp(fake, () async {
        await tapDiaryChip(tester);
        await settle(tester);
      });

      expect(find.text('Alpha (agent-42)'), findsOneWidget);
      expect(find.text('No diary entries'), findsOneWidget);
    });

    testWidgets('a failed diary fetch shows the empty state and no dialog',
        (tester) async {
      stubTransitTabs('agent-42');
      fake.jsonGet(
        '/agents/agent-42/diary',
        {'detail': 'boom'},
        statusCode: 500,
      );
      await openAgentDiaryChip(tester);

      await withFakeHttp(fake, () async {
        await tapDiaryChip(tester);
        await settle(tester);
      });

      expect(fake.callCount('GET', '/agents/agent-42/diary'), 1);
      // The tab degrades to its empty state (same contract as the standalone
      // DiaryTab suite); no dialog opens and nothing throws.
      expect(find.text('No diary entries'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('navigating back to Agents shows the agent list again',
        (tester) async {
      stubTransitTabs('agent-42');
      fake.jsonGet('/agents/agent-42/diary', {
        'entries': [
          {'date': '2026-11-01', 'content': 'First note'},
        ],
      });
      await openAgentDiaryChip(tester);

      await withFakeHttp(fake, () async {
        await tapDiaryChip(tester);
        await settle(tester);
        expect(find.text('First note'), findsOneWidget);

        await tester.tap(find.text('Agents'));
        await settle(tester);
      });

      expect(find.text('Alpha (agent-42)'), findsNothing);
      expect(find.text('First note'), findsNothing);
    });

    testWidgets('a diary fetch that settles after the screen is disposed '
        'is dropped silently', (tester) async {
      stubTransitTabs('agent-42');
      final gate = Completer<http.StreamedResponse>();
      fake.handle('GET', '/agents/agent-42/diary', (_) => gate.future);
      await openAgentDiaryChip(tester);

      await withFakeHttp(fake, () async {
        await tapDiaryChip(tester);
        await settle(tester);
      });
      expect(fake.callCount('GET', '/agents/agent-42/diary'), 1);
      expect(find.text('First note'), findsNothing);

      // Leave Settings before the backend answers.
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();

      gate.complete(FakeHttp.json(200, {
        'entries': [
          {'date': '2026-11-01', 'content': 'Late note'},
        ],
      }));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();

      // The late response lands on a disposed tree: nothing renders, nothing
      // throws.
      expect(find.text('Late note'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
