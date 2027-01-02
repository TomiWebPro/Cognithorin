/// The fixed rules behind the Orbit view: what agents think, do and write, in
/// short plain sentences.
library;

import 'package:cognithor_frontend/orbit/orbit_engine.dart';
import 'package:cognithor_frontend/orbit/orbit_star.dart';
import 'package:cognithor_frontend/orbit/orbit_trail.dart';
import 'package:cognithor_frontend/orbit/orbit_words.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('thoughts', () {
    test('the last complete plain sentence is taken', () {
      expect(
        OrbitWords.thought('First I read the table. Now I compare the rows.'),
        'Now I compare the rows',
      );
      expect(OrbitWords.thought('先看表格。再按地区汇总。'), '再按地区汇总');
    });

    test('code, paths and lists are not shown', () {
      expect(
        OrbitWords.thought(
          'I will look it up.\n```json\n{"command": "open"}\n```',
        ),
        'I will look it up',
      );
      expect(OrbitWords.thought('{"a": [1, 2]}'), isNull);
      expect(OrbitWords.thought('- **Check** the totals'), 'Check the totals');
      expect(OrbitWords.thought(''), isNull);
    });

    test('long sentences are cut, wide characters count twice', () {
      expect(OrbitWords.clip('a' * 70).length, 65);
      expect(OrbitWords.clip('字' * 40).length, 33);
      expect(OrbitWords.clip('short'), 'short');
      // Never in the middle of a character.
      expect(OrbitWords.clip('😀' * 40, most: 4), '😀😀…');
    });
  });

  group('messages', () {
    test('a greeting is skipped', () {
      expect(
        OrbitWords.message('Hi! The chart is ready. Bye.'),
        'The chart is ready',
      );
      expect(
        OrbitWords.message('请复核第三季度的销量，重点看重复的行。'),
        startsWith('请复核第三季度的销量'),
      );
      expect(OrbitWords.message('  '), 'Sent a message');
    });

    test('receiver and text are found in both command forms', () {
      for (final key in ['action', 'params']) {
        final found = OrbitWords.commands(
          'Sending it.\n{"command": "execute", "app_id": "agent_chat", '
          '"$key": {"op": "send", "to": "b1", "body": "a {brace} \\" in it"}}',
        );
        expect(OrbitWords.sends(found.single), (
          to: 'b1',
          body: 'a {brace} " in it',
        ));
      }
      expect(
        OrbitWords.sends({
          'command': 'execute',
          'action': {'op': 'poll'},
        }),
        isNull,
      );
    });

    test('prose, lists of commands and broken text are survived', () {
      expect(OrbitWords.commands('a set {1, 2} and {"x": 1}'), isEmpty);
      expect(OrbitWords.commands('{"command": "op'), isEmpty);
      expect(
        OrbitWords.commands('[{"command": "a"}, {"command": "b"}]'),
        hasLength(2),
      );
    });
  });

  test('every step gets a plain description', () {
    String say(String command, [String? app, Map<String, dynamic>? with_]) =>
        OrbitWords.action(command, app, with_ ?? const {}).text;
    expect(say('create_note'), 'Writing a note');
    expect(say('append_diary'), 'Writing in the diary');
    expect(say('set_alarm'), 'Setting an alarm');
    expect(say('open_app', 'csv_table'), 'Opening Csv Table');
    expect(say('execute', 'web_search'), 'Searching with Web Search');
    expect(
      say('execute', 'text_tool', {
        'action': {'op': 'write'},
      }),
      'Writing with Text Tool',
    );
    expect(say('execute', 'git'), 'Working with Git');
    expect(say('whatever'), 'Taking the next step');
  });

  group('a run', () {
    late OrbitTrail trail;
    var seq = 0;
    final uses = <OrbitUse>[];
    List<OrbitNews> read(String type, [Map<String, dynamic> data = const {}]) {
      final all = trail.read({
        'v': 1,
        'seq': ++seq,
        'run_id': 'r',
        'agent_id': 'a',
        'type': type,
        'data': data,
      }).toList();
      uses.addAll([for (final news in all) ?news.use]);
      return [
        for (final news in all)
          if (news.use == null) news,
      ];
    }

    setUp(() {
      seq = 0;
      uses.clear();
      trail = OrbitTrail(
        runId: 'r',
        agentId: 'a',
        resolve: (who) => {'b', 'Beacon'}.contains(who) ? 'b' : null,
      );
    });

    test('is told step by step', () {
      expect(read('run_started').single.started, isTrue);
      read('turn_started');
      expect(read('inference_started').single.line, 'Thinking');
      // Half a sentence is not shown.
      expect(read('reasoning_delta', {'text': 'I check the to'}), isEmpty);
      expect(
        read('reasoning_delta', {'text': 'tals. '}).single.line,
        'I check the totals',
      );
      read('content_delta', {
        'text':
            '{"command": "execute", "app_id": "agent_chat", "action": '
            '{"op": "send", "to": "Beacon", "body": "Please check row 7."}}',
      });
      read('inference_finished');
      final sent = read('tool_finished', {
        'command': 'execute',
        'app_id': 'agent_chat',
        'ok': true,
      }).single;
      expect(
        (sent.to, sent.message, sent.step),
        ('b', 'Please check row 7', true),
      );
      expect(read('run_ended', {'status': 'completed'}).single.line, 'Done');

      expect(trail.running, isFalse);
      expect(
        [for (final s in trail.steps) s.doing],
        [OrbitDoing.thinking, OrbitDoing.message, OrbitDoing.done],
      );
      expect(trail.steps.first.raw, 'I check the totals. ');
      expect(trail.steps.first.turn, 1);
    });

    test('an app is named although the server shortens the command', () {
      read('inference_started');
      read('content_delta', {
        'text': '{"command": "open_app", "app_id": "agent_chat"}',
      });
      read('inference_finished');
      expect(
        read('tool_finished', {'command': 'open', 'ok': true}).single.line,
        'Opening Agent Chat',
      );
    });

    test('a program on this computer is in use from asking to the answer', () {
      const stars = [
        OrbitStar(id: 'ollama', label: 'Ollama', provider: 'ollama'),
        OrbitStar(
          id: 'comfyui',
          label: 'ComfyUI',
          kind: 'image',
          app: 'local_tools',
          tasks: ['draw'],
        ),
      ];
      read('inference_started');
      read('content_delta', {
        'text':
            '{"command": "execute", "app_id": "local_tools", "action": '
            '{"action": "draw", "prompt": "a lighthouse"}}',
      });
      read('inference_finished');
      read('tool_finished', {
        'command': 'execute',
        'app_id': 'local_tools',
        'ok': true,
      });
      expect(
        [
          for (final use in uses)
            (use.among(stars, 'ollama::llama4')?.id, use.begins),
        ],
        [
          ('ollama', true),
          ('ollama', false),
          ('comfyui', true),
          ('comfyui', false),
        ],
      );
      // The model of somebody else is not this star.
      expect(uses.first.among(stars, 'hub::llama4'), isNull);
    });

    test('a failed step says so and delivers nothing', () {
      read('inference_started');
      read('content_delta', {
        'text':
            '{"command": "execute", "app_id": "agent_chat", "action": '
            '{"to": "b", "body": "x"}}',
      });
      read('inference_finished');
      final news = read('tool_finished', {
        'command': 'execute',
        'app_id': 'agent_chat',
        'ok': false,
      }).single;
      expect(news.to, isNull);
      expect(news.doing, OrbitDoing.failed);
      expect(trail.steps.last.ok, isFalse);
    });

    test('a used-up plan and a lost sign-in are named', () {
      for (final (why, line) in [
        (
          'The limit of the ChatGPT plan is reached. See https://chatgpt.com',
          'The plan is used up for now',
        ),
        (
          "Claude Code did not answer: You've hit your limit · resets 3pm",
          'The plan is used up for now',
        ),
        (
          'The ChatGPT sign-in has ended. Sign in again.',
          'Needs you to sign in again',
        ),
        (
          'Claude Code did not answer: Not logged in · Please run /login',
          'Needs you to sign in again',
        ),
        ('boom', 'Something went wrong'),
      ]) {
        expect(read('error', {'error': why}).single.line, line);
      }
    });

    test('a model that hides its thinking is described as such', () {
      read('inference_started');
      read('inference_finished', {'reasoning_present': true});
      expect(trail.steps.single.text, startsWith('Thought it over.'));
      expect(trail.hasContent, isFalse);
    });

    test('events of other runs, old ones and broken ones are ignored', () {
      read('run_started');
      for (final (key, value) in [
        ('v', 2),
        ('seq', 1),
        ('seq', 'x'),
        ('run_id', 'other'),
        ('agent_id', 'other'),
      ]) {
        final event = <String, dynamic>{
          'v': 1,
          'seq': 9,
          'run_id': 'r',
          'agent_id': 'a',
          'type': 'cancelled',
          'data': null,
          key: value,
        };
        expect(trail.read(event), isEmpty, reason: '$key $value');
      }
      expect(trail.running, isTrue);
    });
  });
}
