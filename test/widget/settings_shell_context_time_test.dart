/// Regression coverage for the Settings-shell agent-context dialog's
/// "Last updated" line.
///
/// The backend returns `last_updated` as a raw ISO-8601 string such as
/// `2026-11-26T10:30:45.123456+00:00`. The Settings shell used to print that
/// verbatim, while the dashboard's equivalent context dialog (and the
/// connection/onboarding server-time rows) already humanise it through the
/// shared [AppTimeFormat.serverTime] token — so the same instant had two
/// wordings and the raw string read aloud as punctuation. This test drives the
/// real [SettingsScreen] → Agents → Fleet Runtime → agent → Context flow with
/// a hermetic [FakeHttp] and asserts the line is humanised (zone preserved,
/// raw string gone). No sockets or real backend.
library;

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

Map<String, dynamic> _agent(String id, String name) => {
      'id': 1,
      'agent_id': id,
      'name': name,
      'status': 'active',
      'context_window': 4096,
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

  /// Opens the Settings-shell context dialog for agent `a1` with `lastUpdated`
  /// as the backend value; returns the raw string so the test can assert it is
  /// not shown verbatim.
  Future<void> openContextDialog(
    WidgetTester tester,
    String lastUpdated,
  ) async {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[_agent('a1', 'Alpha')]);
    fake.jsonGet('/apps/all', <dynamic>[]);
    final runtime = {
      'agent': _agent('a1', 'Alpha'),
      'notes': <dynamic>[],
      'recent_actions': <dynamic>[],
      'open_tabs': <dynamic>[],
      'context_window': 4096,
    };
    fake.jsonGet('/agents/runtime', <dynamic>[runtime]);
    fake.jsonGet('/agents/a1/runtime', runtime);
    fake.jsonGet('/agents/a1/context', {
      'context': 'Agent context body',
      'last_updated': lastUpdated,
    });
    fake.jsonGet('/agents/a1/alarms', {'alarms': <dynamic>[]});
    fake.jsonGet('/stats/timing/by-agent', {'agents': <String, dynamic>{}});
    fake.jsonGet('/stats/tokens/by-agent', {'agents': <String, dynamic>{}});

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
    await tester.tap(find.widgetWithText(ListTile, 'Alpha').last);
    await settle(tester);
    await settle(tester);
    final chip = find.widgetWithText(FilterChip, 'Context');
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await settle(tester);
    await settle(tester);
  }

  /// A UTC `Z` timestamp renders as a readable date plus an explicit UTC zone,
  /// never the raw ISO string. Fails on the pre-fix code (raw string shown).
  testWidgets('context dialog humanises a UTC timestamp', (tester) async {
    const raw = '2026-11-26T10:00:00Z';
    await withFakeHttp(fake, () async {
      await openContextDialog(tester, raw);
    });
    expect(find.text('Context — Alpha'), findsOneWidget);
    expect(
      find.text('Last updated: 26 Nov 2026, 10:00:00 UTC'),
      findsOneWidget,
      reason: 'last_updated must be humanised, not shown as a raw ISO string',
    );
    expect(find.text('Last updated: $raw'), findsNothing);
  });

  /// A non-zero offset with fractional seconds keeps the backend's wall-clock
  /// time and zone instead of shifting into device-local time or dropping the
  /// zone. This is the case a bare `replaceFirst('T', ' ')` chain got wrong.
  testWidgets('context dialog preserves a non-UTC offset', (tester) async {
    const raw = '2026-11-26T10:30:45.123456+02:30';
    await withFakeHttp(fake, () async {
      await openContextDialog(tester, raw);
    });
    expect(find.text('Context — Alpha'), findsOneWidget);
    expect(
      find.text('Last updated: 26 Nov 2026, 10:30:45 UTC+02:30'),
      findsOneWidget,
      reason: 'the backend wall-clock time and zone must be preserved',
    );
    expect(find.text('Last updated: $raw'), findsNothing);
  });

  /// A malformed value degrades to the shared neutral placeholder rather than
  /// echoing technical text onto the dialog (AppTimeFormat's contract).
  testWidgets('context dialog does not echo a malformed timestamp',
      (tester) async {
    const raw = 'not-a-timestamp';
    await withFakeHttp(fake, () async {
      await openContextDialog(tester, raw);
    });
    expect(find.text('Context — Alpha'), findsOneWidget);
    expect(find.text('Last updated: —'), findsOneWidget);
    expect(find.text('Last updated: $raw'), findsNothing);
  });
}
