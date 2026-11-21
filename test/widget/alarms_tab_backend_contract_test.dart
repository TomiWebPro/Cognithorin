import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/settings/tabs/alarms_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Tripwire for the real `DELETE /alarms/{alarm_id}` contract. Since commit
/// 75e87f5 (Issue #145) the backend declares a bare `agent_id: str` query
/// parameter; omitting it returns FastAPI 422 and the optimistic cancel is
/// rolled back. `AlarmsTab._cancelAlarm` builds a path-only URL, and
/// `ApiClient.delete` has no query-parameter hook. See UX-REVIEW.md entry
/// "Alarm cancel omits the required agent_id query parameter". This test locks
/// the CURRENT behavior so a fix fails loudly and forces the expectation below
/// to be inverted. Fully hermetic: in-memory [FakeHttp], no socket or storage.

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late List<AgentRecord> agents;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    agents = [AgentRecord(agentId: 'a1', name: 'Alpha')];
    fake.jsonGet('/agents/a1/alarms', {
      'alarms': [
        {
          'id': 'x1',
          'message': 'Standup',
          'alarm_time': '2026-06-09T10:00:00+00:00',
          'time_type': 'real',
          'triggered': false,
        }
      ],
    });
    fake.jsonDelete('/alarms/x1');
  });

  /// TRIPWIRE: the request URL is currently path-only, so the backend's
  /// required `?agent_id=a1` is absent. Once the tab appends the owner,
  /// expect `url.queryParameters['agent_id'] == 'a1'`.
  testWidgets('cancelling an alarm DELETEs without the required agent_id '
      'query parameter', (tester) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AlarmsTab(apiClient: apiClient, agents: agents),
          ),
        ),
      );
      await pumpSettled(tester);
    });

    expect(find.widgetWithText(ListTile, 'Standup'), findsOneWidget);

    await withFakeHttp(fake, () async {
      await tester.tap(find.byIcon(Icons.cancel));
      await pumpSettled(tester);
    });

    final del = fake.requests.lastWhere((r) => r.method == 'DELETE');
    expect(del.url.path, '/alarms/x1');
    expect(del.url.queryParameters['agent_id'], isNull,
        reason: 'backend requires ?agent_id=<owner> to cancel an alarm');
  });
}
