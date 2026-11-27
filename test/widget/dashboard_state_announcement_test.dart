/// UX-REVIEW #446: the dashboard's "Loading dashboard…" shimmer live region
/// simply unmounts when `/agents/runtime` resolves. Screen-reader users are told
/// nothing about the outcome (or that loading finished at all). The Settings
/// shell's equivalent swap was fixed with the shared [StateAnnouncer]; this
/// locks in the same contract for the dashboard's shimmer -> list/empty/error
/// swap while keeping the resolved cards fully operable.
///
/// All HTTP is in-memory via [FakeHttp]; the shimmer's infinite animation means
/// we settle with fixed pumps, never pumpAndSettle.
library;

import 'dart:async';

import 'package:cognithor_frontend/dashboard/agent_card.dart';
import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _FakeBackend extends BackendConnectionService {}

Map<String, dynamic> _runtimeJson(String id, String name) => {
      'agent': {
        'agent_id': id,
        'name': name,
        'status': 'active',
        'context_window': 8192,
      },
      'notes_count': 0,
      'diary_count': 0,
      'alarms_count': 0,
      'installed_apps_count': 0,
      'enabled_apps_count': 0,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    apiClient.setToken('test-jwt');
    DataCache.instance.invalidateAll();
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

  /// Gates the runtime fetch so the dashboard stays in its shimmer state until
  /// the test explicitly releases it with the given payload/status.
  Completer<void> gateRuntime({int statusCode = 200, Object body = const <dynamic>[]}) {
    final gate = Completer<void>();
    fake.handle('GET', '/agents/runtime', (_) async {
      await gate.future;
      return FakeHttp.json(statusCode, body);
    });
    return gate;
  }

  Future<void> pumpDashboard(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: DashboardScreen(
            apiClient: apiClient,
            backendService: _FakeBackend(),
            onDisconnect: () {},
          ),
        ),
      );
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
  }

  Future<void> release(WidgetTester tester, Completer<void> gate) async {
    if (!gate.isCompleted) gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  /// A dedicated live-region node, identified by its flags so a plain `Text`
  /// with the same copy cannot satisfy the assertion.
  Finder announcement(String label) => find.byWidgetPredicate(
        (w) => w is Semantics &&
            w.properties.liveRegion == true &&
            w.properties.label == label,
      );

  testWidgets('announces that the dashboard finished loading when the shimmer resolves',
      (tester) async {
    final gate = gateRuntime(body: <dynamic>[_runtimeJson('a1', 'Alpha')]);
    await pumpDashboard(tester);

    expect(find.byType(DashboardShimmer), findsOneWidget,
        reason: 'shimmer is showing while runtimes load');
    expect(announcement('Loading dashboard…'), findsOneWidget,
        reason: 'shimmer announces its own loading state');
    expect(announcement('Dashboard loaded'), findsNothing,
        reason: 'must not claim loaded while still loading');

    await release(tester, gate);

    expect(find.byType(AgentCard), findsOneWidget,
        reason: 'resolved content replaced the shimmer');
    expect(announcement('Dashboard loaded'), findsOneWidget,
        reason: 'the loading->content swap must be announced to assistive tech');

    // The announcer adds a sibling live region; it must NOT strip the resolved
    // cards' own semantics by excluding the whole child subtree.
    expect(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.excludeSemantics == true && w.child is RefreshIndicator,
      ),
      findsNothing,
      reason: 'resolved agent cards must stay operable',
    );
  });

  testWidgets('announces a failure when the runtime load fails', (tester) async {
    final gate = gateRuntime(statusCode: 500, body: {'detail': 'boom'});
    await pumpDashboard(tester);
    await release(tester, gate);

    expect(find.byType(ErrorWithRetry), findsOneWidget);
    expect(announcement('Failed to load dashboard'), findsOneWidget,
        reason: 'a failed load must be announced, not silently shown as an error card');
  });

  testWidgets('announces an empty dashboard when no agents are configured',
      (tester) async {
    final gate = gateRuntime(body: <dynamic>[]);
    await pumpDashboard(tester);
    await release(tester, gate);

    expect(find.text('No agents configured'), findsOneWidget);
    expect(announcement('No agents configured'), findsOneWidget,
        reason: 'an empty result must be announced, not silently shown as an empty state');
  });
}
