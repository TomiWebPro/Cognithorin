import 'dart:async';
import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/settings/tabs/alarms_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// All requests go through the top-level `http.*` functions in [ApiClient], so
/// [withFakeHttp] keeps this widget fully offline and deterministic. No
/// mockito/mocktail is available in this project, hence the in-memory
/// [FakeHttp] transport.

String requestBody(FakeHttp fake) => (fake.requests.last as http.Request).body;

Map<String, dynamic> alarmJson({
  required String id,
  required String message,
  String alarmTime = '2026-06-09T10:00:00+00:00',
  String timeType = 'agent',
  bool triggered = false,
}) =>
    {
      'id': id,
      'message': message,
      'alarm_time': alarmTime,
      'time_type': timeType,
      'triggered': triggered,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late List<AgentRecord> agents;

  /// Mutable store backing the GET handler, so a create/cancel can change what
  /// the following reload returns without re-registering the route.
  late List<Map<String, dynamic>> alarms;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    agents = [
      AgentRecord(agentId: 'a1', name: 'Alpha'),
      AgentRecord(agentId: 'b2', name: 'Bravo'),
    ];
    alarms = <Map<String, dynamic>>[];
    fake.handle('GET', '/agents/a1/alarms', (_) async {
      return FakeHttp.json(200, {'alarms': alarms});
    });
  });

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.labelText == label,
      );

  /// Scopes a message assertion to the alarm row. The create dialog's
  /// EditableText briefly lingers during its dismissal animation and would
  /// otherwise also match a plain [find.text] for the same string.
  Finder alarmRow(String message) => find.widgetWithText(ListTile, message);

  Future<void> pumpAlarms(
    WidgetTester tester, {
    List<AgentRecord>? withAgents,
  }) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AlarmsTab(
              apiClient: apiClient,
              agents: withAgents ?? agents,
            ),
          ),
        ),
      );
      await pumpSettled(tester);
    });
  }

  Future<void> openCreateDialog(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.tap(find.byType(FloatingActionButton));
      await pumpSettled(tester);
    });
    expect(find.text('Create Alarm'), findsOneWidget);
  }

  Future<void> submitCreateDialog(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await pumpSettled(tester);
    });
  }

  group('AlarmsTab loading and empty states', () {
    testWidgets('renders each alarm with its status and time type',
        (tester) async {
      alarms = [
        alarmJson(id: 'x1', message: 'Standup', timeType: 'real'),
        alarmJson(id: 'x2', message: 'Done', triggered: true),
      ];

      await pumpAlarms(tester);

      expect(fake.callCount('GET', '/agents/a1/alarms'), 1);
      expect(find.text('Standup'), findsOneWidget);
      expect(
        find.textContaining('2026-06-09T10:00:00+00:00  |  real'),
        findsOneWidget,
      );
      expect(find.text('Done'), findsOneWidget);
      expect(find.text('Triggered'), findsOneWidget);
      expect(find.text('No alarms'), findsNothing);
      expect(find.text('No agents available'), findsNothing);
      // Only the un-triggered alarm offers a cancel action.
      expect(find.byIcon(Icons.cancel), findsOneWidget);
    });

    /// The row subtitle builds its text from two independent fallback chains:
    /// `alarm['alarm_time'] ?? alarm['time'] ?? ''` and
    /// `alarm['time_type'] ?? 'agent'`. Every other fixture supplies both
    /// primary keys, so a legacy server row carrying only `time` and no
    /// `time_type` had zero assertions. Lock that backward-compatible render:
    /// the legacy key wins when `alarm_time` is absent, and a missing type
    /// defaults to `agent` — while a modern row still prefers `alarm_time`.
    testWidgets('a legacy server row falls back to time and the agent type',
        (tester) async {
      alarms = [
        <String, dynamic>{
          'id': 'legacy',
          'message': 'Legacy',
          'time': '2026-07-01T08:00:00Z',
        },
        alarmJson(
          id: 'modern',
          message: 'Modern',
          alarmTime: '2026-07-02T09:00:00Z',
          timeType: 'real',
        ),
      ];

      await pumpAlarms(tester);

      expect(
        find.textContaining('2026-07-01T08:00:00Z  |  agent'),
        findsOneWidget,
      );
      expect(
        find.textContaining('2026-07-02T09:00:00Z  |  real'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows the empty state when the agent has no alarms',
        (tester) async {
      await pumpAlarms(tester);

      expect(find.text('No alarms'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });

    testWidgets('shows a message and performs no request without agents',
        (tester) async {
      await pumpAlarms(tester, withAgents: <AgentRecord>[]);

      expect(find.text('No agents available'), findsOneWidget);
      // The tab best-effort reads GET /time/config on init to drive the
      // agent-clock hint; with no agents it must issue no ALARMS request.
      expect(
        fake.requests.where((r) => r.url.path.endsWith('/alarms')),
        isEmpty,
      );
      expect(find.byType(FloatingActionButton), findsNothing);
    });

    testWidgets('switching agents reloads that agent\'s alarms', (tester) async {
      fake.jsonGet('/agents/b2/alarms', {
        'alarms': [alarmJson(id: 'b9', message: 'Bravo Alarm')],
      });

      await pumpAlarms(tester);
      expect(find.text('No alarms'), findsOneWidget);

      await withFakeHttp(fake, () async {
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await pumpSettled(tester);
        await tester.tap(find.text('Bravo (b2)').last);
        await pumpSettled(tester);
      });

      expect(fake.callCount('GET', '/agents/b2/alarms'), 1);
      expect(find.text('Bravo Alarm'), findsOneWidget);
    });

    /// Mirrors the DiaryTab cancellation contract: switching agents cancels
    /// the in-flight first GET, so a late response for the old agent must not
    /// replace the rows just loaded for the new one.
    testWidgets('a stale first-agent response cannot overwrite the switched-to agent',
        (tester) async {
      final firstGate = Completer<http.StreamedResponse>();
      fake.handle('GET', '/agents/a1/alarms', (_) => firstGate.future);
      alarms = [alarmJson(id: 'a1', message: 'Alpha Alarm')];
      fake.jsonGet('/agents/b2/alarms', {
        'alarms': [alarmJson(id: 'b9', message: 'Bravo Alarm')],
      });

      await withFakeHttp(fake, () async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AlarmsTab(apiClient: apiClient, agents: agents),
            ),
          ),
        );
        await tester.pump();
      });

      // The first agent's request is still in flight: the spinner is shown.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await withFakeHttp(fake, () async {
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await pumpSettled(tester);
        await tester.tap(find.text('Bravo (b2)').last);
        await pumpSettled(tester);
      });

      expect(fake.callCount('GET', '/agents/b2/alarms'), 1);
      expect(alarmRow('Bravo Alarm'), findsOneWidget);
      expect(alarmRow('Alpha Alarm'), findsNothing);

      // The stale response lands late; the cancelled completer has already
      // discarded it, so Bravo's rows stay on screen.
      await withFakeHttp(fake, () async {
        firstGate.complete(FakeHttp.json(200, {
          'alarms': [alarmJson(id: 'stale', message: 'STALE Alarm')],
        }));
        await pumpSettled(tester);
      });

      expect(alarmRow('STALE Alarm'), findsNothing);
      expect(alarmRow('Bravo Alarm'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('AlarmsTab create', () {
    testWidgets('optimistically inserts a temp alarm, then the server row',
        (tester) async {
      final postGate = Completer<http.StreamedResponse>();
      fake.handle('POST', '/agents/a1/alarms', (_) => postGate.future);

      await pumpAlarms(tester);
      await openCreateDialog(tester);
      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Time'), '2027-06-09T11:00:00Z');
        await tester.enterText(fieldByLabel('Message'), 'Wake up');
        await pumpSettled(tester);
      });
      await submitCreateDialog(tester);

      // The POST is still pending: the optimistic temp row is visible.
      expect(fake.callCount('POST', '/agents/a1/alarms'), 1);
      expect(jsonDecode(requestBody(fake)), {
        'time': '2027-06-09T11:00:00Z',
        'message': 'Wake up',
        'time_type': 'agent',
      });
      expect(alarmRow('Wake up'), findsOneWidget);
      expect(
        find.textContaining('2027-06-09T11:00:00Z  |  agent'),
        findsOneWidget,
      );

      // Server confirms; the reload replaces the temp row with the real one.
      alarms = [alarmJson(id: 'real-1', message: 'Wake up', alarmTime: '2027-06-09T11:00:00Z')];
      await withFakeHttp(fake, () async {
        postGate.complete(FakeHttp.json(200, {'id': 'real-1'}));
        await pumpSettled(tester);
      });

      expect(fake.callCount('GET', '/agents/a1/alarms'), 2);
      expect(alarmRow('Wake up'), findsOneWidget);
      expect(find.byIcon(Icons.cancel), findsOneWidget);
    });

    /// Mirrors NotesTab's optimistic-row lock: the just-inserted temp alarm is
    /// dimmed while its POST is in flight and becomes fully opaque once the
    /// reload replaces it with the server row. This is the visible affordance
    /// added with the optimistic-update UX overhaul and had no assertion here.
    testWidgets('the optimistic temp row is dimmed until the server confirms',
        (tester) async {
      final postGate = Completer<http.StreamedResponse>();
      fake.handle('POST', '/agents/a1/alarms', (_) => postGate.future);

      await pumpAlarms(tester);
      await openCreateDialog(tester);
      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Time'), '2027-06-09T11:00:00Z');
        await tester.enterText(fieldByLabel('Message'), 'Wake up');
        await pumpSettled(tester);
      });
      await submitCreateDialog(tester);

      // POST still pending: the temp row carries the "pending" opacity.
      expect(fake.callCount('POST', '/agents/a1/alarms'), 1);
      expect(alarmRow('Wake up'), findsOneWidget);
      expect(
        find.ancestor(
          of: alarmRow('Wake up'),
          matching: find.byWidgetPredicate(
            (w) => w is Opacity && w.opacity == 0.6,
          ),
        ),
        findsOneWidget,
      );

      // Server confirms; the reloaded real row is fully opaque again.
      alarms = [
        alarmJson(
          id: 'real-1',
          message: 'Wake up',
          alarmTime: '2027-06-09T11:00:00Z',
        ),
      ];
      await withFakeHttp(fake, () async {
        postGate.complete(FakeHttp.json(200, {'id': 'real-1'}));
        await pumpSettled(tester);
      });

      expect(fake.callCount('GET', '/agents/a1/alarms'), 2);
      expect(alarmRow('Wake up'), findsOneWidget);
      expect(
        find.ancestor(
          of: alarmRow('Wake up'),
          matching: find.byWidgetPredicate(
            (w) => w is Opacity && w.opacity < 1.0,
          ),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the Time Type dropdown maps to time_type in the payload',
        (tester) async {
      final postGate = Completer<http.StreamedResponse>();
      fake.handle('POST', '/agents/a1/alarms', (_) => postGate.future);

      await pumpAlarms(tester);
      await openCreateDialog(tester);
      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Time'), '2026-06-09T12:00:00Z');
        await tester.enterText(fieldByLabel('Message'), 'Meeting');

        // The screen has an agent picker too, so scope the dropdown lookup to
        // the dialog and select "Real Time" rather than accepting the default.
        final timeTypeDropdown = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(DropdownButtonFormField<String>),
        );
        expect(timeTypeDropdown, findsOneWidget);
        await tester.tap(timeTypeDropdown);
        await pumpSettled(tester);
        await tester.tap(find.text('Real Time').last);
        await pumpSettled(tester);
      });
      await submitCreateDialog(tester);

      expect(fake.callCount('POST', '/agents/a1/alarms'), 1);
      expect(jsonDecode(requestBody(fake)), {
        'time': '2026-06-09T12:00:00Z',
        'message': 'Meeting',
        'time_type': 'real',
      });
      // The optimistic row reflects the chosen type while the POST is pending.
      expect(
        find.textContaining('2026-06-09T12:00:00Z  |  real'),
        findsOneWidget,
      );

      // Server confirms; the reloaded row keeps the selected time type.
      alarms = [
        alarmJson(
          id: 'real-2',
          message: 'Meeting',
          alarmTime: '2026-06-09T12:00:00Z',
          timeType: 'real',
        ),
      ];
      await withFakeHttp(fake, () async {
        postGate.complete(FakeHttp.json(200, {'id': 'real-2'}));
        await pumpSettled(tester);
      });

      expect(fake.callCount('GET', '/agents/a1/alarms'), 2);
      expect(alarmRow('Meeting'), findsOneWidget);
      expect(
        find.textContaining('2026-06-09T12:00:00Z  |  real'),
        findsOneWidget,
      );
    });

    testWidgets('rolls back the temp alarm and shows an error when POST fails',
        (tester) async {
      fake.jsonPost('/agents/a1/alarms', {'detail': 'boom'}, statusCode: 500);

      await pumpAlarms(tester);
      await openCreateDialog(tester);
      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Time'), '2027-06-09T11:00:00Z');
        await tester.enterText(fieldByLabel('Message'), 'Wake up');
        await pumpSettled(tester);
      });
      await submitCreateDialog(tester);

      expect(fake.callCount('POST', '/agents/a1/alarms'), 1);
      expect(alarmRow('Wake up'), findsNothing);
      expect(find.text('No alarms'), findsOneWidget);
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
    });
  });

  /// The Create dialog's Cancel action is a pure `Navigator.pop`. The optimistic
  /// insert + reload and the failed-POST rollback are locked above, but simply
  /// dismissing the dialog had no assertion: an accidental write or temp row
  /// would go unnoticed.
  group('AlarmsTab create dialog cancel is a no-op', () {
    testWidgets('cancelling Create Alarm inserts nothing and POSTs nothing',
        (tester) async {
      alarms = [alarmJson(id: 'x1', message: 'Standup')];

      await pumpAlarms(tester);
      await openCreateDialog(tester);
      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Time'), '2027-06-09T11:00:00Z');
        await tester.enterText(fieldByLabel('Message'), 'Wake up');
        await pumpSettled(tester);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        // Let the dialog route finish popping; pumpSettled's few frames leave
        // its title Text still mounted during the reverse transition.
        await tester.pumpAndSettle();
      });

      expect(find.text('Create Alarm'), findsNothing);
      expect(fake.callCount('POST', '/agents/a1/alarms'), 0);
      expect(alarmRow('Wake up'), findsNothing);
      // The pre-existing row is untouched: no optimistic temp row, no reload.
      expect(alarmRow('Standup'), findsOneWidget);
      expect(fake.callCount('GET', '/agents/a1/alarms'), 1);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  group('AlarmsTab cancel', () {
    testWidgets('optimistically removes an alarm and confirms via DELETE',
        (tester) async {
      alarms = [alarmJson(id: 'alarm-9', message: 'Standup')];
      final deleteGate = Completer<http.StreamedResponse>();
      fake.handle('DELETE', '/alarms/alarm-9', (_) => deleteGate.future);

      await pumpAlarms(tester);
      expect(find.text('Standup'), findsOneWidget);

      await withFakeHttp(fake, () async {
        await tester.tap(find.byIcon(Icons.cancel));
        await pumpSettled(tester);
      });

      // Optimistic removal is observable while the DELETE is in flight.
      expect(fake.callCount('DELETE', '/alarms/alarm-9'), 1);
      expect(find.text('Standup'), findsNothing);

      alarms = <Map<String, dynamic>>[];
      await withFakeHttp(fake, () async {
        deleteGate.complete(FakeHttp.json(200, <String, dynamic>{}));
        await pumpSettled(tester);
      });

      expect(find.text('No alarms'), findsOneWidget);
    });

    testWidgets('restores the alarm and shows an error when DELETE fails',
        (tester) async {
      alarms = [alarmJson(id: 'alarm-9', message: 'Standup')];
      fake.jsonDelete('/alarms/alarm-9', statusCode: 500);

      await pumpAlarms(tester);
      await withFakeHttp(fake, () async {
        await tester.tap(find.byIcon(Icons.cancel));
        await pumpSettled(tester);
      });

      expect(fake.callCount('DELETE', '/alarms/alarm-9'), 1);
      expect(find.text('Standup'), findsOneWidget);
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
    });
  });
}
