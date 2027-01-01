/// Who is on screen in the Orbit view, in what colour and size, and how it
/// moves: always around the middle, balls downwards, the lightest as comets.
library;

import 'dart:math' as math;
import 'dart:ui';

import 'package:cognithor_frontend/orbit/orbit_engine.dart';
import 'package:cognithor_frontend/orbit/orbit_maker.dart';
import 'package:cognithor_frontend/orbit/orbit_model.dart';
import 'package:flutter/painting.dart' show HSVColor;
import 'package:flutter_test/flutter_test.dart';

OrbitAgent agent(String id, String model) =>
    OrbitAgent(id: id, name: id.toUpperCase(), modelRef: 'hub::$model');

void run(OrbitEngine e, double seconds, [void Function()? check]) {
  for (var t = 0.0; t < seconds; t += 1 / 30) {
    e.step(1 / 30);
    check?.call();
  }
}

void main() {
  test('the maker is read from the model, not from the platform', () {
    for (final (ref, maker) in [
      ('anthropic::claude-opus-5-6', OrbitMaker.claude),
      ('openrouter::anthropic/claude-haiku-5-5', OrbitMaker.claude),
      ('openrouter::openai/gpt-6-astra', OrbitMaker.chatGpt),
      ('google::gemini-3-flash-lite', OrbitMaker.gemini),
      ('opencode::kimi-k3.2-flash', OrbitMaker.kimi),
      ('commandcode::deepseek/deepseek-v4.1-flash', OrbitMaker.deepSeek),
      ('bedrock::amazon.nova-lite', OrbitMaker.amazon),
      ('x::minimax-m3', OrbitMaker.miniMax),
      ('x::z-ai/glm-5', OrbitMaker.zhipu),
      ('x::x-ai/grok-5', OrbitMaker.grok),
      // The platform's own name is the last resort.
      ('mistral::some-model', OrbitMaker.mistral),
      // Copies keep their maker, models of their own do not.
      ('hub::somebody/llama-4-tuned', OrbitMaker.meta),
      ('hub::somebody/hermes-llama', OrbitMaker.other),
      ('commandcode::mystery', OrbitMaker.other),
      ('', OrbitMaker.other),
      (null, OrbitMaker.other),
    ]) {
      expect(OrbitMaker.of(ref), maker, reason: '$ref');
    }
  });

  test('every maker has a closed mark and a restrained colour', () {
    for (final maker in OrbitMaker.values) {
      expect(maker.outline, isNotEmpty, reason: maker.name);
      expect(maker.area.length, greaterThan(200), reason: maker.name);
      for (final line in maker.outline) {
        expect(line.length, markPoints * 2);
        expect(line.every((v) => v.abs() <= .5), isTrue, reason: maker.name);
      }
      for (var nth = 0; nth < 5; nth++) {
        final c = HSVColor.fromColor(
          Color.fromARGB(
            255,
            maker.shade(nth)[0],
            maker.shade(nth)[1],
            maker.shade(nth)[2],
          ),
        );
        expect(c.saturation, lessThan(.62), reason: '${maker.name} $nth');
        expect(c.value, greaterThan(.5), reason: '${maker.name} $nth');
      }
    }
  });

  test('the size is read from whole words of the model name', () {
    for (final (ref, size) in [
      ('a::claude-opus-5-6', OrbitSize.large),
      ('a::claude-sonnet-5-6', OrbitSize.medium),
      ('a::claude-haiku-5-5', OrbitSize.light),
      ('a::gpt-6-astra', OrbitSize.large),
      ('a::gpt-5.4-mini', OrbitSize.light),
      // "mini" is part of both names, and "pro" of "provider".
      ('a::gemini-3-pro', OrbitSize.large),
      ('a::minimax-m3', OrbitSize.medium),
      ('provider::thing', OrbitSize.medium),
      ('a::x/model-8b', OrbitSize.light),
      ('a::x/model-70b', OrbitSize.medium),
      ('a::x/model-405b', OrbitSize.large),
      (null, OrbitSize.medium),
    ]) {
      expect(OrbitSize.of(ref), size, reason: '$ref');
    }
  });

  group('the cast', () {
    final opus = [for (var i = 0; i < 4; i++) agent('a$i', 'claude-opus-5-6')];

    test('a large model is never a comet while a lighter one is there', () {
      for (final at in [0, 2, 4]) {
        final cast = castOrbit(
          [...opus]..insert(at, agent('k', 'kimi-k3.2-flash')),
          maxStrands: 4,
          maxComets: 2,
        );
        expect(cast.comets.single.id, 'k');
        expect(cast.strands, hasLength(4));
      }
    });

    test('equals do not change places when their order changes', () {
      final flash = [agent('x', 'a-flash'), agent('y', 'b-flash')];
      for (final order in [flash, flash.reversed]) {
        final cast = castOrbit(
          [...order, ...opus.take(3)],
          maxStrands: 4,
          maxComets: 2,
          before: {'x'},
        );
        expect(cast.comets.single.id, 'x');
      }
    });

    test('three strands at most when chosen so, the rest as comets', () {
      final cast = castOrbit(
        [
          ...opus.take(3),
          agent('h', 'claude-haiku-5-5'),
          agent('n', 'gpt-5-nano'),
          agent('z', 'left-out'),
        ],
        maxStrands: 3,
        maxComets: 2,
      );
      expect([for (final c in cast.comets) c.id], ['h', 'n']);
      expect([for (final s in cast.strands) s.id], ['a0', 'a1', 'a2']);
    });

    test(
      'equal agents get different shades and weaves, a stranger its own',
      () {
        final e = OrbitEngine()
          ..layout(const Size(1280, 800))
          ..cast([...opus.take(3), agent('k', 'kimi-k3.2-flash')], const []);
        final claude = e.strands.where(
          (f) => f.agent.maker == OrbitMaker.claude,
        );
        expect({for (final f in claude) f.weave}, {0, 1, 2});
        expect({for (final f in claude) '${f.rgb}'}, hasLength(3));
        expect(e.find('k')!.weave, 0);
      },
    );
  });

  group('motion', () {
    OrbitEngine engine(int count, {Size size = const Size(1440, 900)}) =>
        OrbitEngine()
          ..layout(size)
          ..cast([
            for (var i = 0; i < count; i++) agent('a$i', 'claude-opus-5-6'),
          ], const []);

    test('the helix and its agents mirror each other around the middle', () {
      for (final size in const [
        Size(1440, 900),
        Size(900, 700),
        Size(390, 844),
      ]) {
        for (var n = 1; n <= 4; n++) {
          final e = engine(n, size: size);
          run(e, 20);
          final heads = [for (final f in e.strands) f.head]..sort();
          for (var i = 0; i < n; i++) {
            expect(heads[i], closeTo(-heads[n - 1 - i], .02));
            final x = e.toScreen(heads[i], OrbitEngine.top, 0).dx;
            expect(x, inInclusiveRange(0, size.width));
          }
          // The axis stays in the middle however far down one looks.
          for (final f in e.strands) {
            var sum = 0.0;
            const parts = 200;
            for (var i = 0; i < parts; i++) {
              e.strandAt(f, 3.2 + i / parts * 5.9);
              sum += e.x;
            }
            expect(sum / parts, closeTo(0, e.radius * .12));
          }
        }
      }
    });

    test('a ball only ever goes down, and faster after a step', () {
      final e = engine(1);
      run(e, 6);
      final f = e.strands.single;
      e.setRunning(f.agent.id, true);
      var before = f.ball, lap = f.lap;
      run(e, 30, () {
        if (f.lap == lap) expect(f.ball, greaterThanOrEqualTo(before));
        before = f.ball;
        lap = f.lap;
      });
      expect(f.lap, greaterThan(0));

      f.ball = OrbitEngine.runFrom;
      run(e, 1);
      final calm = f.ball - OrbitEngine.runFrom;
      f.ball = OrbitEngine.runFrom;
      e.act(f.agent.id, doing: OrbitDoing.tool, line: 'x', step: true);
      run(e, 1);
      expect(f.ball - OrbitEngine.runFrom, greaterThan(calm * 1.6));
      expect(f.line, 'x');
    });

    test('a comet winds in for its message and leaves to the other side', () {
      final e = engine(4);
      e.cast(
        [for (final f in e.strands) f.agent],
        [agent('k', 'kimi-k3.2-flash')],
      );
      run(e, 16);
      final comet = e.comets.single;
      expect(comet.side, 1);
      e.send('k', 'a0', 'hello');
      var nearest = 99.0;
      run(e, 14, () {
        e.cometAt(comet, 0, e.cometHead(comet));
        nearest = math.min(nearest, e.x.abs());
      });
      expect(nearest, lessThan(.3));
      expect(comet.side, -1);
      expect(e.messages.single.text, 'hello');
    });

    test('the tail of a comet that leaves does not sweep over texts', () {
      final e = engine(4);
      e.cast(
        [for (final f in e.strands) f.agent],
        [agent('k', 'kimi-k3.2-flash')],
      );
      run(e, 16);
      final comet = e.comets.single;
      var sent = 0, flights = 0, last = comet.flyAt;
      run(e, 90, () {
        if (e.time > 16 + sent * 2.5) {
          sent++ % 4 == 3
              ? e.send('k', 'a0', 'c')
              : e.send('a${sent % 4}', 'a${(sent + 1) % 4}', 't');
        }
        if (comet.flyAt != last) (flights, last) = (flights + 1, comet.flyAt);
        final flown = e.time - comet.flyAt;
        if (flown < 0 || flown > 2.2) return;
        final head = e.cometHead(comet);
        for (var d = 0.0; d < 2.4; d += .1) {
          e.cometAt(comet, d, head);
          for (final m in e.messages) {
            if (m.left != e.x < 0 || e.x.abs() < e.radius * 1.3) continue;
            final y = OrbitEngine.top - e.depth(m);
            expect((e.y - y).abs(), greaterThan(.1), reason: 'at ${e.time}');
          }
        }
      });
      expect(flights, greaterThan(2));
    });

    test('texts in a small window do not cover each other', () {
      for (final (size, scale) in [
        (const Size(516, 620), 1.0),
        (const Size(390, 844), 1.5),
        (const Size(1280, 800), 1.0),
      ]) {
        final e = engine(4)
          ..textScale = scale
          ..layout(size);
        run(e, 6);
        const long = '麻烦把四个地区的销量画成柱状图，从高到低排';
        var sent = 0, most = 0;
        run(e, 60, () {
          if (e.time > 6 + sent) {
            e.send('a${sent % 4}', 'a${++sent % 4}', sent.isEven ? long : 'ok');
          }
          most = math.max(most, e.messages.length);
          for (final m in e.messages) {
            for (final n in e.messages) {
              if (m.id <= n.id || e.isLeft(m) != e.isLeft(n)) continue;
              // Two lines and the names above them, or one line on wide screens.
              final tall = !e.tight
                  ? 32
                  : (m.text == long ? 23 : 15) + (n.text == long ? 23 : 15);
              expect(
                (e.depth(n) - e.depth(m)) * e.scale,
                greaterThan(tall * scale),
                reason: '$size',
              );
            }
          }
        });
        expect(most, greaterThan(3), reason: '$size');
      }
    });

    test('on a phone the texts change sides before the comet arrives', () {
      final e = engine(4)..layout(const Size(390, 844));
      expect(e.tight, isTrue);
      e.cast(
        [for (final f in e.strands) f.agent],
        [agent('k', 'kimi-k3.2-flash')],
      );
      run(e, 16);
      final comet = e.comets.single;
      var sent = 0;
      final sides = <double>{};
      run(e, 90, () {
        if (e.time > 16 + sent * 3) {
          sent++ % 4 == 3
              ? e.send('k', 'a0', 'c')
              : e.send('a${sent % 4}', 'a${(sent + 1) % 4}', 't');
        }
        final flown = e.time - comet.flyAt;
        if (flown > 0 && flown < OrbitEngine.flight + .2) return;
        sides.add(comet.side);
        for (final m in e.messages) {
          final seen = (2 * e.textsLeft - 1).abs();
          if (seen > .05) expect(e.isLeft(m), comet.side > 0);
        }
      });
      expect(sides, {1.0, -1.0});
    });

    test('messages keep their distance and do not pile up', () {
      final e = engine(4);
      run(e, 12);
      for (var i = 0; i < 30; i++) {
        e.send('a${i % 4}', 'a${(i + 1) % 4}', '$i');
      }
      run(e, 40, () {
        expect(e.messages.length, lessThanOrEqualTo(OrbitEngine.maxMessages));
        for (final left in [true, false]) {
          final at = [
            for (final m in e.messages)
              if (m.left == left) e.depth(m),
          ]..sort();
          for (var i = 1; i < at.length; i++) {
            expect((at[i] - at[i - 1]) * e.scale, greaterThan(40));
          }
        }
      });
      // To itself or to somebody who is not there: nothing happens.
      e.send('a0', 'a0', 'x');
      e.send('a0', 'nobody', 'x');
      expect(e.messages.any((m) => m.text == 'x'), isFalse);
    });

    test('the ball can be hit, and empty space cannot', () {
      final e = engine(3);
      run(e, 10);
      for (final f in e.strands) {
        final at = e.ballOnScreen(f);
        final others = e.strands.where((o) => o != f);
        if (others.any((o) => (e.ballOnScreen(o) - at).distance < 40)) continue;
        expect(e.hit(at + const Offset(6, -4)), same(f));
      }
      expect(e.hit(const Offset(30, 880)), isNull);
    });

    test('an agent that is gone leaves the screen', () {
      final e = engine(2);
      run(e, 8);
      e.cast([e.strands.first.agent], const []);
      expect(e.find('a1'), isNull);
      run(e, 6);
      expect(e.strands.single.agent.id, 'a0');
      expect(e.strands.single.head, closeTo(0, .02));
    });
  });
}
