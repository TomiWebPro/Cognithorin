/// Regression coverage for the Settings shell's Fleet Runtime status indicators.
///
/// The per-agent rows in the Fleet Runtime dialog used to carry each agent's
/// status with a bare `Icon` coloured by hardcoded `Colors.red` / `orange` /
/// `green` and no semantic label: status was conveyed by colour alone (invisible
/// to assistive technology, wrong in dark mode), exactly the class of medium
/// finding tracked as UX-REVIEW #26 / "colour-only status". The rows now use the
/// dept's shared [AppIcon], which resolves a semantic [StatusTone] through the
/// ambient [ColorScheme] (guaranteed contrast in light and dark), excludes the
/// decorative glyph from the semantics tree, and speaks one labelled
/// "Status: <label>" node.
///
/// These are pure widget tests over [FakeHttp]; no sockets or real backend.
library;

import 'package:cognithor_frontend/reuseable_widgets/app_icon.dart';
import 'package:cognithor_frontend/reuseable_widgets/status_indicator.dart';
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

Map<String, dynamic> _agent(String id, String name, String status) => {
      'id': 1,
      'agent_id': id,
      'name': name,
      'status': status,
      'context_window': 4096,
    };

Map<String, dynamic> _runtime(String id, String name, String status) => {
      'agent': _agent(id, name, status),
      'notes_count': 1,
      'diary_count': 2,
      'alarms_count': 0,
      'installed_apps_count': 2,
      'enabled_apps_count': 1,
      'context_window': 4096,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  final ids = ['a1', 'a2', 'a3'];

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

  Future<void> registerRoutes() async {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[
      _agent('a1', 'Alpha', 'active'),
      _agent('a2', 'Beta', 'paused'),
      _agent('a3', 'Gamma', 'idle'),
    ]);
    fake.jsonGet('/apps/all', <dynamic>[]);
    fake.jsonGet('/agents/runtime', <dynamic>[
      _runtime('a1', 'Alpha', 'active'),
      _runtime('a2', 'Beta', 'paused'),
      _runtime('a3', 'Gamma', 'idle'),
    ]);
    for (final id in ids) {
      fake.jsonGet('/agents/$id/alarms', {'alarms': <dynamic>[]});
    }
    fake.jsonGet('/stats/timing/by-agent', {'agents': <String, dynamic>{}});
    fake.jsonGet('/stats/tokens/by-agent', {'agents': <String, dynamic>{}});
  }

  Future<void> openFleetRuntime(WidgetTester tester, ThemeData theme) async {
    await registerRoutes();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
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
    await tester.tap(find.text('Fleet Runtime Overview'));
    await settle(tester);
  }

  /// Asserts the same a11y/theme contract under a given brightness.
  Future<void> expectAccessibleStatus(WidgetTester tester, ThemeData theme) async {
    expect(find.text('Fleet Runtime Overview'), findsWidgets);

    // Each agent's status is spoken as its own labelled semantics node — the
    // state is never conveyed by the glyph's colour alone.
    expect(find.bySemanticsLabel('Status: Active'), findsOneWidget);
    expect(find.bySemanticsLabel('Status: Paused'), findsOneWidget);
    expect(find.bySemanticsLabel('Status: Idle'), findsOneWidget);

    // Every status glyph routes through the shared, theme-derived primitive
    // with a semantic tone; none of the old hardcoded status colours remain.
    final themed = tester
        .widgetList<AppIcon>(find.byType(AppIcon))
        .where((w) => w.tone != null)
        .toList();
    expect(themed.length, 3);
    expect(
      themed.map((w) => w.tone).toSet(),
      <StatusTone>{StatusTone.success, StatusTone.warning, StatusTone.danger},
    );
    // Each glyph's rendered colour is the tone's scheme-derived role (never a
    // hardcoded Colors.green/red/orange), so it adapts to the active brightness.
    final colors = theme.colorScheme;
    for (final appIcon in themed) {
      final glyph = tester.widget<Icon>(
        find.descendant(of: find.byWidget(appIcon), matching: find.byType(Icon)),
      );
      expect(glyph.color, appIcon.tone!.style(colors).dot);
    }
  }

  testWidgets('fleet runtime status is labelled and themed in light mode',
      (tester) async {
    await withFakeHttp(fake, () async {
      await openFleetRuntime(tester, AppTheme.light);
    });
    await expectAccessibleStatus(tester, AppTheme.light);
  });

  testWidgets('fleet runtime status is labelled and themed in dark mode',
      (tester) async {
    await withFakeHttp(fake, () async {
      await openFleetRuntime(tester, AppTheme.dark);
    });
    await expectAccessibleStatus(tester, AppTheme.dark);
  });
}
