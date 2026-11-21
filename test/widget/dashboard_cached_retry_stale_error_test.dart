/// Tripwire for a stale-error leak in [DashboardScreen]. The miss branch of
/// `_load()` clears `_error` before fetching, but the cache-hit branch (taken
/// by Retry once a snapshot exists) assigns `_runtimes` and flips `_loading`
/// without clearing `_error`. Because `build` gates the error view ahead of the
/// card list, Retry leaves the user stuck on ErrorWithRetry even though the
/// cached runtimes were restored and a background re-fetch was issued.
///
/// No existing dashboard test creates this combination: the drift/Retry suite
/// seeds no cache, and the silent-refresh suite seeds a cache but never shows
/// an error first. All HTTP is in-memory via [FakeHttp]; the shimmer's infinite
/// animation means we settle with fixed pumps, never pumpAndSettle.
library;

import 'package:cognithor_frontend/dashboard/agent_card.dart';
import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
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
    // The merged dashboard treats a missing token as no committed session
    // and drops the runtime fetch as stale; authenticate so data loads.
    apiClient.setToken('test-jwt');
    DataCache.instance.invalidateAll();
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  testWidgets('Retry with a cached runtime clears the error and renders the '
      'restored cards', (tester) async {
    var attempt = 0;
    fake.handle('GET', '/agents/runtime', (_) {
      attempt++;
      return Future.value(attempt == 1
          ? FakeHttp.json(500, {'detail': 'first load failed'})
          : FakeHttp.json(200, <dynamic>[_runtimeJson('a1', 'Alpha')]));
    });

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
      await settle(tester);

      expect(find.byType(ErrorWithRetry), findsOneWidget);
      expect(find.byType(AgentCard), findsNothing);
      expect(attempt, 1);

      // A valid snapshot exists by the time the user taps Retry, so _load()
      // takes the cache branch and repopulates _runtimes.
      DataCache.instance.set<List<AgentRuntime>>(
        'dashboard:runtimes',
        [AgentRuntime.fromJson(_runtimeJson('c9', 'Cached'))],
        group: 'runtimes',
      );
      await tester.tap(find.byType(FilledButton));
      await settle(tester);
    });

    expect(attempt, 2, reason: 'the cache branch still fires a background GET');
    expect(find.byType(DashboardShimmer), findsNothing);
    // Applying the snapshot resolves the error: the restored row renders and
    // the background refresh replaces it with the fresh payload.
    expect(find.byType(ErrorWithRetry), findsNothing);
    expect(find.byType(AgentCard), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
  });
}
