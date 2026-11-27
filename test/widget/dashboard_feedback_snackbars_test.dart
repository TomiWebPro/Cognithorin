/// Regression coverage for the dashboard's transient feedback surfaces.
///
/// All four SnackBars on [DashboardScreen] used to be hand-rolled: the success
/// cue hardcoded `Colors.green.shade600` and the three refresh failures were
/// bare `SnackBar(content: Text(...))`. Those literals ignored the ambient
/// theme (wrong in dark mode, failing contrast), conveyed success/failure by
/// colour alone and gave assistive technology no idea whether an action
/// succeeded. They now route through the shared [AppSnackBar], which themes the
/// colours from the active [ColorScheme], adds a leading status icon and puts a
/// single `'Success:'`/`'Error:'`-prefixed label in the semantics tree.
///
/// These are pure widget tests over [FakeHttp]; no sockets or real backend.
library;

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/app_snack_bar.dart';
import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _FakeBackend extends BackendConnectionService {}

Map<String, dynamic> _runtimeJson(String id, String name, String status) => {
      'agent': {
        'agent_id': id,
        'name': name,
        'status': status,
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
    // The merged dashboard treats a missing token as no committed session and
    // drops the runtime fetch as stale; authenticate so data loads.
    apiClient.setToken('test-jwt');
    DataCache.instance.invalidateAll();
    // Harmless empty responses for the background settings prefetch.
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> startDashboard(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: DashboardScreen(
          apiClient: apiClient,
          backendService: _FakeBackend(),
          onDisconnect: () {},
        ),
      ),
    );
    await pumpSettled(tester);
  }

  Future<void> selectStatus(
    WidgetTester tester,
    String current,
    String target,
  ) async {
    await tester.tap(find.byTooltip('Change status ($current)'));
    await pumpSettled(tester);
    await tester.tap(find.widgetWithText(PopupMenuItem<String>, target));
    await pumpSettled(tester);
  }

  /// Let the SnackBar's slide-in animation finish so it is in the tree.
  Future<void> settleSnackBar(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 400));
    await pumpSettled(tester);
  }

  testWidgets('a successful status change shows a themed success snackbar '
      'that announces Success', (tester) async {
    fake.jsonGet(
      '/agents/runtime',
      <dynamic>[_runtimeJson('a1', 'Alpha', 'active')],
    );
    fake.jsonPut('/agents/a1', <String, dynamic>{});

    await withFakeHttp(fake, () async {
      await startDashboard(tester);
      await selectStatus(tester, 'Active', 'Paused');
      await settleSnackBar(tester);
    });

    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    final colors = AppTheme.light.colorScheme;
    // Themed container role, never the old hardcoded green.
    expect(snackBar.backgroundColor, colors.successContainer);
    expect(snackBar.backgroundColor, isNot(Colors.green.shade600));
    expect(find.text('Agent paused'), findsOneWidget);
    // Meaning is spoken, not just shown by colour/icon.
    expect(find.bySemanticsLabel('Success: Agent paused'), findsOneWidget);
  });

  testWidgets('a failed background refresh shows a themed error snackbar '
      'that announces Error', (tester) async {
    // Seed a cached snapshot so the failed refresh takes the "keep the list
    // visible and show a SnackBar" branch (the full-screen error state is not
    // used while cached agents are on screen).
    DataCache.instance.set<List<AgentRuntime>>(
      'dashboard:runtimes',
      [AgentRuntime.fromJson(_runtimeJson('c1', 'Cached', 'active'))],
      group: 'runtimes',
    );
    fake.jsonGet('/agents/runtime', {'detail': 'backend down'}, statusCode: 500);

    await withFakeHttp(fake, () async {
      await startDashboard(tester);
      await settleSnackBar(tester);
    });

    expect(find.byType(DashboardShimmer), findsNothing);
    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    final colors = AppTheme.light.colorScheme;
    expect(snackBar.backgroundColor, colors.errorContainer);
    expect(
      find.bySemanticsLabel(RegExp(r'^Error: Could not refresh agents')),
      findsOneWidget,
    );
  });
}
