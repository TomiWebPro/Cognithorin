import 'package:cognithor_frontend/dashboard/agent_card.dart';
import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/status_indicator.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// DashboardScreen only passes this through to SettingsScreen.
class _FakeBackend extends BackendConnectionService {}

/// A `/agents/runtime` row in the shape the backend actually returns. Kept
/// local to this file so the tests below drive the *real* JSON → fromJson →
/// RuntimeService → DashboardScreen → AgentCard path, rather than hand-build
/// an [AgentRuntime] the way `agent_card_test.dart` does.
Map<String, dynamic> _runtimeJson({
  required String id,
  required String name,
  String status = 'active',
  int contextWindow = 8192,
  int notesCount = 0,
  int diaryCount = 0,
  int alarmsCount = 0,
  int installedAppsCount = 0,
  int enabledAppsCount = 0,
}) =>
    {
      'agent': {
        'agent_id': id,
        'name': name,
        'status': status,
        'context_window': contextWindow,
      },
      'notes_count': notesCount,
      'diary_count': diaryCount,
      'alarms_count': alarmsCount,
      'installed_apps_count': installedAppsCount,
      'enabled_apps_count': enabledAppsCount,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late _FakeBackend backend;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    // The merged dashboard treats a missing token as no committed session
    // and drops the runtime fetch as stale; authenticate so data loads.
    apiClient.setToken('test-jwt');
    backend = _FakeBackend();
    // The cache is a singleton; clear it so every case exercises a fresh GET.
    DataCache.instance.invalidateAll();
    // Harmless empty responses for the dashboard's background settings
    // prefetch, so no case depends on a missing-route 404.
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> renderDashboard(
    WidgetTester tester,
    List<Map<String, dynamic>> runtimes,
  ) async {
    DataCache.instance.invalidateAll();
    fake.jsonGet('/agents/runtime', runtimes);
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: DashboardScreen(
            // A fresh key per render forces a new State (and a new _load),
            // so sequential renders in one test cannot reuse stale runtimes.
            key: UniqueKey(),
            apiClient: apiClient,
            backendService: backend,
            onDisconnect: () {},
          ),
        ),
      );
      await pumpSettled(tester);
    });
  }

  /// The status dot is the only [Container] with a circular [BoxDecoration]
  /// on a card (the badge and warning boxes use rounded rectangles instead).
  Finder dotInCard(int index) => find.descendant(
        of: find.byType(AgentCard).at(index),
        matching: find.byWidgetPredicate((w) =>
            w is Container &&
            (w.decoration as BoxDecoration?)?.shape == BoxShape.circle),
      );

  Color dotColor(WidgetTester tester, int index) =>
      (tester.widget<Container>(dotInCard(index)).decoration! as BoxDecoration)
          .color!;

  Color badgeColor(WidgetTester tester, String label) =>
      tester.widget<Text>(find.text(label)).style!.color!;

  group('Dashboard card rendering from backend JSON', () {
    testWidgets('renders the backend counters and context window on the card',
        (tester) async {
      await renderDashboard(tester, [
        _runtimeJson(
          id: 'a1',
          name: 'Alpha',
          notesCount: 3,
          diaryCount: 2,
          alarmsCount: 1,
          installedAppsCount: 4,
          enabledAppsCount: 2,
        ),
      ]);

      // The counters were parsed by RuntimeService from the GET response, not
      // injected directly into AgentCard.
      expect(fake.wasCalled('GET', '/agents/runtime'), isTrue);
      final card = find.byType(AgentCard);
      expect(card, findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('3')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('2')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('1')), findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('2/4')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('CW: 8192')),
        findsOneWidget,
      );
    });

    testWidgets('keeps each card\'s counters isolated to its own runtime',
        (tester) async {
      await renderDashboard(tester, [
        _runtimeJson(
          id: 'a1',
          name: 'Alpha',
          notesCount: 3,
          diaryCount: 2,
          alarmsCount: 1,
        ),
        _runtimeJson(
          id: 'b2',
          name: 'Bravo',
          notesCount: 7,
          diaryCount: 2,
          alarmsCount: 1,
        ),
      ]);

      expect(find.byType(AgentCard), findsNWidgets(2));
      final first = find.byType(AgentCard).at(0);
      final second = find.byType(AgentCard).at(1);
      expect(find.descendant(of: first, matching: find.text('3')), findsOneWidget);
      expect(find.descendant(of: first, matching: find.text('7')), findsNothing);
      expect(find.descendant(of: second, matching: find.text('7')), findsOneWidget);
      expect(find.descendant(of: second, matching: find.text('3')), findsNothing);
    });

    testWidgets('renders literal zero counters with the no-apps warning',
        (tester) async {
      await renderDashboard(tester, [
        _runtimeJson(id: 'a1', name: 'Alpha'),
      ]);

      final card = find.byType(AgentCard);
      // notes / diary / alarms each show a literal '0'; apps shows '0/0'.
      expect(
        find.descendant(of: card, matching: find.text('0')),
        findsNWidgets(3),
      );
      expect(
        find.descendant(of: card, matching: find.text('0/0')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card,
          matching: find.text('No apps installed — agent cannot execute commands'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('maps the backend status to themed, labelled tones',
        (tester) async {
      // The card no longer hardcodes green/red/orange/grey: each status maps
      // to a semantic StatusTone whose on*Container foreground is guaranteed
      // to contrast on its *Container fill, and the chip announces the status.
      final cases = <(String, String, StatusTone)>[
        ('active', 'Active', StatusTone.success),
        ('paused', 'Paused', StatusTone.danger),
        ('idle', 'Idle', StatusTone.warning),
        ('maintenance', 'maintenance', StatusTone.neutral),
      ];

      for (final (status, label, tone) in cases) {
        await renderDashboard(tester, [
          _runtimeJson(id: 'a1', name: 'Alpha', status: status),
        ]);

        final colors =
            Theme.of(tester.element(find.byType(AgentCard).first)).colorScheme;
        expect(dotColor(tester, 0), tone.style(colors).foreground,
            reason: 'status dot for $status');
        expect(badgeColor(tester, label), tone.style(colors).foreground,
            reason: 'badge for $status');
        expect(find.bySemanticsLabel('Status: $label'), findsOneWidget,
            reason: 'spoken status for $status');
      }

      // The pause/resume affordance is a status menu now: the button shows the
      // current status icon in the theme-derived tone colour, and the menu
      // reaches all three backend statuses (active/paused/idle).
      await renderDashboard(tester, [
        _runtimeJson(id: 'a1', name: 'Alpha', status: 'paused'),
      ]);
      expect(find.byTooltip('Change status (Paused)'), findsOneWidget);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.pause_circle)).color,
        StatusTone.danger.style(
          Theme.of(tester.element(find.byType(AgentCard).first)).colorScheme,
        ).dot,
      );

      await renderDashboard(tester, [
        _runtimeJson(id: 'a1', name: 'Alpha', status: 'active'),
      ]);
      expect(find.byTooltip('Change status (Active)'), findsOneWidget);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.play_circle_fill)).color,
        StatusTone.success.style(
          Theme.of(tester.element(find.byType(AgentCard).first)).colorScheme,
        ).dot,
      );
    });
  });
}
