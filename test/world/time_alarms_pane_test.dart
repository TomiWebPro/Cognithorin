import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/loading_indicator.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/world/time_alarms_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The pane is purely presentational: it receives typed [TimeConfig] and
/// [AlarmRecord] values from the services, so these tests need no HTTP. They pin
/// the read-only contract and the independent section states; the end-to-end
/// wiring through `ApiClient` is covered in `test/widget/agent_world_screen_test.dart`.
void main() {
  Future<void> pumpPane(
    WidgetTester tester, {
    TimeConfig? timeConfig,
    List<AlarmRecord> alarms = const <AlarmRecord>[],
    bool timeLoading = false,
    bool alarmsLoading = false,
    String? timeError,
    String? alarmsError,
    int timeRetries = 0,
    int alarmRetries = 0,
    void Function()? onRetryTime,
    void Function()? onRetryAlarms,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TimeAlarmsPane(
              timeConfig: timeConfig,
              timeLoading: timeLoading,
              timeError: timeError,
              onRetryTime: onRetryTime ?? () => timeRetries++,
              alarms: alarms,
              alarmsLoading: alarmsLoading,
              alarmsError: alarmsError,
              onRetryAlarms: onRetryAlarms ?? () => alarmRetries++,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('renders the backend clock mapping and alarm rows read only',
      (tester) async {
    await pumpPane(
      tester,
      timeConfig: const TimeConfig(
        realEpoch: '2026-11-26T08:00:00Z',
        agentEpoch: '2026-11-26T10:00:00Z',
        ratio: 2.0,
      ),
      alarms: <AlarmRecord>[
        AlarmRecord(
          id: 'al1',
          agentId: 'a1',
          alarmTime: '2026-11-26T09:00:00Z',
          message: 'Standup',
          timeType: 'agent',
        ),
      ],
    );

    expect(find.text('Time & Alarms'), findsOneWidget);
    expect(find.text('Simulated clock'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Real epoch: 26 Nov 2026, 08:00:00 UTC')),
        findsOneWidget);
    expect(
        find.bySemanticsLabel(RegExp('Agent epoch: 26 Nov 2026, 10:00:00 UTC')),
        findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Time rate: 2× real time')),
        findsOneWidget);
    expect(find.text('2× real time'), findsOneWidget);

    expect(find.text('Alarms'), findsOneWidget);
    expect(find.text('Standup'), findsOneWidget);
    expect(find.textContaining('agent time'), findsOneWidget);
    expect(find.textContaining('Scheduled'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Alarm Standup.*agent time, Scheduled, read only')),
      findsOneWidget,
    );

    // A pane the user can only observe: no create/cancel/tick affordances.
    expect(find.byType(IconButton), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(Switch), findsNothing);
  });

  testWidgets('shows an explicit empty state for each empty section',
      (tester) async {
    await pumpPane(tester);

    expect(find.text('No clock configuration'), findsOneWidget);
    expect(find.text('The backend has not reported a time mapping.'),
        findsOneWidget);
    expect(find.text('No alarms'), findsOneWidget);
    expect(find.text('The agent has no scheduled alarms.'), findsOneWidget);
    expect(find.byType(ErrorWithRetry), findsNothing);
    expect(find.byType(LoadingIndicator), findsNothing);
  });

  testWidgets('a failing section is retried without hiding the healthy section',
      (tester) async {
    var timeRetries = 0;
    var alarmRetries = 0;
    await pumpPane(
      tester,
      timeError: 'clock endpoint down',
      alarms: <AlarmRecord>[
        AlarmRecord(
          id: 'al2',
          agentId: 'a1',
          alarmTime: '2026-11-26T12:00:00Z',
          message: 'Review',
        ),
      ],
      onRetryTime: () => timeRetries++,
      onRetryAlarms: () => alarmRetries++,
    );

    expect(find.byType(ErrorWithRetry), findsOneWidget);
    expect(find.textContaining('clock endpoint down'), findsOneWidget);
    expect(find.text('Review'), findsOneWidget);

    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await tester.pump();

    expect(timeRetries, 1);
    expect(alarmRetries, 0);
  });

  testWidgets('alarm errors retry independently of the clock', (tester) async {
    var alarmRetries = 0;
    await pumpPane(
      tester,
      timeConfig: const TimeConfig(ratio: 1.0),
      alarmsError: 'alarms endpoint down',
      onRetryAlarms: () => alarmRetries++,
    );

    expect(find.byType(ErrorWithRetry), findsOneWidget);
    expect(find.textContaining('alarms endpoint down'), findsOneWidget);
    expect(find.text('1× real time'), findsOneWidget);

    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await tester.pump();

    expect(alarmRetries, 1);
  });

  testWidgets('both sections announce their own loading state', (tester) async {
    await pumpPane(tester, timeLoading: true, alarmsLoading: true);

    expect(find.byType(LoadingIndicator), findsNWidgets(2));
    expect(
      find.bySemanticsLabel(RegExp('Loading simulated clock')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('Loading alarms')),
      findsOneWidget,
    );
    expect(find.text('No clock configuration'), findsNothing);
    expect(find.text('No alarms'), findsNothing);
  });
}
