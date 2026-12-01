import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cognithor_frontend/dashboard/message_composer.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/cancel_token.dart';

/// Frontend half of issue #354 (communication parity).
///
/// The backend half pins the scoped human-action gateway
/// (`test_api_human_action_gateway_fix.py`): a human-driven op and an
/// agent-driven op through the same handler produce the same bus state. This
/// file pins the UI half:
///
/// 1. The composer only offers the allowlisted communication apps/ops —
///    exactly the backend gateway's scope, no destructive or agent-only
///    controls.
/// 2. [AppService.runHumanAction] sends through the gateway route with the
///    gateway body shape (`{"params": ...}`), i.e. the same backend path as
///    agent communication, not a parallel one.
/// 3. A UI-sent message and an agent-sent message with the same bus content
///    parse to the same visible state (delivery status, rows, counts), and
///    the composer surfaces sent messages, replies, delivery status and
///    world-change deltas.
class _RecordingClient extends ApiClient {
  String? lastPath;
  Map<String, dynamic>? lastBody;
  Map<String, dynamic> nextResult = {'success': true, 'op': 'send'};

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
    bool notifyUnauthorized = true,
  }) async {
    lastPath = path;
    lastBody = body == null ? null : Map<String, dynamic>.from(body);
    return nextResult;
  }
}

void main() {
  group('human-action allowlist (mirrors backend gateway)', () {
    test('covers exactly the communication apps', () {
      expect(
        humanActionAllowlist.keys.toSet(),
        equals({'agent_mail', 'agent_chat'}),
      );
    });

    test('mail excludes destructive ops; chat excludes clear', () {
      expect(
        humanActionAllowlist['agent_mail'],
        equals({'inbox', 'sent', 'read', 'ack', 'send', 'reply'}),
      );
      expect(humanActionAllowlist['agent_chat'], equals({'poll', 'send'}));
    });

    test('agent-only tools are not drivable', () {
      for (final tool in [
        'write_to_file',
        'terminal',
        'edit_file',
        'code_exec',
        'delete',
        'clear',
      ]) {
        expect(
          isHumanDrivable(tool),
          isFalse,
          reason: '$tool must stay agent-only',
        );
      }
      expect(isHumanDrivable('agent_mail', 'delete'), isFalse);
      expect(isHumanDrivable('agent_mail', 'clear'), isFalse);
      expect(isHumanDrivable('agent_chat', 'clear'), isFalse);
      expect(isHumanDrivable('agent_mail', 'send'), isTrue);
      expect(isHumanDrivable('agent_chat', 'poll'), isTrue);
    });
  });

  group('runHumanAction gateway path', () {
    test('posts params through the human-action gateway route', () async {
      final client = _RecordingClient();
      final service = AppService(client);
      client.nextResult = {'success': true, 'op': 'send', 'id': 'm1'};

      final result = await service.runHumanAction(
        'agent-1',
        'agent_mail',
        'send',
        {'to': 'agent-2', 'subject': 'hi', 'body': 'hello'},
      );

      expect(
        client.lastPath,
        equals('/agents/agent-1/apps/agent_mail/actions/send'),
      );
      expect(
        client.lastBody,
        equals({
          'params': {'to': 'agent-2', 'subject': 'hi', 'body': 'hello'},
        }),
      );
      expect(result['success'], isTrue);
    });
  });

  group('UI/agent parity: same bus state, same visible state', () {
    test('human-sent and agent-sent results render identically', () {
      // The agent path returns the handler dict from `execute`; the human
      // path returns the same handler dict from the gateway. Same bus
      // content must parse to the same visible state.
      final agentResult = HumanActionResult.fromJson({
        'success': true,
        'op': 'send',
        'id': 'm7',
        'thread': 't3',
        'unread_count': 2,
        'messages': [
          {'id': 'm7', 'from': 'agent-1', 'subject': 'hi', 'body': 'hello'},
        ],
      });
      final uiResult = HumanActionResult.fromJson({
        'success': true,
        'op': 'send',
        'id': 'm7',
        'thread': 't3',
        'unread_count': 2,
        'messages': [
          {'id': 'm7', 'from': 'agent-1', 'subject': 'hi', 'body': 'hello'},
        ],
      });
      expect(uiResult.sameVisibleStateAs(agentResult), isTrue);
    });

    test('different bus states render differently', () {
      final a = HumanActionResult.fromJson({
        'success': true,
        'op': 'inbox',
        'unread_count': 1,
        'messages': [
          {'id': 'm1', 'from': 'agent-2', 'subject': 'a', 'body': 'x'},
        ],
      });
      final b = HumanActionResult.fromJson({
        'success': true,
        'op': 'inbox',
        'unread_count': 2,
        'messages': [
          {'id': 'm1', 'from': 'agent-2', 'subject': 'a', 'body': 'x'},
          {'id': 'm2', 'from': 'agent-2', 'subject': 'b', 'body': 'y'},
        ],
      });
      expect(a.sameVisibleStateAs(b), isFalse);
    });

    test('tolerant parse of verbatim handler echoes', () {
      final result = HumanActionResult.fromJson({
        'success': true,
        'op': 'poll',
        'new_count': '3',
        'messages': 'not-a-list',
      });
      expect(result.success, isTrue);
      expect(result.newCount, equals(3));
      expect(result.messages, isEmpty);
    });
  });

  group('MessageComposerScreen', () {
    Future<void> pumpHost(WidgetTester tester, HumanActionRunner runner) async {
      // The screen is a ListView: the default 800x600 test viewport leaves
      // the result/conversation cards below the fold and unbuilt (lazy
      // slivers), so give the test a tall surface that mounts everything.
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          home: MessageComposerScreen(
            apiClient: ApiClient(),
            agentId: 'agent-1',
            agentName: 'Test Agent',
            runner: runner,
          ),
        ),
      );
    }

    testWidgets('shows schema fields and sends through the gateway', (
      tester,
    ) async {
      String? gotApp;
      String? gotAction;
      Map<String, dynamic>? gotParams;
      await pumpHost(tester, (app, action, params) async {
        gotApp = app;
        gotAction = action;
        gotParams = params;
        return {
          'success': true,
          'op': 'send',
          'id': 'm9',
          'thread': 't9',
          'unread_count': 1,
        };
      });

      expect(find.text('Mail'), findsOneWidget);
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('To (agent id)'), findsOneWidget);
      expect(find.text('Subject'), findsOneWidget);

      await tester.enterText(find.byType(TextField).at(0), 'agent-2');
      await tester.enterText(find.byType(TextField).at(1), 'hi');
      await tester.enterText(find.byType(TextField).at(2), 'hello');
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();

      expect(gotApp, equals('agent_mail'));
      expect(gotAction, equals('send'));
      expect(gotParams?['to'], equals('agent-2'));
      expect(gotParams?['subject'], equals('hi'));
      expect(gotParams?['body'], equals('hello'));
      expect(find.text('Sent · send'), findsOneWidget);
      expect(find.textContaining('m9'), findsOneWidget);
      expect(find.textContaining('unread 1'), findsOneWidget);
    });

    testWidgets('never offers destructive or agent-only controls', (
      tester,
    ) async {
      await pumpHost(tester, (_, _, _) async => {'success': true});
      expect(find.text('Delete'), findsNothing);
      expect(find.text('Clear'), findsNothing);
      expect(find.text('Terminal'), findsNothing);
    });

    testWidgets(
      'chat keeps its transcript and send does not move poll cursor',
      (tester) async {
        final cursors = <Object?>[];
        await pumpHost(tester, (app, action, params) async {
          if (action == 'send') {
            return {'success': true, 'op': 'send', 'last_id': 'c9'};
          }
          cursors.add(params['last_id']);
          return {
            'success': true,
            'op': 'poll',
            'last_id': cursors.length == 1 ? 'c1' : 'c2',
            'messages': [
              {
                'id': cursors.length == 1 ? 'c1' : 'c2',
                'from': 'agent-2',
                'body': cursors.length == 1 ? 'first ping' : 'second ping',
              },
            ],
          };
        });
        await tester.tap(find.text('Chat'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Poll'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Send'));
        await tester.pumpAndSettle();
        expect(find.text('first ping'), findsOneWidget);
        await tester.tap(find.text('Poll'));
        await tester.pumpAndSettle();
        expect(cursors, [null, 'c1']);
        expect(find.text('first ping'), findsOneWidget);
        expect(find.text('second ping'), findsOneWidget);
      },
    );

    testWidgets('chat tab polls and shows transcript + wait hint', (
      tester,
    ) async {
      await pumpHost(tester, (app, action, _) async {
        expect(app, equals('agent_chat'));
        expect(action, equals('poll'));
        return {
          'success': true,
          'op': 'poll',
          'new_count': 1,
          'wait_hint': 'check back in 30s',
          'last_id': 'c5',
          'messages': [
            {'id': 'c5', 'from': 'agent-2', 'body': 'ping'},
          ],
        };
      });

      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Poll'));
      await tester.pumpAndSettle();

      expect(find.text('ping'), findsOneWidget);
      expect(find.textContaining('new 1'), findsOneWidget);
      expect(find.textContaining('30s'), findsOneWidget);
    });
  });
}
