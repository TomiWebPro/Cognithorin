/// UX-REVIEW #403: the agent-context dialog's spinner -> content/error/empty
/// swap was silent to assistive technology. "Loading context..." simply
/// unmounted and nothing announced the outcome. The dashboard body and Settings
/// shell use the shared [StateAnnouncer] for their equivalent swaps; this locks
/// in the same contract for the dialog while keeping the resolved content's own
/// controls (SelectableText, Retry/Refresh, Close) fully operable.
///
/// All HTTP is in-memory via [FakeHttp]. The loading case gates the context
/// request so the dialog stays in its spinner state until the test releases it.
library;

import 'dart:async';

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _FakeBackend extends BackendConnectionService {}

Map<String, dynamic> _runtimeJson() => {
      'agent': {
        'agent_id': 'a1',
        'name': 'Alpha',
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
    fake.jsonGet('/agents/runtime', <dynamic>[_runtimeJson()]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

  /// A dedicated live-region node, identified by its flags so a plain `Text`
  /// with the same copy cannot satisfy the assertion.
  Finder announcement(String label) => find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            w.properties.liveRegion == true &&
            w.properties.label == label,
      );

  Future<void> startDashboard(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DashboardScreen(
          apiClient: apiClient,
          backendService: _FakeBackend(),
          onDisconnect: () {},
        ),
      ),
    );
    await pumpSettled(tester);
  }

  Future<void> openContext(WidgetTester tester) async {
    await startDashboard(tester);
    await tester.tap(find.byIcon(Icons.visibility_outlined));
    await pumpSettled(tester);
  }

  testWidgets(
      'announces loading then the resolved context, keeping content operable',
      (tester) async {
    final gate = Completer<void>();
    fake.handle('GET', '/agents/a1/context', (_) async {
      await gate.future;
      return FakeHttp.json(200, {
        'context': 'hello context',
        'last_updated': '2026-11-26T10:00:00Z',
      });
    });

    await withFakeHttp(fake, () async {
      await startDashboard(tester);
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await pumpSettled(tester);

      // While the request is gated, the spinner's own live region is the only
      // announcement; do not claim the outcome prematurely.
      expect(find.text('Loading context...'), findsOneWidget);
      expect(announcement('Loading context…'), findsOneWidget);
      expect(announcement('Context loaded'), findsNothing);

      gate.complete();
      await pumpSettled(tester);

      expect(find.text('hello context'), findsOneWidget);
      expect(announcement('Context loaded'), findsOneWidget);
      expect(announcement('Loading context…'), findsNothing);
    });

    // The announcer adds a sibling live region; it must NOT strip the resolved
    // context's own semantics by excluding the whole child subtree. The text is
    // selectable and the dialog's Close button still dismisses it.
    expect(find.byType(SelectableText), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('announces an empty context', (tester) async {
    fake.jsonGet('/agents/a1/context', {'context': ''});

    await withFakeHttp(fake, () => openContext(tester));

    expect(find.text('Context is empty'), findsOneWidget);
    expect(announcement('Context is empty'), findsOneWidget);
    expect(announcement('Context loaded'), findsNothing);
  });

  testWidgets('announces a failed context load', (tester) async {
    fake.jsonGet('/agents/a1/context', {'detail': 'context boom'},
        statusCode: 500);

    await withFakeHttp(fake, () => openContext(tester));

    expect(find.byType(ErrorWithRetry), findsOneWidget);
    expect(announcement('Failed to load context'), findsOneWidget);
    expect(announcement('Context loaded'), findsNothing);
  });
}
