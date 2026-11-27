import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/settings/tabs/agents_tab.dart';
import 'package:cognithor_frontend/settings/tabs/connection_tab.dart';
import 'package:cognithor_frontend/settings/tabs/security_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Hermetic shell: only reads connection state; no socket/timer/storage touched.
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

/// UX-REVIEW #519: SettingsScreen's initialTabIndex lets a caller deep-link
/// straight to a destination (the dashboard's "create an agent" CTA uses it).
/// The lazy TabBarView must build the landing tab on first frame, and an
/// out-of-range value must be clamped rather than crashing the controller.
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
    fake.jsonGet('/apps/all', <dynamic>[]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> pumpShell(WidgetTester tester, {required int initialTab}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          apiClient: apiClient,
          backendService: _FakeBackend(),
          onDisconnect: () {},
          initialTabIndex: initialTab,
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('deep-link to Agents builds that tab on first load', (tester) async {
    await withFakeHttp(fake, () async {
      await pumpShell(tester, initialTab: SettingsScreen.agentsTabIndex);

      expect(find.byType(AgentsTab), findsOneWidget);
      expect(find.byType(ConnectionTab), findsNothing);
    });
  });

  testWidgets('out-of-range initial tab is clamped, not thrown', (tester) async {
    await withFakeHttp(fake, () async {
      await pumpShell(tester, initialTab: 99);
      expect(find.byType(SecurityTab), findsOneWidget);
    });
  });

  testWidgets('negative initial tab clamps to the first destination',
      (tester) async {
    await withFakeHttp(fake, () async {
      await pumpShell(tester, initialTab: -1);
      expect(find.byType(ConnectionTab), findsOneWidget);
      expect(find.byType(AgentsTab), findsNothing);
    });
  });
}
