import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// The per-agent field-edit dialogs live on SettingsScreen (the AgentsTab
/// action chips only forward callbacks). This suite drives the full shell with
/// in-memory HTTP so the real PUT/GET contract — payload, optimistic update,
/// validation guards and error rollback — is locked without a socket.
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

  Map<String, dynamic> agentJson(String id, String name,
          {int contextWindow = 4096, int maxPastActions = 7}) =>
      {
        'id': 1,
        'agent_id': id,
        'name': name,
        'status': 'active',
        'context_window': contextWindow,
        'max_past_actions': maxPastActions,
      };

  Map<String, dynamic> diaryEntry(String date, String content) => {
        'date': date,
        'content': content,
        'updated_at': '2026-11-19T10:00:00Z',
      };

  void registerBaseRoutes() {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[agentJson('a1', 'Alpha')]);
    fake.jsonGet('/apps/all', <dynamic>[]);
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  /// Boots the Settings shell, switches to Agents and expands Alpha so its
  /// action chips (CW / Past Actions / Diary) are tappable.
  Future<void> openAgentDetail(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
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
    });
  }

  Future<void> tapChip(WidgetTester tester, String label) async {
    final chip = find.widgetWithText(ActionChip, label);
    await tester.ensureVisible(chip);
    await settle(tester);
    await tester.tap(chip);
    await settle(tester);
  }

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );

  group('Context Window edit dialog', () {
    testWidgets('a valid value PUTs the field, updates the record locally and '
        'confirms', (tester) async {
      registerBaseRoutes();
      fake.jsonPut('/agents/a1', agentJson('a1', 'Alpha', contextWindow: 8192));
      await openAgentDetail(tester);

      await tapChip(tester, 'CW');
      expect(find.text('Edit Context Window — a1'), findsOneWidget);

      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Context Window'), '8192');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await settle(tester);
      });

      expect(fake.callCount('PUT', '/agents/a1'), 1);
      final put = fake.requests.firstWhere((r) => r.method == 'PUT');
      expect(put.url.path, '/agents/a1');

      expect(find.text('Context window updated'), findsOneWidget);
      // The optimistic record update is reflected in the expanded field.
      expect(find.text('8192'), findsOneWidget);
    });

    testWidgets('a non-numeric value issues no request and keeps the dialog '
        'open', (tester) async {
      registerBaseRoutes();
      await openAgentDetail(tester);

      await tapChip(tester, 'CW');
      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Context Window'), 'not-a-number');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await settle(tester);
      });

      expect(fake.callCount('PUT', '/agents/a1'), 0);
      expect(find.text('Edit Context Window — a1'), findsOneWidget);
      expect(find.text('Context window updated'), findsNothing);
    });
  });

  group('Past Actions edit dialog', () {
    testWidgets('a value of at least 3 PUTs the field and confirms',
        (tester) async {
      registerBaseRoutes();
      fake.jsonPut('/agents/a1', agentJson('a1', 'Alpha', maxPastActions: 12));
      await openAgentDetail(tester);

      await tapChip(tester, 'Past Actions');
      expect(find.text('Edit Past Actions Limit — a1'), findsOneWidget);

      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Past Actions (min 3)'), '12');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await settle(tester);
      });

      expect(fake.callCount('PUT', '/agents/a1'), 1);
      expect(find.text('Past actions limit updated'), findsOneWidget);
      expect(find.text('12'), findsOneWidget);
    });

    testWidgets('a value below 3 is rejected without a request (silent guard)',
        (tester) async {
      registerBaseRoutes();
      await openAgentDetail(tester);

      await tapChip(tester, 'Past Actions');
      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Past Actions (min 3)'), '2');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await settle(tester);
      });

      expect(fake.callCount('PUT', '/agents/a1'), 0);
      expect(find.text('Edit Past Actions Limit — a1'), findsOneWidget);
      expect(find.text('Past actions limit updated'), findsNothing);
      // NOTE: the guard returns silently — no inline error is shown. See
      // UX-REVIEW.md "Invalid past-actions value is rejected silently".
      expect(find.textContaining('min 3'), findsWidgets);
    });

    testWidgets('a failed PUT rolls the optimistic value back and shows the '
        'error', (tester) async {
      registerBaseRoutes();
      fake.jsonPut('/agents/a1', {'detail': 'nope'}, statusCode: 500);
      await openAgentDetail(tester);

      await tapChip(tester, 'Past Actions');
      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Past Actions (min 3)'), '20');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await settle(tester);
      });

      expect(fake.callCount('PUT', '/agents/a1'), 1);
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
      // The dialog stays open with the attempted value while the row behind
      // it is rolled back to the seeded value.
      expect(find.text('Edit Past Actions Limit — a1'), findsOneWidget);
      expect(find.text('20'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
    });
  });

  group('Agent Diary view', () {
    /// The Diary chip navigates to the Diary tab focused on the agent (no
    /// dialog). The transit tabs fetch on mount while the tab animation passes
    /// through them; the assertions below only concern the diary fetch.
    void stubTransitTabs() {
      fake.jsonGet('/agents/a1/notes', {'notes': <dynamic>[]});
      fake.jsonGet('/agents/a1/tabs', <dynamic>[]);
    }

    testWidgets('fetches the diary and renders each entry date and content',
        (tester) async {
      registerBaseRoutes();
      stubTransitTabs();
      fake.jsonGet('/agents/a1/diary', {
        'entries': [
          diaryEntry('2026-11-18', 'Fixed the router.'),
          diaryEntry('2026-11-19', 'Added a fallback.'),
        ],
      });
      await openAgentDetail(tester);

      await withFakeHttp(fake, () async {
        await tapChip(tester, 'Diary');
      });

      expect(fake.callCount('GET', '/agents/a1/diary'), 1);
      expect(find.text('Alpha (a1)'), findsOneWidget);
      expect(find.text('2026-11-18'), findsOneWidget);
      expect(find.text('Fixed the router.'), findsOneWidget);
      expect(find.text('2026-11-19'), findsOneWidget);
      expect(find.text('Added a fallback.'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('an empty diary renders the empty state', (tester) async {
      registerBaseRoutes();
      stubTransitTabs();
      fake.jsonGet('/agents/a1/diary', {'entries': <dynamic>[]});
      await openAgentDetail(tester);

      await withFakeHttp(fake, () async {
        await tapChip(tester, 'Diary');
      });

      expect(find.text('Alpha (a1)'), findsOneWidget);
      expect(find.text('No diary entries'), findsOneWidget);
    });

    testWidgets('a malformed payload (no entries key) falls back to the empty '
        'state', (tester) async {
      registerBaseRoutes();
      stubTransitTabs();
      fake.jsonGet('/agents/a1/diary', <String, dynamic>{});
      await openAgentDetail(tester);

      await withFakeHttp(fake, () async {
        await tapChip(tester, 'Diary');
      });

      expect(find.text('Alpha (a1)'), findsOneWidget);
      expect(find.text('No diary entries'), findsOneWidget);
    });

    testWidgets('a failed fetch shows the empty state and opens no dialog',
        (tester) async {
      registerBaseRoutes();
      stubTransitTabs();
      fake.jsonGet('/agents/a1/diary', {'detail': 'boom'}, statusCode: 500);
      await openAgentDetail(tester);

      await withFakeHttp(fake, () async {
        await tapChip(tester, 'Diary');
      });

      expect(fake.callCount('GET', '/agents/a1/diary'), 1);
      expect(find.text('No diary entries'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
