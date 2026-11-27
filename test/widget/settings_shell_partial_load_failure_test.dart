import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _StubBackend extends BackendConnectionService {
  @override
  bool get isConnected => false;

  @override
  BackendInfo? get backendInfo => null;

  @override
  void startMonitoring() {}

  @override
  void stopMonitoring() {}
}

Map<String, dynamic> _provider() => <String, dynamic>{
      'name': 'Acme',
      'base_url': 'http://acme.local',
      'api_key': '',
      'models': <String, dynamic>{},
      'is_active': false,
      'is_streaming': false,
    };

Map<String, dynamic> _agent() => <String, dynamic>{
      'agent_id': 'a1',
      'name': 'a1',
      'status': 'active',
      'context_window': 4096,
      'max_past_actions': 15,
    };

/// UX-REVIEW #205: a partial initial-load failure (one list empty + failed while
/// others have rows) sets `_error` but leaves `_showingErrorView` false, so the
/// full-screen retry view never appears and the failed tab looks genuinely
/// empty. The shell must stay mounted with a visible, spoken error and a Retry
/// action that re-issues the load. These tests fail on the pre-fix code, which
/// showed no feedback at all for this case.
void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late _StubBackend backend;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    backend = _StubBackend();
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

  Future<void> pumpSettings(WidgetTester tester) async {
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
    });
  }

  /// Providers and apps load with rows; the first agents GET fails (leaving
  /// that list empty) and later ones succeed, so Retry can recover.
  int registerPartialFailure() {
    fake.jsonGet('/providers', <dynamic>[_provider()]);
    fake.jsonGet('/apps/all', <dynamic>[
      <String, dynamic>{'app_id': 'demo', 'name': 'Demo'},
    ]);
    var agentsCalls = 0;
    fake.handle('GET', '/agents', (_) async {
      agentsCalls++;
      if (agentsCalls == 1) {
        return FakeHttp.json(500, <String, dynamic>{'detail': 'boom'});
      }
      return FakeHttp.json(200, <dynamic>[_agent()]);
    });
    return agentsCalls;
  }

  testWidgets('partial initial-load failure shows a spoken error with Retry '
      'while keeping the loaded tabs mounted', (tester) async {
    registerPartialFailure();
    await pumpSettings(tester);

    // The good tabs stay mounted rather than being swapped for a full-screen
    // error (#430 / #205).
    expect(find.byType(TabBarView), findsOneWidget);
    expect(find.byType(ErrorWithRetry), findsNothing);

    // The failure is visible with a themed, spoken message and an actionable
    // Retry instead of being indistinguishable from a genuinely empty tab.
    expect(find.textContaining('Could not load all settings'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(r'Error:.*Could not load all settings')),
      findsOneWidget,
    );
    expect(find.widgetWithText(SnackBarAction, 'Retry'), findsOneWidget);
  });

  testWidgets('the Retry action re-issues the failed load', (tester) async {
    registerPartialFailure();
    await pumpSettings(tester);
    expect(find.widgetWithText(SnackBarAction, 'Retry'), findsOneWidget);

    await withFakeHttp(fake, () async {
      await tester.tap(find.widgetWithText(SnackBarAction, 'Retry'));
      await settle(tester);
    });

    // A second agents GET proves Retry performs a fresh load rather than
    // being a dead affordance.
    expect(fake.callCount('GET', '/agents'), 2);
  });
}
