/// Hermetic tripwires for two settings-tab behaviours caused by malformed
/// backend payloads. Their fixes live on sibling branches but are not merged
/// into this branch:
///   * `7825198` (fe-settings) — harden config-schema list reads against
///     scalar/string payloads;
///   * `8bdc007` (fe-settings) — harden the alarm "triggered" flag against
///     stringified payloads.
///
/// Today `AppsTab` casts `manifest['config_schema']` (and `parameters`/
/// `outputs`) straight to `List<dynamic>?`, so a scalar value throws a
/// `TypeError` out of the Details/Configure button's `onPressed` and takes
/// down the interaction. `AlarmsTab` uses `alarm['triggered'] == true`, so a
/// cached/hand-edited `"true"` renders a fired alarm as still pending, with an
/// orange icon and a Cancel action the backend would reject.
///
/// These tests lock the CURRENT behaviour via in-memory fakes only (no socket,
/// platform channel or secure storage). Once a fix lands, invert them to
/// assert the defensive reader's fallback. See UX-REVIEW.md for the filed bugs.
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

  group('AppsTab scalar config_schema (tripwire)', () {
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

    testWidgets('Details throws a TypeError and opens no dialog', (tester) async {
      await pumpTab(tester);

      final errors = await tapCapturingErrors(
        tester,
        find.widgetWithText(TextButton, 'Details'),
      );

      expect(errors, isNotEmpty);
      expect(errors.first.exception, isA<TypeError>());
      // showDialog is never reached: no detail rows appear.
      expect(find.text('App ID'), findsNothing);
    });

    testWidgets('Configure throws a TypeError and opens no dialog',
        (tester) async {
      await pumpTab(tester);

      final errors = await tapCapturingErrors(
        tester,
        find.byTooltip('Configure'),
      );

      expect(errors, isNotEmpty);
      expect(errors.first.exception, isA<TypeError>());
      expect(find.text('Configure Broken App for Alpha'), findsNothing);
    });
  });

  group('AlarmsTab stringified triggered flag (tripwire)', () {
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

    testWidgets('a string "true" renders as pending with a Cancel action',
        (tester) async {
      await pumpAlarms(tester, triggered: 'true');

      expect(find.text('Fired alarm'), findsOneWidget);
      // `== true` is false for the string, so the fired state is lost.
      expect(find.text('Triggered'), findsNothing);
      expect(find.byIcon(Icons.alarm), findsOneWidget);
      expect(find.byIcon(Icons.alarm_off), findsNothing);
      expect(find.byIcon(Icons.cancel), findsOneWidget);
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
