/// Regression coverage for the Fleet Runtime dialog's silent stats reload.
///
/// Changing the "Stats window" dropdown or "Compare all periods" called
/// `_fetchStats()`, which kept the previous window's numbers on screen behind a
/// bare spinner and announced nothing when fresh data arrived — the same
/// live-region class as the dashboard/shell/stats-screen swaps (#446/#469/#478).
/// The dialog content is now wrapped in the layout-inert [StateAnnouncer], so
/// one live region speaks "Loading statistics…" then "Statistics for
/// `<window>` loaded" while every control inside the dialog stays operable.
///
/// Pure widget tests over [FakeHttp]; no sockets or real backend.
library;

import 'dart:async';

import 'package:cognithor_frontend/reuseable_widgets/settings_checkbox.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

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

Map<String, dynamic> _agent(String id, String name) => {
      'id': 1,
      'agent_id': id,
      'name': name,
      'status': 'active',
      'context_window': 4096,
    };

Map<String, dynamic> _runtime(String id, String name) => {
      'agent': _agent(id, name),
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
  late Completer<http.StreamedResponse> timingGate;
  late Completer<http.StreamedResponse> tokensGate;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  /// Point both stats endpoints at fresh gates so a new fetch stays in flight
  /// until the test releases it.
  void armStatsGates() {
    timingGate = Completer<http.StreamedResponse>();
    tokensGate = Completer<http.StreamedResponse>();
    fake.handle('GET', '/stats/timing/by-agent', (_) => timingGate.future);
    fake.handle('GET', '/stats/tokens/by-agent', (_) => tokensGate.future);
  }

  void releaseStatsGates() {
    timingGate.complete(
        FakeHttp.json(200, <String, dynamic>{'agents': <String, dynamic>{}}));
    tokensGate.complete(
        FakeHttp.json(200, <String, dynamic>{'agents': <String, dynamic>{}}));
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  Future<void> openFleetRuntime(WidgetTester tester) async {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[
      _agent('a1', 'Alpha'),
      _agent('a2', 'Beta'),
    ]);
    fake.jsonGet('/apps/all', <dynamic>[]);
    fake.jsonGet('/agents/runtime', <dynamic>[
      _runtime('a1', 'Alpha'),
      _runtime('a2', 'Beta'),
    ]);
    for (final id in ['a1', 'a2']) {
      fake.jsonGet('/agents/$id/alarms', {'alarms': <dynamic>[]});
    }
    armStatsGates();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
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

  testWidgets('announces loading and completion on open and on window change',
      (tester) async {
    await withFakeHttp(fake, () async {
      await openFleetRuntime(tester);

      // While the stats request is in flight, one live region speaks the
      // pending state — not a bare, silent spinner.
      expect(find.bySemanticsLabel('Loading statistics…'), findsOneWidget);
      expect(find.bySemanticsLabel('Statistics for 24h loaded'), findsNothing);

      releaseStatsGates();
      await settle(tester);

      expect(find.bySemanticsLabel('Loading statistics…'), findsNothing);
      expect(find.bySemanticsLabel('Statistics for 24h loaded'), findsOneWidget);

      // A different window re-fetches and announces the new state again.
      armStatsGates();
      await tester.tap(find.byType(DropdownButton<String>));
      // Fixed pumps, not pumpAndSettle: the loading spinner animates forever,
      // so pumpAndSettle would advance the virtual clock until ApiClient's
      // 60s timeout resolves the gated request and hides the pending state.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      // The menu item lives in an overlay that is still animating; the tap
      // registers (asserted below), so hush the overlay hit-test warning.
      await tester.tap(
          find.widgetWithText(DropdownMenuItem<String>, '1h'),
          warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.bySemanticsLabel('Loading statistics…'), findsOneWidget);

      releaseStatsGates();
      await settle(tester);
      expect(find.bySemanticsLabel('Statistics for 1h loaded'), findsOneWidget);
    });
  });

  testWidgets('the announcer leaves the dialog controls operable',
      (tester) async {
    await withFakeHttp(fake, () async {
      await openFleetRuntime(tester);
      releaseStatsGates();
      await settle(tester);

      // The StateAnnouncer's live region is a separate sibling; it must not
      // ExcludeSemantics the resolved rows or the labelled compare checkbox.
      expect(find.byType(SettingsCheckbox), findsOneWidget);
      expect(find.bySemanticsLabel('Compare all periods'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Close'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Close'));
      await tester.pumpAndSettle();
      expect(find.text('Stats window'), findsNothing);
    });
  });
}
