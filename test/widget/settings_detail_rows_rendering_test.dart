/// Hermetic coverage for the read-only detail/status rows of the settings tabs.
///
/// The existing AppsTab and ConnectionTab suites assert the dialog *headers*,
/// manifest field lines and the raw values of a few rows, but none of them
/// assert the label/value pairs that project the backend record onto the screen.
/// That projection carries real contract behavior that was previously unlocked:
///   * every AppRecord field is shown under the right label in the Details
///     dialog (Description / Version / Author / Type / Timeout / Directory),
///   * the two booleans are coerced to Yes/No in both directions,
///   * a null directory renders the em-dash sentinel and the timeout gets an
///     `s` suffix,
///   * ConnectionTab's info card renders Backend URL / Name / Version / Status /
///     Server Time and falls back to '-' when the URL is missing but info is
///     still present.
///
/// All reads go through in-memory fakes; no socket, platform channel or secure
/// storage is touched.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/settings_service.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:cognithor_frontend/settings/tabs/connection_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Reads the value Text of a `_detailRow` / `_infoRow` (a label/value pair in a
/// `MainAxisAlignment.spaceBetween` Row). Scoping by the label's ancestor Row
/// keeps empty values (e.g. an omitted description) unambiguous.
String rowValue(WidgetTester tester, String label) {
  final row = find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate(
      (w) => w is Row && w.mainAxisAlignment == MainAxisAlignment.spaceBetween,
    ),
  );
  return tester
      .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
      .last
      .data!;
}

class _FakeAppService extends AppService {
  _FakeAppService(this.records) : super(ApiClient());

  final List<AppRecord> records;

  @override
  Future<List<AppRecord>> getApps({bool all = false}) async =>
      List<AppRecord>.unmodifiable(records);

  @override
  Future<List<AgentAppRecord>> getAgentApps(
    String agentId, {
    bool enabledOnly = false,
  }) async =>
      const <AgentAppRecord>[];
}

class _FakeConnectionBackend extends BackendConnectionService {
  bool connected = false;
  BackendInfo? info;
  String? url;

  @override
  bool get isConnected => connected;

  @override
  BackendInfo? get backendInfo => info;

  @override
  String? get currentUrl => url;

  @override
  String? get error => null;

  @override
  void startMonitoring() {}

  @override
  void stopMonitoring() {}

  @override
  Future<String?> autoDetect() async => null;
}

void main() {
  final cache = DataCache.instance;

  setUp(() => cache.invalidateAll());
  tearDown(() => cache.invalidateAll());

  Future<void> pumpSettled(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    await tester.pump();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await pumpSettled(tester);
    await tester.tap(finder);
    await pumpSettled(tester);
  }

  group('AppsTab details dialog base rows', () {
    Future<void> openDetails(WidgetTester tester, AppRecord app) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppsTab(
              apiClient: ApiClient(),
              appService: _FakeAppService([app]),
              agents: [AgentRecord(agentId: 'a1', name: 'Alpha')],
              onRefresh: () {},
            ),
          ),
        ),
      );
      await pumpSettled(tester);
      await tap(tester, find.byType(ExpansionTile).first);
      await tap(tester, find.widgetWithText(TextButton, 'Details'));
      expect(find.text('App ID'), findsOneWidget);
    }

    testWidgets('renders every fully-specified AppRecord field under its label',
        (tester) async {
      await openDetails(
        tester,
        AppRecord(
          appId: 'com.example.weather',
          name: 'Weather',
          description: 'Live forecasts',
          version: '2.4.1',
          author: 'Acme Labs',
          type: 'service',
          icon: '\u2600',
          directory: '/opt/apps/weather',
          isAvailable: true,
          requiresConfirmation: false,
          timeoutSeconds: 45,
        ),
      );

      expect(rowValue(tester, 'App ID'), 'com.example.weather');
      expect(rowValue(tester, 'Name'), 'Weather');
      expect(rowValue(tester, 'Description'), 'Live forecasts');
      expect(rowValue(tester, 'Version'), '2.4.1');
      expect(rowValue(tester, 'Author'), 'Acme Labs');
      expect(rowValue(tester, 'Type'), 'service');
      expect(rowValue(tester, 'Available'), 'Yes');
      expect(rowValue(tester, 'Requires Confirm'), 'No');
      expect(rowValue(tester, 'Timeout'), '45s');
      expect(rowValue(tester, 'Directory'), '/opt/apps/weather');
      expect(tester.takeException(), isNull);
    });

    testWidgets('coerces inverted booleans, null directory and custom timeout',
        (tester) async {
      await openDetails(
        tester,
        AppRecord(
          appId: 'risky',
          name: 'Risky Job',
          isAvailable: false,
          requiresConfirmation: true,
          timeoutSeconds: 7,
          // directory intentionally omitted -> null
        ),
      );

      expect(rowValue(tester, 'Available'), 'No');
      expect(rowValue(tester, 'Requires Confirm'), 'Yes');
      expect(rowValue(tester, 'Timeout'), '7s');
      expect(rowValue(tester, 'Directory'), '\u2014'); // em-dash sentinel
      expect(tester.takeException(), isNull);
    });

    testWidgets('uses the AppRecord field defaults when values are omitted',
        (tester) async {
      await openDetails(tester, AppRecord(appId: 'd', name: 'Default'));

      expect(rowValue(tester, 'Description'), '');
      expect(rowValue(tester, 'Version'), '1.0.0');
      expect(rowValue(tester, 'Author'), 'system');
      expect(rowValue(tester, 'Type'), 'builtin');
      expect(rowValue(tester, 'Available'), 'Yes');
      expect(rowValue(tester, 'Requires Confirm'), 'No');
      expect(rowValue(tester, 'Timeout'), '30s');
      expect(rowValue(tester, 'Directory'), '\u2014');
      expect(tester.takeException(), isNull);
    });
  });

  group('ConnectionTab info-card rows', () {
    BackendInfo makeInfo() => BackendInfo(
          message: 'Cognithor',
          status: 'ok',
          version: '1.2.3',
          timestamp: '2026-01-01T00:00:00Z',
        );

    Future<void> pumpConnection(
      WidgetTester tester,
      _FakeConnectionBackend backend,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ConnectionTab(
              apiClient: ApiClient(),
              backendService: backend,
              settingsService: SettingsService(ApiClient()),
              onDisconnect: () {},
              onOpenSecurity: () {},
            ),
          ),
        ),
      );
      await pumpSettled(tester);
    }

    testWidgets('renders each info row label and its BackendInfo value',
        (tester) async {
      final backend = _FakeConnectionBackend()
        ..info = makeInfo()
        ..url = 'http://10.0.0.2:4464';

      await pumpConnection(tester, backend);

      expect(rowValue(tester, 'Backend URL'), 'http://10.0.0.2:4464');
      expect(rowValue(tester, 'Name'), 'Cognithor');
      expect(rowValue(tester, 'Version'), '1.2.3');
      expect(rowValue(tester, 'Status'), 'ok');
      expect(rowValue(tester, 'Server Time'), '2026-01-01T00:00:00Z');
      expect(find.text('Stored URL'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('falls back to "-" for Backend URL when info exists but url '
        'is null', (tester) async {
      final backend = _FakeConnectionBackend()..info = makeInfo();

      await pumpConnection(tester, backend);

      // The info rows render off the cached BackendInfo even with no committed
      // URL; the URL cell degrades to the '-' sentinel instead of crashing.
      expect(rowValue(tester, 'Backend URL'), '-');
      expect(rowValue(tester, 'Name'), 'Cognithor');
      expect(rowValue(tester, 'Server Time'), '2026-01-01T00:00:00Z');
      expect(find.text('Stored URL'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
