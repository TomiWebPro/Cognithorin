import 'package:cognithor_frontend/world/agent_history_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a run is rebuilt turn by turn from events and its record', () {
    final turns = runTurns(
      [
        {'type': 'run_started', 'data': {}},
        {
          'type': 'turn_started',
          'data': {'turn': 1},
        },
        {
          'type': 'reasoning_delta',
          'data': {'text': 'look '},
        },
        {
          'type': 'reasoning_delta',
          'data': {'text': 'first'},
        },
        {
          'type': 'turn_started',
          'data': {'turn': 2},
        },
        {
          'type': 'content_delta',
          'data': {'text': 'done'},
        },
      ],
      [
        {
          'response': '',
          'command_results': [
            {
              'command': 'execute',
              'data': {'success': true},
            },
          ],
        },
        {'response': 'ignored, the events have the reply'},
      ],
    );

    expect(turns.map((t) => t.thinking), ['look first', '']);
    expect(turns.map((t) => t.reply), ['', 'done']);
    expect(turns.first.actions.single['command'], 'execute');
  });

  test('without events the record still shows what was said', () {
    final turns = runTurns(const [], [
      {'response': 'hello'},
    ]);

    expect(turns.single.reply, 'hello');
    expect(turns.single.thinking, '');
  });
}
