/// UX-REVIEW #473: the agent-context dialog's loading spinner used to loop
/// forever regardless of the OS "reduce motion" setting, so motion-sensitive
/// users got endless animation while the context request was in flight. The
/// spinner now resolves its progress through [AppMotion] and freezes to a
/// static in-progress mark when animations are disabled.
///
/// All HTTP is in-memory via [FakeHttp]. The context GET is gated so the dialog
/// stays in its spinner state for the assertions.
library;

import 'dart:async';

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/theme/theme.dart';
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

  /// Inject [reduceMotion] below MaterialApp (which otherwise rebuilds the
  /// MediaQuery from the view and discards an outer one) so the dialog, which
  /// lives in the Navigator's overlay, sees it — the pattern from
  /// `settings_shell_reduce_motion_test.dart`.
  Future<void> openContext(WidgetTester tester,
      {required bool reduceMotion}) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: DashboardScreen(
          apiClient: apiClient,
          backendService: _FakeBackend(),
          onDisconnect: () {},
        ),
      ),
    );
    await pumpSettled(tester);
    await tester.tap(find.byIcon(Icons.visibility_outlined));
    await pumpSettled(tester);
  }

  Completer<void> gateContext() {
    final gate = Completer<void>();
    fake.handle('GET', '/agents/a1/context', (_) async {
      await gate.future;
      return FakeHttp.json(200, {'context': 'hello', 'last_updated': null});
    });
    return gate;
  }

  /// Let the gated request finish so its ApiClient timeout timer is cleared
  /// before the test ends (flutter_test flags pending timers at teardown).
  Future<void> release(WidgetTester tester, Completer<void> gate) async {
    gate.complete();
    await pumpSettled(tester);
  }

  testWidgets('context spinner freezes to a static mark under reduce motion',
      (tester) async {
    final gate = gateContext();

    await withFakeHttp(fake, () async {
      await openContext(tester, reduceMotion: true);

      final spinner =
          tester.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator));
      expect(spinner.value, AppMotion.frozenProgress);
      expect(find.text('Loading context...'), findsOneWidget);

      // The dedicated StateAnnouncer remains the single live region for the
      // swap; the frozen spinner does not add a second "progress" announcement.
      final liveRegions = tester.widgetList<Semantics>(
        find.byWidgetPredicate((w) =>
            w is Semantics &&
            w.properties.liveRegion == true &&
            w.properties.label == 'Loading context…'),
      );
      expect(liveRegions.length, 1);

      await release(tester, gate);
    });
  });

  testWidgets('context spinner keeps animating with motion enabled',
      (tester) async {
    final gate = gateContext();

    await withFakeHttp(fake, () async {
      await openContext(tester, reduceMotion: false);

      final spinner =
          tester.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator));
      expect(spinner.value, isNull);

      await release(tester, gate);
    });
  });
}
