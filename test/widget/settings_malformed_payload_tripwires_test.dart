/// Hermetic coverage for two settings-tab behaviours caused by malformed
/// backend payloads, now hardened on the merged branch:
///   * `AppsTab._schemaList` coerces a scalar/string `config_schema`
///     (and `parameters`/`outputs`) to an empty list instead of throwing a
///     `TypeError` out of the Details/Configure button's `onPressed`;
///   * `AlarmsTab._alarmTriggered` parses stringified `"true"` (and 1/yes)
///     instead of comparing with `== true`, so a fired alarm no longer renders
///     as pending with a Cancel action the backend would reject.
///
/// These tests lock the defensive-reader contract via in-memory fakes only (no
/// socket, platform channel or secure storage). See UX-REVIEW.md for the filed
/// bugs.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/alarms_tab.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _FakeAppService extends AppService {
  _FakeAppService({required this.apps, required this.installed})
      : super(ApiClient());

  final List<AppRecord> apps;
  final List<AgentAppRecord> installed;

  @override
  Future<List<AppRecord>> getApps({bool all = false}) async => apps;

  @override
  Future<List<AgentAppRecord>> getAgentApps(
    String agentId, {
    bool enabledOnly = false,
  }) =>
      Future.value(List<AgentAppRecord>.of(installed));
}

void main() {
  final cache = DataCache.instance;

  setUp(() => cache.invalidateAll());
  tearDown(() => cache.invalidateAll());

  /// Taps [finder] while routing Flutter framework errors into [captured] so
  /// the thrown TypeError becomes an assertion instead of a test failure.
  Future<List<FlutterErrorDetails>> tapCapturingErrors(
    WidgetTester tester,
    Finder finder,
  ) async {
    final captured = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = captured.add;
    try {
      await tester.ensureVisible(finder);
      await pumpSettled(tester);
      await tester.tap(finder);
      await pumpSettled(tester);
    } finally {
      FlutterError.onError = previous;
    }
    return captured;
  }

  group('AppsTab scalar config_schema (hardened)', () {
    late _FakeAppService apps;
    final agents = [AgentRecord(agentId: 'a1', name: 'Alpha')];

    setUp(() {
      apps = _FakeAppService(
        apps: [
          AppRecord(
            appId: 'broken',
            name: 'Broken App',
            manifest: jsonEncode({
              'parameters': <dynamic>[],
              'outputs': <dynamic>[],
              'config_schema': 'not-a-list',
            }),
          ),
        ],
        installed: [
          AgentAppRecord(agentId: 'a1', appId: 'broken'),
        ],
      );
    });

    Future<void> pumpTab(WidgetTester tester) async {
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
      await tester.tap(find.byType(ExpansionTile).first);
      await pumpSettled(tester);
    }

    testWidgets('Details coerces the scalar and opens the dialog',
        (tester) async {
      await pumpTab(tester);

      final errors = await tapCapturingErrors(
        tester,
        find.widgetWithText(TextButton, 'Details'),
      );

      expect(errors, isEmpty);
      // The dialog renders with the scalar schema coerced to an empty list.
      expect(find.text('App ID'), findsOneWidget);
    });

    testWidgets('Configure coerces the scalar and reports no settings',
        (tester) async {
      await pumpTab(tester);

      final errors = await tapCapturingErrors(
        tester,
        find.byTooltip('Configure'),
      );

      // The scalar coerces to an empty schema, so instead of a dialog the tab
      // reports that there is nothing to configure — and nothing throws.
      expect(errors, isEmpty);
      expect(
        find.text('This app has no configurable settings'),
        findsOneWidget,
      );
      expect(find.text('Configure Broken App for Alpha'), findsNothing);
    });
  });

  group('AlarmsTab stringified triggered flag (hardened)', () {
    late FakeHttp fake;
    late ApiClient apiClient;

    setUp(() {
      fake = FakeHttp();
      apiClient = ApiClient();
    });

    Future<void> pumpAlarms(
      WidgetTester tester, {
      required Object triggered,
    }) async {
      fake.handle('GET', '/agents/a1/alarms', (_) async => FakeHttp.json(200, {
            'alarms': [
              {
                'id': 'x1',
                'message': 'Fired alarm',
                'alarm_time': '2026-06-09T10:00:00+00:00',
                'time_type': 'real',
                'triggered': triggered,
              },
            ],
          }));
      await withFakeHttp(fake, () async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AlarmsTab(
                apiClient: apiClient,
                agents: [AgentRecord(agentId: 'a1', name: 'Alpha')],
              ),
            ),
          ),
        );
        await pumpSettled(tester);
      });
    }

    testWidgets('a string "true" renders the triggered state', (tester) async {
      await pumpAlarms(tester, triggered: 'true');

      expect(find.text('Fired alarm'), findsOneWidget);
      // `_alarmTriggered` parses the string spelling, so the fired state is
      // kept: no Cancel action the backend would reject.
      expect(find.text('Triggered'), findsOneWidget);
      expect(find.byIcon(Icons.alarm_off), findsOneWidget);
      expect(find.byIcon(Icons.alarm), findsNothing);
      expect(find.byIcon(Icons.cancel), findsNothing);
    });

    testWidgets('a real boolean true still renders the triggered state',
        (tester) async {
      await pumpAlarms(tester, triggered: true);

      expect(find.text('Triggered'), findsOneWidget);
      expect(find.byIcon(Icons.alarm_off), findsOneWidget);
      expect(find.byIcon(Icons.cancel), findsNothing);
    });
  });
}
