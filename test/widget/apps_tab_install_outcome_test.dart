import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// In-memory [AppService] that returns a controllable install response so the
/// browser's auto-enable explanation can be proven against the real flag rather
/// than a hardcoded assumption.
class _InstallOutcomeService extends AppService {
  _InstallOutcomeService() : super(ApiClient());

  List<AppRecord> apps = <AppRecord>[];
  bool installReturnsEnabled = true;

  @override
  Future<List<AppRecord>> getApps({bool all = false}) async =>
      List<AppRecord>.unmodifiable(apps);

  @override
  Future<List<AgentAppRecord>> getAgentApps(
    String agentId, {
    bool enabledOnly = false,
  }) async =>
      const <AgentAppRecord>[];

  @override
  Future<AgentAppRecord> installApp(
    String agentId,
    String appId, {
    String? config,
  }) async =>
      AgentAppRecord(
        agentId: agentId,
        appId: appId,
        isEnabled: installReturnsEnabled,
      );
}

void main() {
  late _InstallOutcomeService apps;
  final cache = DataCache.instance;
  final agents = <AgentRecord>[AgentRecord(agentId: 'a1', name: 'Alpha')];

  setUp(() {
    cache.invalidateAll();
    apps = _InstallOutcomeService()
      ..apps = <AppRecord>[
        AppRecord(appId: 'weather', name: 'Weather'),
      ];
  });

  tearDown(() => cache.invalidateAll());

  Future<void> installFirstApp(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppsTab(
            apiClient: ApiClient(),
            appService: apps,
            agents: agents,
            onRefresh: () {},
          ),
        ),
      ),
    );
    await pumpSettled(tester);
    await tester.ensureVisible(find.byType(ExpansionTile).first);
    await pumpSettled(tester);
    await tester.tap(find.byType(ExpansionTile).first);
    await pumpSettled(tester);
    await tester.ensureVisible(find.byIcon(Icons.download));
    await pumpSettled(tester);
    await tester.tap(find.byIcon(Icons.download));
    await pumpSettled(tester);
  }

  testWidgets('an auto-enabled install explains the backend gap after '
      'installing', (tester) async {
    apps.installReturnsEnabled = true;

    await installFirstApp(tester);

    // The short success line stays intact for existing consumers, and the
    // backend's auto-enable effect is now stated as a fact, not implied by a
    // misleading "installed, disabled" story.
    expect(find.text('App installed'), findsOneWidget);
    expect(find.textContaining('enables a capability as part of install'),
        findsOneWidget);
  });

  testWidgets('an install that stays disabled adds no gap notice',
      (tester) async {
    apps.installReturnsEnabled = false;

    await installFirstApp(tester);

    expect(find.text('App installed'), findsOneWidget);
    expect(find.textContaining('enables a capability as part of install'),
        findsNothing);
  });
}
