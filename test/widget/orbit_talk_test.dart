/// Taking part in the Orbit view: writing to an agent from its drawer, and
/// joining the strands as one more.
library;

import 'dart:async';

import 'package:cognithor_frontend/dashboard/agent_world_screen.dart';
import 'package:cognithor_frontend/l10n/l10n.dart';
import 'package:cognithor_frontend/orbit/orbit_bar.dart';
import 'package:cognithor_frontend/orbit/orbit_choices.dart';
import 'package:cognithor_frontend/orbit/orbit_drawer.dart';
import 'package:cognithor_frontend/orbit/orbit_screen.dart';
import 'package:cognithor_frontend/orbit/orbit_self.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/cancel_token.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _Run {
  _Run(this.id, this.who, this.goal);
  final String id, who, goal;
  String status = 'running';
  String? answer, error;
  final List<Map<String, dynamic>> events = [];

  void tell(String type, [Map<String, dynamic> data = const {}]) => events.add({
    'v': 1,
    'seq': events.length + 1,
    'run_id': id,
    'agent_id': who,
    'type': type,
    'data': data,
  });

  void end(String words, {String status = 'completed'}) {
    tell('run_ended', {'status': status});
    this.status = status;
    answer = words;
  }

  Map<String, dynamic> get json => {
    'run_id': id,
    'agent_id': who,
    'goal': goal,
    'status': status,
    'error': error,
    'final_response': ?answer,
  };
}

/// Keeps runs as the backend does: one after another for each agent.
class _Server extends ApiClient {
  final List<String> agents = ['Atlas', 'Beacon'];
  final Map<String, List<_Run>> runs = {};
  final List<(String, Map<String, dynamic>?)> posts = [];

  /// What happens to the next message, after it was taken or instead.
  Object? refuse, loseReply;
  bool showNotes = true;

  _Run begin(String who, String goal) {
    final all = runs[who] ??= [], run = _Run('$who-${all.length}', who, goal);
    all.add(run);
    return run..tell('run_started');
  }

  List<String> get goals => [
    for (final (path, body) in posts)
      if (path.endsWith('/runs')) body!['goal'] as String,
  ];

  @override
  Future<List<dynamic>> getList(
    String path, {
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async => !path.contains('runtime')
      ? const []
      : [
          for (final who in agents)
            {
              'agent': {
                'agent_id': who,
                'name': who,
                'status': 'active',
                'model_ref': 'hub::anthropic/claude-opus-5-6',
                'show_notes': showNotes,
              },
              'recent_actions': const [],
              'notes': [
                {'id': 'n', 'title': 'Shopping', 'content': 'Milk and bread'},
              ],
              'notes_count': 1,
              'open_tabs': [
                {'tab_id': 't', 'app_id': 'web_page', 'label': 'The menu'},
              ],
              'enabled_apps_count': 4,
              'installed_apps_count': 9,
            },
        ];

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async {
    final parts = path.split('/');
    if (parts.length < 4 || parts[3] != 'runs') return {};
    final all = runs[parts[2]] ?? const [];
    return parts.length == 4
        ? {'run': all.lastOrNull?.json}
        : all.firstWhere((r) => r.id == parts[4]).json;
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async {
    posts.add((path, body));
    final who = path.split('/')[2], no = refuse, lost = loseReply;
    refuse = loseReply = null;
    if (no != null) throw no;
    if (path.endsWith('/cancel')) {
      final run = runs[who]!.last..tell('cancelled');
      return (run..status = 'cancelled').json;
    }
    if (!path.endsWith('/runs')) return {'note_id': 'n2', ...?body};
    final run = begin(who, body!['goal'] as String);
    if (lost != null) throw lost;
    return run.json;
  }

  @override
  Stream<Map<String, dynamic>> eventStream(
    String path, {
    required int afterSeq,
    required http.Client client,
    bool follow = true,
  }) async* {
    final parts = path.split('/');
    final run = runs[parts[2]]!.firstWhere((r) => r.id == parts[4]);
    for (final event in [...run.events]) {
      if (event['seq'] as int > afterSeq) yield event;
    }
  }
}

/// A name in the picture. The line below it shows one as well.
Finder strand(String name) => find.byElementPredicate(
  (e) =>
      e.widget is Text &&
      (e.widget as Text).data == name &&
      e.findAncestorWidgetOfExactType<OrbitBar>() == null,
);

void main() {
  late _Server server;
  final choices = OrbitChoices.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    choices.reset();
    AppLanguageChoice.instance.reset();
    server = _Server();
  });
  tearDown(() {
    choices.reset();
    AppLanguageChoice.instance.reset();
  });

  Future<void> wait(WidgetTester tester, double seconds) async {
    for (var t = 0.0; t < seconds; t += .2) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1280, 800),
    double text = 1,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
        home: OrbitScreen(apiClient: server),
      ),
    );
    await wait(tester, 6);
  }

  Future<void> close(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  final drawer = find.byType(OrbitDrawer);
  Finder inside(String text) =>
      find.descendant(of: drawer, matching: find.text(text));
  final field = find.descendant(of: drawer, matching: find.byType(TextField));
  String written(WidgetTester tester) =>
      tester.widget<TextField>(field).controller!.text;

  Future<void> say(WidgetTester tester, String words) async {
    await tester.enterText(field, words);
    await tester.tap(
      find.descendant(of: drawer, matching: find.byTooltip('Send')),
    );
    await wait(tester, .4);
  }

  testWidgets('a message starts the agent, and its answer comes back', (
    tester,
  ) async {
    await choices.setJoined(true);
    await open(tester);
    await wait(tester, 3);
    await tester.tap(strand('Atlas'));
    await wait(tester, 1);
    await say(tester, 'Hi. Please bring the coffee on Friday.');

    expect(server.goals, ['Hi. Please bring the coffee on Friday.']);
    expect(written(tester), isEmpty);
    await wait(tester, 3);
    expect(find.text('human → Atlas'), findsOneWidget);
    // Beside the helix and in the drawer.
    expect(
      find.text('Hi. Please bring the coffee on Friday.'),
      findsAtLeastNWidgets(2),
    );
    expect(inside('from human'), findsOneWidget);

    final run = server.runs['Atlas']!.single
      ..tell('inference_started')
      ..tell('content_delta', {'text': 'Gladly. I will be there at three.'})
      ..tell('inference_finished');
    await wait(tester, 2);
    run.end('Gladly. I will be there at three.');
    await wait(tester, 5);
    expect(find.text('Atlas → human'), findsOneWidget);
    // Once, as an answer and not as a thought as well.
    expect(inside('Gladly. I will be there at three.'), findsOneWidget);
    expect(inside('Thoughts 1'), findsNothing);

    // What was said stays when the next run begins.
    await say(tester, 'Thanks');
    await wait(tester, 1);
    expect(inside('Gladly. I will be there at three.'), findsOneWidget);
    expect(server.goals, hasLength(2));
    await close(tester);
  });

  testWidgets('words for a busy agent wait, and can be taken back', (
    tester,
  ) async {
    final run = server.begin('Atlas', 'The report');
    await open(tester);
    await tester.tap(strand('Atlas'));
    await wait(tester, 1);
    await say(tester, 'And then the title');
    await wait(tester, 3);
    expect(server.goals, isEmpty);
    expect(inside('And then the title'), findsOneWidget);
    expect(find.textContaining('Goes out when this work'), findsOneWidget);

    await tester.tap(find.byTooltip('Take it back'));
    await wait(tester, .4);
    expect(written(tester), 'And then the title');
    await say(tester, 'And then the title');
    await say(tester, 'In blue');

    run.end('Done so far.');
    await wait(tester, 4);
    expect(server.goals, ['And then the title\nIn blue']);
    expect(find.textContaining('Goes out when this work'), findsNothing);
    // Without having joined, nothing is drawn for the person.
    expect(find.text('human → Atlas'), findsNothing);
    await close(tester);
  });

  group('the line below the strands', () {
    final bar = find.byType(OrbitBar);
    final line = find.descendant(of: bar, matching: find.byType(TextField));
    Finder within(Finder what) => find.descendant(of: bar, matching: what);

    testWidgets('writes to whoever is chosen, without opening anything', (
      tester,
    ) async {
      await open(tester);
      expect(within(find.text('Atlas')), findsOneWidget);
      expect(tester.getCenter(bar).dx, moreOrLessEquals(1280 / 2, epsilon: .5));
      await tester.enterText(line, 'Is the menu ready?');
      await tester.tap(within(find.byTooltip('Write to')));
      await wait(tester, .6);
      await tester.tap(find.text('Beacon').last);
      await wait(tester, .6);
      // What was written stays when somebody else is chosen.
      expect(within(find.text('Is the menu ready?')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await wait(tester, .6);
      expect(server.posts.single.$1, contains('Beacon'));
      expect(server.goals, ['Is the menu ready?']);
      expect(tester.widget<TextField>(line).controller!.text, isEmpty);
      expect(drawer, findsNothing);

      server.runs['Beacon']!.last.end('Yes, since noon.');
      await wait(tester, 5);
      final answer = within(find.text('Beacon: Yes, since noon.'));
      expect(answer, findsOneWidget);
      await tester.tap(answer);
      await wait(tester, 1);
      expect(inside('Yes, since noon.'), findsOneWidget);
      expect(answer, findsNothing);
      // Beside the drawer, and still below the middle.
      expect(
        tester.getTopRight(bar).dx,
        lessThan(tester.getTopLeft(drawer).dx),
      );
      expect(tester.getCenter(bar).dx, moreOrLessEquals(1280 / 2, epsilon: .5));
      await close(tester);
    });

    testWidgets('words for a busy agent wait and can be taken back', (
      tester,
    ) async {
      server.begin('Atlas', 'The report');
      await open(tester);
      await tester.enterText(line, 'And the cover?');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await wait(tester, 1);
      expect(server.goals, isEmpty);
      expect(within(find.textContaining('is at work')), findsOneWidget);
      await tester.tap(within(find.byTooltip('Take it back')));
      await wait(tester, .6);
      expect(tester.widget<TextField>(line).controller!.text, 'And the cover?');
      await close(tester);
    });

    testWidgets('a refusal is told, and Escape leads back to the picture', (
      tester,
    ) async {
      await open(tester);
      server.refuse = ApiException(403, 'Not allowed');
      await tester.enterText(line, 'Hello');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await wait(tester, 1);
      expect(tester.widget<TextField>(line).controller!.text, 'Hello');
      expect(within(find.byType(TextButton)), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await wait(tester, .6);
      expect(find.text('Back to the app'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await wait(tester, .6);
      expect(find.text('Back to the app'), findsOneWidget);
      await close(tester);
    });

    testWidgets('makes room for a keyboard, and for the drawer of a phone', (
      tester,
    ) async {
      await open(tester, size: const Size(360, 740));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await wait(tester, .6);
      expect(tester.getBottomLeft(bar).dy, lessThan(740 - 300));
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.tap(strand('Atlas').first, warnIfMissed: false);
      await wait(tester, 1);
      expect(drawer, findsOneWidget);
      expect(bar, findsNothing);
      await close(tester);
    });
  });

  testWidgets('a refusal gives the words back and says why', (tester) async {
    server.refuse = ApiException(422, 'no');
    await open(tester);
    await tester.tap(strand('Atlas'));
    await wait(tester, 1);
    await say(tester, 'Are you there?');
    await wait(tester, 1);
    expect(written(tester), 'Are you there?');
    expect(find.textContaining('422'), findsOneWidget);
    await wait(tester, 5);
    expect(server.goals, hasLength(1));
    await close(tester);
  });

  testWidgets('a lost reply does not make it go out twice', (tester) async {
    server.loseReply = TimeoutException('slow');
    await choices.setJoined(true);
    await open(tester);
    await tester.tap(strand('Atlas'));
    await wait(tester, 1);
    await say(tester, 'Are you there?');
    await wait(tester, 3);
    server.runs['Atlas']!.single.end('Yes.');
    await wait(tester, 6);
    expect(server.goals, ['Are you there?']);
    expect(inside('On its way…'), findsNothing);
    expect(written(tester), isEmpty);
    await close(tester);
  });

  testWidgets('words that did not arrive are sent again', (tester) async {
    server.refuse = ApiException(503, 'busy');
    await open(tester);
    await tester.tap(strand('Atlas'));
    await wait(tester, 1);
    await say(tester, 'Are you there?');
    await wait(tester, 3);
    expect(server.goals, hasLength(2));
    expect(server.runs['Atlas'], hasLength(1));
    await close(tester);
  });

  testWidgets('a run that breaks off is not passed over in silence', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(strand('Atlas'));
    await wait(tester, 1);
    await say(tester, 'Are you there?');
    server.runs['Atlas']!.single
      ..events.clear()
      ..status = 'failed'
      ..error = 'Agent run failed (KeyError)';
    await wait(tester, 6);
    expect(inside('Something went wrong'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a note and a stop reach an agent at work', (tester) async {
    server.begin('Atlas', 'The report');
    await choices.setJoined(true);
    await choices.setHumanName('Mika');
    await open(tester);
    await wait(tester, 3);
    await tester.tap(strand('Atlas'));
    await wait(tester, 1);
    await tester.tap(inside('Note'));
    await wait(tester, .2);
    await say(tester, 'The table has two sheets.');
    expect(server.posts.single.$1, '/agents/Atlas/notes');
    expect(server.posts.single.$2!['title'], 'Mika');
    expect(server.posts.single.$2!['content'], 'The table has two sheets.');
    await wait(tester, 3);
    expect(find.text('Mika → Atlas'), findsOneWidget);
    expect(find.text('A note: The table has two sheets.'), findsWidgets);

    await tester.tap(inside('Stop it'));
    await wait(tester, 4);
    expect(server.posts.last.$1, '/agents/Atlas/runs/Atlas-0/cancel');
    expect(find.text('Please stop'), findsWidgets);
    expect(inside('Stop it'), findsNothing);
    expect(server.goals, isEmpty);
    await close(tester);
  });

  testWidgets('no notes for an agent that does not see them', (tester) async {
    server.showNotes = false;
    await open(tester);
    await tester.tap(strand('Atlas'));
    await wait(tester, 1);
    expect(inside('Note'), findsNothing);
    await close(tester);
  });

  testWidgets('Enter sends, Shift and Enter does not, a draft is kept', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(strand('Atlas'));
    await wait(tester, 1);
    await tester.enterText(field, 'One');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await wait(tester, .4);
    expect(server.goals, isEmpty);

    // While an input method puts a word together, Enter belongs to it.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'ni hao',
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange(start: 0, end: 6),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await wait(tester, .4);
    expect(server.goals, isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await wait(tester, .5);
    expect(drawer, findsNothing);
    await tester.tap(strand('Atlas'));
    await wait(tester, .5);
    expect(written(tester), 'ni hao');
    await tester.enterText(field, 'Hello');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await wait(tester, .6);
    expect(server.goals, ['Hello']);
    await close(tester);
  });

  testWidgets('shows what the agent has, and leads to Agent World', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(strand('Beacon'));
    await wait(tester, 1);
    expect(inside('4/9'), findsOneWidget);
    expect(inside('Milk and bread'), findsNothing);
    await tester.tap(inside('Notes'));
    await tester.tap(inside('Open Tabs'));
    await wait(tester, .4);
    expect(inside('Milk and bread'), findsOneWidget);
    expect(inside('The menu'), findsOneWidget);

    await tester.ensureVisible(inside('Open in Agent World'));
    await tester.tap(inside('Open in Agent World'));
    await wait(tester, 1);
    expect(
      tester
          .widget<AgentWorldScreen>(find.byType(AgentWorldScreen))
          .initialAgentId,
      'Beacon',
    );
    await tester.pageBack();
    await wait(tester, 1);
    expect(drawer, findsOneWidget);
    await close(tester);
  });

  testWidgets('only the latest steps stand in the way of the rest', (
    tester,
  ) async {
    final run = server.begin('Atlas', 'The report');
    for (var i = 0; i < 10; i++) {
      run
        ..tell('inference_started')
        ..tell('reasoning_delta', {'text': 'This is thought number $i.\n'})
        ..tell('inference_finished');
    }
    await open(tester);
    await tester.tap(strand('Atlas'));
    await wait(tester, 1);
    expect(inside('This is thought number 9'), findsOneWidget);
    expect(inside('This is thought number 2'), findsNothing);
    await tester.ensureVisible(inside('4 earlier steps'));
    await tester.tap(inside('4 earlier steps'));
    await wait(tester, .4);
    await tester.scrollUntilVisible(
      inside('This is thought number 0'),
      200,
      scrollable: find
          .descendant(of: drawer, matching: find.byType(Scrollable))
          .first,
    );
    await close(tester);
  });

  testWidgets('one joins, takes a name and a colour, and leaves again', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(strand('Atlas'));
    await wait(tester, 1);
    await tester.tap(inside('Join the strands'));
    await wait(tester, 6);
    expect(choices.joined, isTrue);
    expect(find.text('You'), findsOneWidget);
    // In the middle, between the two agents.
    expect(tester.getCenter(find.text('You')).dx, closeTo(640, 1));

    await tester.tap(find.text('You'));
    await wait(tester, 1);
    final self = find.byType(OrbitSelfDrawer);
    expect(self, findsOneWidget);
    await tester.enterText(
      find.descendant(of: self, matching: find.byType(TextField)),
      'Mika',
    );
    await tester.tap(find.byTooltip('Jade'));
    await wait(tester, .6);
    expect(choices.humanName, 'Mika');
    expect(choices.humanColor, const Color(0xFF86BEA4));
    expect(find.text('Mika'), findsWidgets);

    await tester.tap(find.text('Leave the strands'));
    await wait(tester, 7);
    expect(find.text('You'), findsNothing);
    expect(find.text('Join the strands'), findsOneWidget);

    // From here one gets to every agent.
    await tester.tap(find.descendant(of: self, matching: find.text('Beacon')));
    await wait(tester, 1);
    expect(inside('Write to Beacon'), findsOneWidget);
    await close(tester);
  });

  for (final (strands, most) in const [(4, 6), (3, 5)]) {
    testWidgets('$strands strands make $most agents, and the person on top', (
      tester,
    ) async {
      server.agents.addAll(['C', 'D', 'E', 'F', 'G', 'H']);
      await choices.setMaxStrands(strands);
      await choices.setJoined(true);
      await open(tester);
      await wait(tester, 4);
      expect(strand('human'), findsOneWidget);
      final hidden = server.agents.length - most;
      expect(find.text('$hidden agents not shown'), findsOneWidget);
      await close(tester);
    });
  }

  testWidgets('an agent can write to the person who joined', (tester) async {
    final run = server.begin('Atlas', 'The report');
    await choices.setJoined(true);
    await choices.setHumanName('Mika');
    await open(tester);
    await wait(tester, 3);
    run
      ..tell('content_delta', {
        'text':
            '{"command": "execute", "app_id": "agent_chat", "action": '
            '{"op": "send", "to": "mika", "body": "Which colour do you like?"}}',
      })
      ..tell('inference_finished')
      ..tell('tool_finished', {
        'command': 'execute',
        'app_id': 'agent_chat',
        'ok': true,
      });
    await wait(tester, 4);
    expect(find.text('Atlas → Mika'), findsOneWidget);
    await close(tester);
  });

  for (final (size, text, keys) in [
    (const Size(360, 740), 1.0, 300.0),
    (const Size(390, 844), 2.0, 320.0),
    (const Size(844, 390), 1.3, 210.0),
    (const Size(1280, 720), 1.0, 0.0),
  ]) {
    for (final style in OrbitStyle.values) {
      testWidgets(
        'five strands and a keyboard fit $size x$text ${style.name}',
        (tester) async {
          server.agents.addAll([
            'A very long agent name',
            '第二位智能体',
            'Comet',
            'Another comet',
          ]);
          server.begin('Atlas', 'The report').tell('inference_started');
          await choices.setStyle(style);
          await choices.setJoined(true);
          await choices.setHumanName('Somebody with a name');
          await AppLanguageChoice.instance.choose(AppLanguage.german);
          await open(tester, size: size, text: text);
          await wait(tester, 6);
          expect(tester.takeException(), isNull);
          await tester.tap(strand('Atlas'), warnIfMissed: false);
          await wait(tester, 1);
          expect(drawer, findsOneWidget);
          final top = tester.getTopLeft(strand('Atlas').first);
          tester.view.viewInsets = FakeViewPadding(bottom: keys);
          await wait(tester, .6);
          expect(tester.takeException(), isNull);
          expect(tester.getTopLeft(strand('Atlas').first).dx, top.dx);
          expect(tester.getBottomLeft(field).dy, lessThan(size.height - keys));
          await say2(tester, field);
          await wait(tester, 1);
          expect(tester.takeException(), isNull);

          tester.view.viewInsets = FakeViewPadding.zero;
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await wait(tester, .5);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await wait(tester, .5);
          expect(find.text('Ihre Farbe'), findsOneWidget);
          await close(tester);
        },
      );
    }
  }
}

/// Writes something long, which waits because the agent is at work.
Future<void> say2(WidgetTester tester, Finder field) async {
  await tester.enterText(field, 'Ein langer Satz, der lange wartet. ' * 6);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
}
