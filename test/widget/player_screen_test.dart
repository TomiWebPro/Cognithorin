import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/world/player_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

void main() {
  testWidgets('shows what passed between you and this agent only', (
    tester,
  ) async {
    const box = '/player/apps/agent_mail/actions'; // no-app-id:allow
    final fake = FakeHttp()
      ..jsonPost('$box/inbox', {
        'success': true,
        'messages': [
          {'from': 'a1', 'subject': 're', 'body': 'yes', 'created_at': '2'},
          {'from': 'zz', 'subject': 'other', 'body': 'no', 'created_at': '3'},
        ],
      })
      ..jsonPost('$box/sent', {
        'success': true,
        'messages': [
          {'to': 'a1', 'subject': 'hi', 'body': 'there', 'created_at': '1'},
        ],
      });

    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerScreen(
            apiClient: ApiClient()..setBaseUrl('http://localhost:4464'),
            agentId: 'a1',
            agentName: 'Ada',
          ),
        ),
      );
      await tester.pumpAndSettle();
    });

    expect(find.text('hi\nthere'), findsOneWidget);
    expect(find.text('re\nyes'), findsOneWidget);
    expect(find.text('other\nno'), findsNothing);
  });
}
