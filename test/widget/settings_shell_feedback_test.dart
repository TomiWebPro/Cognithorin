/// Regression coverage for the Settings shell's transient feedback.
///
/// The three shell helpers used to hand-roll their SnackBars: success hardcoded
/// `Colors.green.shade600`, error used a bare `colorScheme.error` background,
/// and the "no models" hint was a plain SnackBar. All ignored the ambient theme
/// (wrong in dark mode, failing contrast) and conveyed the outcome by colour
/// alone; assistive technology heard none of it. They now route through the
/// shared [AppSnackBar], which themes the colours from the active [ColorScheme],
/// adds a leading status icon and puts one `'Success:'` / `'Error:'` / `'Info:'`
/// prefixed label in the semantics tree (UX-REVIEW #37, global #25).
///
/// These are pure widget tests over [FakeHttp]; no sockets or real backend.
library;

import 'package:cognithor_frontend/reuseable_widgets/app_snack_bar.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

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

Map<String, dynamic> _agentJson(String id, String name) => {
      'id': 1,
      'agent_id': id,
      'name': name,
      'status': 'active',
      'context_window': 4096,
      'max_past_actions': 15,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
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

  /// Let the SnackBar's slide-in animation finish so it is in the tree.
  Future<void> settleSnackBar(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);
  }

  Future<void> openAgents(
    WidgetTester tester, {
    ThemeData? theme,
    List<dynamic> agents = const <dynamic>[],
  }) async {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', agents);
    fake.jsonGet('/apps/all', <dynamic>[]);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.light,
        home: SettingsScreen(
          apiClient: apiClient,
          backendService: _FakeBackend(),
          onDisconnect: () {},
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('Agents'));
    await settle(tester);
  }

  Future<void> createAgent(WidgetTester tester, String name) async {
    await tester.tap(find.text('Add Agent'));
    await settle(tester);
    await tester.enterText(find.byType(TextField).first, name);
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await settleSnackBar(tester);
  }

  testWidgets('a successful create shows a themed success SnackBar that '
      'announces Success', (tester) async {
    fake.jsonPost('/agents', _agentJson('a2', 'Beta'));

    await withFakeHttp(fake, () async {
      await openAgents(tester);
      await createAgent(tester, 'Beta');
    });

    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    final colors = AppTheme.light.colorScheme;
    // Semantic container role, never the old hardcoded green.
    expect(snackBar.backgroundColor, colors.successContainer);
    expect(snackBar.backgroundColor, isNot(Colors.green.shade600));
    expect(find.text('Agent Beta created'), findsOneWidget);
    // The outcome is spoken, not just shown by colour/icon.
    expect(find.bySemanticsLabel('Success: Agent Beta created'), findsOneWidget);
  });

  testWidgets('a failed delete shows a themed error SnackBar that announces '
      'Error', (tester) async {
    fake.jsonDelete(
      '/agents/a1',
      body: {'detail': 'cannot delete'},
      statusCode: 500,
    );

    await withFakeHttp(fake, () async {
      await openAgents(tester, agents: <dynamic>[_agentJson('a1', 'Alpha')]);
      await tester.tap(find.byType(ExpansionTile).first);
      await settle(tester);
      final deleteChip = find.widgetWithText(ActionChip, 'Delete');
      await tester.ensureVisible(deleteChip);
      await settle(tester);
      await tester.tap(deleteChip);
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await settleSnackBar(tester);
    });

    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    final colors = AppTheme.light.colorScheme;
    expect(snackBar.backgroundColor, colors.errorContainer);
    expect(
      find.bySemanticsLabel(RegExp(r'^Error:')),
      findsOneWidget,
    );
  });

  testWidgets('the success colour follows the dark theme', (tester) async {
    fake.jsonPost('/agents', _agentJson('a2', 'Beta'));

    await withFakeHttp(fake, () async {
      await openAgents(tester, theme: AppTheme.dark);
      await createAgent(tester, 'Beta');
    });

    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    final darkColors = AppTheme.dark.colorScheme;
    expect(snackBar.backgroundColor, darkColors.successContainer);
    expect(snackBar.backgroundColor,
        isNot(AppTheme.light.colorScheme.successContainer));
    expect(find.bySemanticsLabel('Success: Agent Beta created'), findsOneWidget);
  });

  testWidgets('the no-models hint is a themed info SnackBar with its '
      'navigation action', (tester) async {
    await withFakeHttp(fake, () async {
      await openAgents(tester, agents: <dynamic>[_agentJson('a1', 'Alpha')]);
      await tester.tap(find.byType(ExpansionTile).first);
      await settle(tester);
      final primaryChip = find.widgetWithText(ActionChip, 'Primary');
      await tester.ensureVisible(primaryChip);
      await settle(tester);
      await tester.tap(primaryChip);
      await settleSnackBar(tester);
    });

    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.backgroundColor, AppTheme.light.colorScheme.inverseSurface);
    expect(
      find.bySemanticsLabel(
        RegExp(r'^Info: No models available yet — add a provider first\.'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('Providers'),
      ),
      findsOneWidget,
    );
  });
}
