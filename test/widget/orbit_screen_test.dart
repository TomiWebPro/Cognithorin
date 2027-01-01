/// The Orbit view on real screens: it shows the agents and their messages,
/// opens a chain of thought, can always be left, and only asks a model to
/// reword when that is switched on.
library;

import 'package:cognithor_frontend/l10n/l10n.dart';
import 'package:cognithor_frontend/orbit/orbit_bar.dart';
import 'package:cognithor_frontend/orbit/orbit_choices.dart';
import 'package:cognithor_frontend/orbit/orbit_drawer.dart';
import 'package:cognithor_frontend/orbit/orbit_painter.dart';
import 'package:cognithor_frontend/orbit/orbit_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/cancel_token.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _Server extends ApiClient {
  List<Map<String, dynamic>> services = [];
  final Map<String, String> models = {
    'Atlas': 'hub::anthropic/claude-opus-5-6',
    'Beacon': 'hub::openai/gpt-6-astra',
  };
  final Map<String, List<Map<String, dynamic>>> log = {};
  final Set<String> finished = {};
  final List<Map<String, dynamic>> asked = [];
  Map<String, dynamic> Function(Map<String, dynamic> body)? reword;
  bool down = false;
  int reads = 0;
  Object? eventError;
  int seq = 0;

  void tell(String who, String type, [Map<String, dynamic> data = const {}]) =>
      (log[who] ??= []).add({
        'v': 1,
        'seq': ++seq,
        'run_id': 'run-$who',
        'agent_id': who,
        'type': type,
        'data': data,
      });

  void think(String who, String text) {
    tell(who, 'inference_started');
    tell(who, 'reasoning_delta', {'text': text});
  }

  void send(String from, String to, String body) {
    tell(from, 'content_delta', {
      'text':
          '{"command": "execute", "app_id": "agent_chat", "action": '
          '{"op": "send", "to": "$to", "body": "$body"}}',
    });
    tell(from, 'inference_finished');
    tell(from, 'tool_finished', {
      'command': 'execute',
      'app_id': 'agent_chat',
      'ok': true,
    });
  }

  @override
  Future<List<dynamic>> getList(
    String path, {
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async {
    if (path == '/local-services') return services;
    reads++;
    if (down) throw ApiException(503, 'down');
    return [
      for (final MapEntry(:key, :value) in models.entries)
        {
          'agent': {
            'agent_id': key,
            'name': key,
            'status': 'active',
            'model_ref': value,
          },
          'recent_actions': const [],
        },
    ];
  }

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async {
    final who = path.split('/')[2];
    return {
      'run': log[who] == null
          ? null
          : {
              'run_id': 'run-$who',
              'agent_id': who,
              'goal': 'Write the report',
              'status': finished.contains(who) ? 'completed' : 'running',
            },
    };
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async {
    asked.add({'path': path, ...?body});
    return reword!(body!);
  }

  @override
  Stream<Map<String, dynamic>> eventStream(
    String path, {
    required int afterSeq,
    required http.Client client,
    bool follow = true,
  }) async* {
    reads++;
    expect(follow, isFalse);
    final who = path.split('/')[2];
    if (eventError != null && who == 'Atlas') throw eventError!;
    for (final event in [...log[who]!]) {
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

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    OrbitChoices.instance.reset();
    AppLanguageChoice.instance.reset();
    server = _Server();
  });
  tearDown(() {
    OrbitChoices.instance.reset();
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
    bool still = false,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(text),
            disableAnimations: still,
          ),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => OrbitScreen(apiClient: server),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await wait(tester, 2);
  }

  /// Leaves the view, so that its timers end with the test.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('programs on this computer stand aside as stars', (tester) async {
    server.services = [
      {'id': 'comfyui', 'label': 'ComfyUI', 'kind': 'image'},
    ];
    await open(tester);
    await wait(tester, 2);
    expect(find.text('ComfyUI'), findsOneWidget);
    await close(tester);
  });

  testWidgets('shows the agents, what they think and what they write', (
    tester,
  ) async {
    server.think('Atlas', 'Old thought. ');
    await open(tester);
    await wait(tester, 6);
    expect(strand('Atlas'), findsOneWidget);
    expect(find.text('claude-opus-5-6'), findsOneWidget);
    expect(find.text('Old thought'), findsOneWidget);

    server.think('Atlas', 'I compare the rows. Then I');
    await wait(tester, 2);
    expect(find.text('I compare the rows'), findsOneWidget);

    server.send('Atlas', 'Beacon', 'Please check row seven.');
    await wait(tester, 4);
    expect(find.text('Atlas → Beacon'), findsOneWidget);
    expect(find.text('Please check row seven'), findsWidgets);

    server.tell('Atlas', 'run_ended', {'status': 'completed'});
    server.finished.add('Atlas');
    await wait(tester, 2);
    expect(find.text('Done'), findsOneWidget);
    expect(server.asked, isEmpty);
    await close(tester);
  });

  testWidgets('messages from before it was opened are not sent again', (
    tester,
  ) async {
    server
      ..think('Atlas', 'Hm. ')
      ..send('Atlas', 'Beacon', 'An old message.');
    await open(tester);
    await wait(tester, 10);
    expect(find.text('Atlas → Beacon'), findsNothing);
    await close(tester);
  });

  testWidgets('a name opens the chain of thought, a second tap the words', (
    tester,
  ) async {
    server
      ..tell('Atlas', 'turn_started')
      ..think('Atlas', 'The south has two equal rows. One must go. ')
      ..send('Atlas', 'Beacon', 'Two rows are equal.');
    await open(tester);
    await wait(tester, 5);
    await tester.tap(strand('Atlas'));
    await wait(tester, 1);

    final drawer = find.byType(OrbitDrawer);
    Finder inside(String text) =>
        find.descendant(of: drawer, matching: find.text(text));
    expect(inside('Write the report'), findsOneWidget);
    expect(inside('One must go'), findsOneWidget);
    expect(inside('Two rows are equal'), findsOneWidget);
    expect(inside('Beacon'), findsOneWidget);
    expect(inside('Thoughts 1'), findsOneWidget);
    // It stands beside the helix, whose middle stays the middle of the window.
    expect(tester.getTopLeft(drawer).dx, greaterThan(640 + 100));
    final picture = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is OrbitPainter,
    );
    expect(tester.getCenter(picture), const Offset(640, 400));

    await tester.tap(inside('One must go'));
    await wait(tester, .5);
    expect(
      find.descendant(
        of: drawer,
        matching: find.text('The south has two equal rows. One must go.'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Close'));
    await wait(tester, .5);
    expect(drawer, findsNothing);
    await close(tester);
  });

  testWidgets('a tap on empty space opens the settings and the way back', (
    tester,
  ) async {
    await open(tester);
    expect(find.textContaining('Tap a ball'), findsOneWidget);
    await tester.tapAt(const Offset(40, 500));
    await wait(tester, .3);
    await tester.tap(find.text('Lines'));
    await tester.tap(find.text('Up to 3'));
    await wait(tester, .3);
    expect(OrbitChoices.instance.style, OrbitStyle.lines);
    expect(OrbitChoices.instance.maxStrands, 3);
    await tester.tap(find.text('Back to the picture'));
    await wait(tester, .3);
    expect(find.text('Back to the app'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await wait(tester, .3);
    await tester.tap(find.text('Back to the app'));
    await wait(tester, 1);
    expect(find.byType(OrbitScreen), findsNothing);
    expect(find.text('open'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('plain words by a light model', () {
    Map<String, dynamic> answer(Map<String, dynamic> body) => {
      'model': 'hub::anthropic/claude-haiku-5-5',
      'items': [
        for (final _ in body['texts'] as List)
          {
            'line': 'It looks for copies',
            'steps': ['Compare', 'Remove'],
          },
      ],
    };

    testWidgets('replace the rules and are drawn as steps', (tester) async {
      await OrbitChoices.instance.setPlainWords(true);
      server.reword = answer;
      server
        ..think('Atlas', 'The south has two equal rows. One must go. ')
        ..think('Atlas', 'Still at it');
      await open(tester);
      await wait(tester, 3);
      await tester.tap(strand('Atlas'));
      await wait(tester, 3);

      expect(server.asked.first['path'], '/agents/Atlas/plain-words');
      expect(server.asked.first['texts'], [
        'The south has two equal rows. One must go. ',
      ]);
      expect(server.asked.first['language'], 'en');
      expect(server.asked.first['model'], isNull);
      final drawer = find.byType(OrbitDrawer);
      for (final text in [
        'It looks for copies',
        'Compare',
        'Remove',
        'Put into plain words by anthropic/claude-haiku-5-5',
      ]) {
        expect(
          find.descendant(of: drawer, matching: find.text(text)),
          findsOneWidget,
          reason: text,
        );
      }
      // Each step is asked about once.
      final count = server.asked.length;
      await wait(tester, 15);
      expect(server.asked, hasLength(count));
      await close(tester);
    });

    testWidgets('fall back to the rules when there is no such model', (
      tester,
    ) async {
      await OrbitChoices.instance.setPlainWords(true);
      server.reword = (_) => {'model': null, 'items': const []};
      server
        ..think('Atlas', 'The south has two equal rows. One must go. ')
        ..think('Atlas', 'Still at it');
      await open(tester);
      await wait(tester, 3);
      await tester.tap(strand('Atlas'));
      await wait(tester, 20);
      expect(server.asked, hasLength(1));
      expect(
        find.textContaining('No light model could be used'),
        findsOneWidget,
      );
      expect(find.text('One must go'), findsOneWidget);
      await close(tester);
    });

    testWidgets('stop after a few failures', (tester) async {
      await OrbitChoices.instance.setPlainWords(true);
      server.reword = (_) => throw ApiException(502, 'refused');
      server
        ..think('Atlas', 'The south has two equal rows. One must go. ')
        ..think('Atlas', 'Still at it');
      await open(tester);
      await wait(tester, 3);
      await tester.tap(strand('Atlas'));
      await wait(tester, 45);
      expect(server.asked, hasLength(3));
      await close(tester);
    });
  });

  testWidgets('says when the server is away, and recovers', (tester) async {
    server.down = true;
    await open(tester);
    expect(find.textContaining('not responding'), findsOneWidget);
    server.down = false;
    await wait(tester, 6);
    expect(find.textContaining('not responding'), findsNothing);
    expect(strand('Atlas'), findsOneWidget);
    await close(tester);
  });

  testWidgets('rests while nobody can see it, and plays nothing back', (
    tester,
  ) async {
    await OrbitChoices.instance.setPlainWords(true);
    server.reword = (_) => {'model': null, 'items': const []};
    server.think('Atlas', 'First of all I look. ');
    await open(tester);
    await wait(tester, 6);
    void life(AppLifecycleState state) =>
        tester.binding.handleAppLifecycleStateChanged(state);
    addTearDown(() => life(AppLifecycleState.resumed));
    life(AppLifecycleState.inactive);
    life(AppLifecycleState.hidden);
    await wait(tester, 2);
    final reads = server.reads;
    server
      ..think('Atlas', 'The south has two equal rows. ')
      ..send('Atlas', 'Beacon', 'Two rows are equal.')
      ..think('Atlas', 'Now I go on. ');
    await wait(tester, 20);
    expect(server.reads, reads);
    expect(server.asked, isEmpty);

    life(AppLifecycleState.inactive);
    life(AppLifecycleState.resumed);
    await wait(tester, 8);
    expect(find.text('Now I go on'), findsOneWidget);
    expect(find.text('Atlas → Beacon'), findsNothing);

    server.send('Atlas', 'Beacon', 'Row seven is fine.');
    await wait(tester, 4);
    expect(find.text('Atlas → Beacon'), findsOneWidget);
    await close(tester);
  });

  testWidgets('one lost run does not stop the others', (tester) async {
    server
      ..eventError = ApiException(404, 'Run not found')
      ..think('Atlas', 'x')
      ..think('Beacon', 'I am still here. ');
    await open(tester);
    await wait(tester, 5);
    expect(find.text('I am still here'), findsOneWidget);
    expect(find.textContaining('not responding'), findsNothing);
    await close(tester);
  });

  testWidgets('says when there is nobody', (tester) async {
    server.models.clear();
    await open(tester);
    expect(find.textContaining('No active agents yet'), findsOneWidget);
    await close(tester);
  });

  testWidgets('more agents than fit are counted', (tester) async {
    for (var i = 0; i < 7; i++) {
      server.models['Extra $i'] = 'hub::some-flash';
    }
    await open(tester);
    await wait(tester, 10);
    expect(find.text('3 agents not shown'), findsOneWidget);
    await close(tester);
  });

  for (final (size, text) in [
    (const Size(360, 740), 1.0),
    (const Size(390, 844), 2.0),
    (const Size(844, 390), 1.3),
    (const Size(900, 700), 1.3),
    (const Size(1920, 1080), 1.0),
  ]) {
    for (final style in OrbitStyle.values) {
      testWidgets('fits $size with text x$text as ${style.name}', (
        tester,
      ) async {
        await OrbitChoices.instance.setStyle(style);
        await AppLanguageChoice.instance.choose(AppLanguage.german);
        server.models.addAll({
          'A very long agent name': 'hub::google/gemini-3-pro',
          '第二位智能体': 'hub::x/unknown-model-with-a-long-name',
          'Comet': 'hub::moonshotai/kimi-k3.2-flash',
        });
        server.think('Atlas', 'I compare the rows with each other. ');
        await open(tester, size: size, text: text);
        await wait(tester, 6);
        server.send('Atlas', 'Beacon', 'Please check row seven of the table.');
        server.send('Comet', 'Atlas', 'The title is ready now.');
        await wait(tester, 6);
        expect(tester.takeException(), isNull);
        expect(find.text('Atlas → Beacon'), findsOneWidget);

        await tester.tap(strand('Atlas'), warnIfMissed: false);
        await wait(tester, 1);
        expect(tester.takeException(), isNull);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await wait(tester, .5);
        expect(find.text('Zurück zur App'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await close(tester);
      });
    }
  }

  testWidgets('hardly moves when the system asks for less motion', (
    tester,
  ) async {
    await open(tester, still: true);
    await wait(tester, 3);
    expect(tester.takeException(), isNull);
    await close(tester);
  });
}
