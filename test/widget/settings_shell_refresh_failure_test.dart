import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// A backend whose connection state a test can flip at will, so
/// `SettingsScreen._onBackendChanged` can drive the quiet reconnect refresh
/// through a real [BackendConnectionService] notification without a socket.
class _ReconnectBackend extends BackendConnectionService {
  bool _connected = false;

  @override
  bool get isConnected => _connected;

  @override
  BackendInfo? get backendInfo => null;

  @override
  void startMonitoring() {}

  @override
  void stopMonitoring() {}

  void reconnect() {
    _connected = true;
    notifyListeners();
  }
}

const _paths = <String>['/providers', '/agents', '/apps/all'];

Map<String, dynamic> _provider(String name) => {
      'name': name,
      'base_url': 'http://$name.local',
      'api_key': '',
      'models': <String, dynamic>{},
      'is_active': false,
      'is_streaming': false,
    };

Map<String, dynamic> _agent(String id) => {
      'id': 1,
      'agent_id': id,
      'name': id,
      'status': 'active',
      'context_window': 4096,
      'max_past_actions': 15,
    };

/// UX-REVIEW #260: `_refreshInBackground()` swallowed every failure, so a
/// failed reconnect left stale rows on screen with no error, retry or
/// announcement. The shell must stay mounted (the empty-shell contract from
/// #430) but the user must be told the refresh failed. These tests fail on the
/// pre-fix `catch (_) {}` (no feedback is produced).
void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late _ReconnectBackend backend;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    backend = _ReconnectBackend();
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

  /// Reject the three refresh GETs so the quiet reconnect refresh fails.
  void failRefreshes() {
    for (final path in _paths) {
      fake.jsonGet(path, <dynamic>[], statusCode: 500);
    }
  }

  void expectFeedbackButMounted(WidgetTester tester) {
    expect(find.byType(TabBarView), findsOneWidget,
        reason: 'a failed quiet refresh must not unmount the active tab (#430)');
    expect(find.textContaining('Could not refresh settings'), findsOneWidget,
        reason: 'a failed reconnect refresh must never be silent (#260)');
    expect(
      find.bySemanticsLabel(
        RegExp(r'Error:.*Could not refresh settings'),
      ),
      findsOneWidget,
      reason: 'the failure is spoken with an explicit Error: kind, never '
          'conveyed by colour alone',
    );
  }

  testWidgets('a failed reconnect refresh of an empty-but-loaded shell is '
      'announced', (tester) async {
    for (final path in _paths) {
      fake.jsonGet(path, <dynamic>[]);
    }
    await pumpSettings(tester);
    expect(find.byType(TabBarView), findsOneWidget);

    failRefreshes();
    await withFakeHttp(fake, () async {
      backend.reconnect();
      await settle(tester);
    });

    expectFeedbackButMounted(tester);
  });

  testWidgets('a failed reconnect refresh with cached rows is announced',
      (tester) async {
    // Non-empty initial loads exercise the swallowed-error branch: each loader
    // keeps its rows and reports failure rather than rethrowing into the
    // full-screen retry view.
    fake.jsonGet('/providers', <dynamic>[_provider('Acme')]);
    fake.jsonGet('/agents', <dynamic>[_agent('a1')]);
    fake.jsonGet('/apps/all', <dynamic>[
      <String, dynamic>{'app_id': 'demo', 'name': 'Demo'},
    ]);
    await pumpSettings(tester);
    expect(find.byType(TabBarView), findsOneWidget);

    failRefreshes();
    await withFakeHttp(fake, () async {
      backend.reconnect();
      await settle(tester);
    });

    expectFeedbackButMounted(tester);
    // The rows the user could still see are preserved, not blanked by the
    // failure.
    expect(find.byType(ErrorWithRetry), findsNothing);
  });
}
