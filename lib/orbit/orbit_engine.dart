import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Size;

import 'orbit_model.dart';
import 'orbit_star.dart';

const double tau = math.pi * 2;

double unit(double x) => x < 0 ? 0 : (x > 1 ? 1 : x);
double mix(double a, double b, double t) => a + (b - a) * t;

/// A very soft start and stop.
double ease(double x) {
  x = unit(x);
  return x * x * x * (x * (6 * x - 15) + 10);
}

double ramp(double a, double b, double x) {
  x = unit((x - a) / (b - a));
  return x * x * (3 - 2 * x);
}

double bell(double x) => math.exp(-x * x);

/// What an agent is doing, shown as a small sign next to its line of text.
enum OrbitDoing { thinking, message, note, search, tool, done, failed }

/// One agent on screen, either as a strand or as a comet.
class OrbitFigure {
  OrbitFigure._(this.agent, this.isComet, this.slot, this.inAt);

  OrbitAgent agent;
  final bool isComet;

  /// Fixed place among the strands (or comets) for as long as it is on screen.
  final int slot;
  double inAt;
  double outAt = double.infinity;
  bool get leaving => outAt.isFinite;

  /// Which agent of its maker this is, from 0: decides its shade.
  int nth = 0;

  /// How many others with nearly the same colour came before it. Each of them
  /// is wound differently, so that they can be told apart.
  int weave = 0;
  List<int> get rgb => agent.ink ?? agent.maker.shade(nth);
  bool get isHuman => agent.isHuman;

  /// The colour in linear light, its strongest part being 1.
  final Float64List color = Float64List(3);
  final Float64List _colorTo = Float64List(3);
  OrbitSize get size => agent.size;

  OrbitDoing? doing;
  String line = '';
  double lineAt = -9;
  bool running = false;

  /// 0..1, following [running] slowly.
  double lit = .6;

  /// 1, or more for the agent that is looked at and nearly 0 for the others.
  double focus = 1;

  // --- strand ---
  double head = 0, _headTo = 0, turn = 0, _turnTo = 0;

  /// Depth of the ball along the strand, and what moves it.
  double ball = .9, _push = 0, rush = 0, hitAt = -9;

  /// Since when, and from where, the ball glides back up its strand to start
  /// again from above. It can be seen all the time.
  double _riseAt = -9, _riseFrom = 0;
  double get riseEnd => _riseAt + OrbitEngine._rise;

  // --- comet ---
  /// It winds in at [flyAt] and out again at [leaveAt], which is infinite as
  /// long as it has something to say or to hear.
  double flyAt = -99, leaveAt = -99, _spokeAt = -99;
  double side = 1, _from = 1, _to = 1;
}

/// A program on this computer, in its fixed place beside the lower end.
class OrbitStarFigure {
  OrbitStarFigure._(this.star, this.slot, this.inAt);

  OrbitStar star;

  /// Fixed for as long as it is on screen.
  final int slot;
  final double inAt;
  double outAt = double.infinity;
  bool get leaving => outAt.isFinite;
  double x = 0, y = 0, _xTo = 0, _yTo = 0;

  /// 0..1, following whether somebody uses it, and since when.
  double work = 0, busyAt = -99;

  /// 0..1: a resting star swells and fades like a slow breath, in a little
  /// faster than out, and each one at its own moment.
  double breath(double time) {
    final t = (time / 5.8 + slot * .29) % 1;
    return t < .42 ? ease(t / .42) : 1 - ease((t - .42) / .58);
  }

  /// 0..1: the well-known ones show their mark once when they appear.
  double intro(double time) => star.mark == null
      ? 0
      : unit((time - inAt) / 1.5) * unit((3.9 - time + inAt) / 1.4);
  final Float64List color = Float64List(3);

  /// The agents that use it, by their ids.
  final Map<String, OrbitLink> links = {};
}

/// The line between an agent and a star it uses.
class OrbitLink {
  OrbitLink(this.from);
  final double from;
  double until = double.infinity;
}

/// A message between two agents, moving down with the strands.
class OrbitMessage {
  OrbitMessage._(
    this.id,
    this.from,
    this.to,
    this.text,
    this.bornAt,
    this.flow,
    this.left,
  );

  final int id;
  final OrbitFigure from;
  final OrbitFigure to;
  String text;
  final double bornAt;
  final double flow;

  /// Side of the helix its text stands on.
  final bool left;
}

class _Waiting {
  _Waiting(this.from, this.to, this.text, this.since);
  final String from, to, text;
  final double since;
}

/// Time, places and motion of the Orbit view. It knows nothing about widgets
/// or the network, and moves only when [step] is called.
class OrbitEngine {
  // World units: the screen is 10 high, the axis of the helix is x = 0 and z
  // points at the viewer.
  static const double high = 10, top = 3.55, camera = 24, born = 3.32;
  static const double show = 2.5;
  static const double _flow = .3, _spin = .42, _wind = tau / 5.9;
  // The ball stays between these depths, which are always on the screen.
  static const double runFrom = 4.6, runTo = 7.6, _stride = .62, _rise = 1.6;
  // A comet: how fast it circles, how long it takes to wind in and out, when
  // it is close enough to speak, and how long it waits for another word.
  static const double _circling = 1.3, _in = 2.2, _out = 2.6;
  static const double _meet = 2.2, _patience = 7;
  static const int maxMessages = 6;

  /// A person comes up from below, where agents come down from above. The line
  /// takes [climb] to reach the top, and as long as [stay] to be gone again.
  static const double climb = 3.2, stay = 2.8;

  double time = 0, flow = 0, spin = 0, drift = 0, wake = 1;
  final List<OrbitFigure> strands = [];
  final List<OrbitFigure> comets = [];
  final List<OrbitStarFigure> stars = [];
  final List<OrbitMessage> messages = [];
  final List<_Waiting> _waiting = [];
  ({List<OrbitAgent> strands, List<OrbitAgent> comets}) _cast = (
    strands: const [],
    comets: const [],
  );
  int _ids = 0;
  double _lastMessage = -9, _lastLeft = -9, _lastRight = -9, _busyUntil = 6;
  double _nextEnter = .5;
  String? focused;

  /// Set while something covers the right side: new messages then stand left.
  bool rightCovered = false;

  /// How much of the lower edge is covered, in pixels. The balls turn back
  /// above it.
  double floor = 0;
  double get lowest => math.max(
    runFrom + 2 * _stride,
    math.min(runTo, top + 5 - (floor + 20) / scale),
  );

  /// 0..1, following [rightCovered].
  double covered = 0;

  /// On narrow screens all texts stand together, away from the comet, and
  /// change sides while it flies: 1 left, 0 right, between them invisible.
  double textsLeft = 1;
  bool isLeft(OrbitMessage m) => tight ? textsLeft > .5 : m.left;

  /// Where a narrow screen has room for the texts of now.
  bool get _leftIsFree => comets.every((c) {
    if (c.leaving) return true;
    return (time < c.leaveAt - .8 ? c._from : _parked(c)) > 0;
  });

  Iterable<OrbitFigure> get figures => strands.followedBy(comets);

  // ---- layout ----
  double width = 1280, height = 800, wide = 16, scale = 80;
  bool tight = false;
  double radius = 1.62, thick = 1, cometX = 6.6;

  void layout(Size size) {
    if (size.isEmpty || size.width == width && size.height == height) return;
    width = size.width;
    height = size.height;
    scale = height / high;
    wide = width / scale;
    tight = width < 720 || wide < 9;
    final k = _k;
    radius = tight ? math.min(.95, wide * .135) : 1.62 * math.min(1, k * 1.08);
    thick = tight ? .8 : 1;
    cometX = tight ? .42 * wide : 6.6 * k;
    _place(now: true);
    _placeStars(now: true);
  }

  /// How much larger than usual the reader wants the texts.
  double textScale = 1;

  /// The distance from the helix to the text of a message, and the length of
  /// the line in between.
  double get textGap => tight ? 10 : 30;
  double get textLine => tight ? 12 : 30;
  double get textWidth => math.max(
    40,
    math.min(300, width / 2 - radius * scale - textGap - textLine - 16),
  );

  /// The height of a message beside the helix. On narrow screens its text may
  /// need a second line.
  double _tall(String text) {
    var long = 0.0;
    for (final rune in text.runes) {
      long += rune > 0x2E7F ? 12.5 : 6.6;
    }
    return (tight && long * textScale > textWidth ? 50 : 36) * textScale;
  }

  double get _k => math.min(1.15, math.max(.5, wide / 16));

  /// Distance between the upper ends of two neighbouring strands.
  double get headGap {
    final n = strands.where(_stands).length;
    return tight
        ? (n > 4 ? .2 : (n > 3 ? .26 : .3)) * wide
        : (n > 4 ? 2.3 : 2.9) * _k;
  }

  static const _turns = [
    [0.0],
    [0.0, .5],
    [0.0, 1 / 3, 2 / 3],
    // The outer two and the inner two stand opposite each other, so the left
    // half mirrors the right half at every moment.
    [0.0, .25, .75, .5],
    // Only with a person among them, who takes the middle.
    [0.0, .2, .4, .8, .6],
  ];

  /// Whether a strand needs its place. The others close up only after a person
  /// has left.
  bool _stands(OrbitFigure f) =>
      !f.leaving || f.isHuman && time < f.outAt + stay;

  void _place({bool now = false}) {
    final standing = strands.where((f) => _stands(f) && !f.isHuman).toList()
      ..sort((a, b) => a.agent.id.compareTo(b.agent.id));
    final human = strands.where((f) => _stands(f) && f.isHuman).firstOrNull;
    if (human != null) standing.insert(standing.length ~/ 2, human);
    final n = standing.length;
    for (var i = 0; i < n; i++) {
      final f = standing[i], place = i - (n - 1) / 2;
      f._headTo = place * headGap;
      // The shorter way round.
      final to = _turns[n - 1][i];
      f._turnTo = to + (f.turn - to).roundToDouble();
      if (now || time - f.inAt < .1) {
        f.head = f._headTo;
        f.turn = f._turnTo;
      }
    }
    final done = <OrbitFigure>[];
    for (final f
        in figures.where((f) => !f.leaving).toList()..sort(_byWeight)) {
      f.nth = done.where((o) => o.agent.maker == f.agent.maker).length;
      final rgb = f.rgb;
      f.weave = done.where((o) => !o.isComet && _alike(o, f)).length;
      done.add(f);
      var most = 0.0;
      for (var c = 0; c < 3; c++) {
        f._colorTo[c] = math.pow(rgb[c] / 255, 2.2).toDouble();
        most = math.max(most, f._colorTo[c]);
      }
      final fresh = f.color.every((part) => part == 0);
      for (var c = 0; c < 3; c++) {
        f._colorTo[c] /= most;
        if (fresh || !f.isHuman) f.color[c] = f._colorTo[c];
      }
    }
  }

  static int _byWeight(OrbitFigure a, OrbitFigure b) {
    // A person's colour may be close to an agent's. Then the person's strand
    // is the one that is wound differently.
    if (a.isHuman != b.isHuman) return a.isHuman ? 1 : -1;
    final heavy = b.agent.weight - a.agent.weight;
    return heavy != 0 ? heavy : a.agent.id.compareTo(b.agent.id);
  }

  static bool _alike(OrbitFigure a, OrbitFigure b) {
    if (a.agent.maker == b.agent.maker) return true;
    final x = a.rgb, y = b.rgb;
    return (x[0] - y[0]).abs() + (x[1] - y[1]).abs() + (x[2] - y[2]).abs() < 50;
  }

  // ---- what happens ----

  /// Sets who is on screen. Newcomers enter one after another.
  void cast(List<OrbitAgent> strands, List<OrbitAgent> comets) {
    _cast = (strands: strands, comets: comets);
    for (final (now, next) in [
      (this.strands, strands),
      (this.comets, comets),
    ]) {
      for (final f in now) {
        final still = next.where((a) => a.id == f.agent.id).firstOrNull;
        if (still == null) {
          if (f.leaving) continue;
          f
            ..outAt = time
            .._riseFrom = f.ball;
        } else {
          f.agent = still;
        }
      }
    }
    _fill();
    _place();
  }

  void _fill() {
    var changed = false;
    for (final (now, next, slots, comet) in [
      (strands, _cast.strands, 4, false),
      (comets, _cast.comets, 2, true),
    ]) {
      for (final agent in next) {
        if (figures.any((f) => f.agent.id == agent.id)) continue;
        final free = [
          for (
            var s = agent.isHuman ? slots : 0;
            s < (agent.isHuman ? slots + 1 : slots);
            s++
          )
            if (now.every((f) => f.slot != s)) s,
        ];
        if (free.isEmpty) continue;
        final at = math.max(time + .1, _nextEnter);
        _nextEnter = at + .9;
        final f = OrbitFigure._(agent, comet, free.first, at);
        if (comet) f.side = f._from = f._to = _freeSide(f);
        now.add(f);
        _busyUntil = math.max(_busyUntil, at + 5);
        changed = true;
      }
    }
    if (changed) _place();
  }

  double _freeSide(OrbitFigure f) =>
      comets.any((o) => o != f && !o.leaving && _parked(o) > 0) ? -1 : 1;

  /// Where a comet stands, or is heading to.
  double _parked(OrbitFigure f) => isFlying(f) ? f._to : f.side;

  /// Whether a comet is winding around the strands, or on its way in or out.
  bool isFlying(OrbitFigure f) => time < f.leaveAt + _out;

  OrbitFigure? find(String id) =>
      figures.where((f) => f.agent.id == id && !f.leaving).firstOrNull;

  /// The agent does something new; [step] marks a finished step, which throws
  /// its ball further down. Without steps the ball stands nearly still.
  void act(String id, {OrbitDoing? doing, String? line, bool step = false}) {
    final f = find(id);
    if (f == null) return;
    if (line != null && (line != f.line || doing != f.doing)) {
      f.line = line;
      f.doing = doing;
      f.lineAt = time;
    }
    if (step) {
      if (f.ball + f._push + _stride > lowest) _goUp(f);
      f._push = math.min(f._push + _stride, 2 * _stride);
      f.hitAt = time;
    }
  }

  void _goUp(OrbitFigure f) {
    if (f.isComet || time < f.riseEnd || time < f.inAt + .85 * show) return;
    f
      .._riseAt = time
      .._riseFrom = f.ball
      .._push = 0;
  }

  void setRunning(String id, bool running, {bool restart = false}) {
    final f = find(id);
    if (f == null) return;
    f.running = running;
    if (!running) {
      for (final s in stars) {
        final link = s.links[id];
        if (link != null) _let(link);
      }
    }
    if (restart) _goUp(f);
  }

  /// A line is seen at least this long, however quickly the work is done.
  static const double _shortest = 2.6;

  void _let(OrbitLink link) {
    if (link.until.isFinite) return;
    link.until = math.max(time, link.from + _shortest);
  }

  /// Puts programs of this computer on screen, at most four.
  void castStars(List<OrbitStar> cast) {
    for (final s in stars) {
      final now = cast.where((c) => c.id == s.star.id).firstOrNull;
      if (now != null) {
        s.star = now;
      } else if (!s.leaving) {
        s.outAt = time;
      }
    }
    for (final star in cast.take(OrbitStar.most)) {
      if (stars.any((s) => s.star.id == star.id && !s.leaving)) continue;
      final taken = {
        for (final s in stars)
          if (!s.leaving) s.slot,
      };
      var slot = 0;
      while (taken.contains(slot)) {
        slot++;
      }
      final s = OrbitStarFigure._(star, slot, time);
      var most = 0.0;
      for (var c = 0; c < 3; c++) {
        s.color[c] = math.pow(star.rgb[c] / 255, 2.2).toDouble();
        most = math.max(most, s.color[c]);
      }
      for (var c = 0; c < 3; c++) {
        s.color[c] /= most;
      }
      stars.add(s);
    }
    _placeStars(now: false);
  }

  /// An agent begins to use a star, or is done with it.
  void useStar(String agent, String star, {required bool begins}) {
    final s = stars.where((s) => s.star.id == star && !s.leaving).firstOrNull;
    if (s == null || find(agent) == null) return;
    final link = s.links[agent];
    final held = link != null && link.until.isInfinite;
    if (begins ? !held : link == null || time > link.until) {
      if (s.work < .1) s.busyAt = time;
      s.links[agent] = OrbitLink(time);
    }
    if (!begins) _let(s.links[agent]!);
  }

  Set<String> get busyStars => {
    for (final s in stars)
      if (s.links.isNotEmpty) s.star.id,
  };

  /// The stars stand on a wide arc to both sides of the line to write in, the
  /// inner ones first.
  void _placeStars({required bool now}) {
    final low = floor / scale;
    for (final s in stars) {
      final side = s.slot.isEven ? 1 : -1, outer = s.slot > 1;
      if (tight) {
        s
          .._xTo = side * wide * (outer ? .42 : .27)
          // Above the line of text over the place to write, name included.
          .._yTo = low - 5 + (outer ? 96 : 84) / scale;
      } else {
        final inner = math.max(.29 * wide, 280 / scale + .9);
        s
          .._xTo = side * math.min(wide * .46, outer ? inner * 1.36 : inner)
          .._yTo = outer ? -3.45 : -4.05;
      }
      if (now || time - s.inAt < .1) {
        s
          ..x = s._xTo
          ..y = s._yTo;
      }
    }
  }

  void send(String from, String to, String text) {
    if (from == to || find(from) == null || find(to) == null) return;
    _waiting.add(_Waiting(from, to, text, time));
    if (_waiting.length > 12) _waiting.removeAt(0);
  }

  /// Lets one waiting message out when there is room for it. A comet has to
  /// wind in first.
  void _deliver() {
    OrbitFigure? leaving;
    for (final w in _waiting.toList()) {
      final from = find(w.from), to = find(w.to);
      if (from == null || to == null || time - w.since > 40) {
        _waiting.remove(w);
        continue;
      }
      var ready = true;
      for (final f in [from, to]) {
        if (time < f.inAt + 4) ready = false;
        if (!f.isComet || !ready) continue;
        if (time > f.leaveAt + _out + 4) {
          leaving = f;
          if (_clear(f)) _launch(f);
        }
        if (time < f.flyAt + _meet || time > f.leaveAt - .8) ready = false;
      }
      // At the start of a flight the tail still sweeps over one side.
      if (comets.any((c) => time - c.flyAt < 2.6 && time >= c.flyAt)) {
        ready = ready && (from.isComet || to.isComet);
      }
      if (!ready || time - _lastMessage < 1.1) continue;
      final flying = comets
          .where((c) => time < c.leaveAt + _out + 1.4 && c._to != c._from)
          .firstOrNull;
      // The text stands where no comet sweeps over it.
      final bool left;
      if (tight) {
        left = _leftIsFree;
      } else if (rightCovered) {
        left = true;
      } else if (flying != null) {
        left = flying._from < 0;
      } else if (leaving != null) {
        left = leaving.side > 0;
      } else {
        left = _lastLeft <= _lastRight;
      }
      if (time - (left ? _lastLeft : _lastRight) < 2) continue;
      final tall = _tall(w.text);
      if (messages.any(
        (m) =>
            (tight || m.left == left) &&
            (flow - m.flow) * scale < (tall + _tall(m.text)) / 2,
      )) {
        continue;
      }
      _waiting.remove(w);
      for (final f in [from, to]) {
        if (!f.isComet) continue;
        f
          .._spokeAt = time
          ..leaveAt = double.infinity;
      }
      _lastMessage = time;
      left ? _lastLeft = time : _lastRight = time;
      messages.add(OrbitMessage._(_ids++, from, to, w.text, time, flow, left));
      if (messages.length > maxMessages) messages.removeAt(0);
      _busyUntil = math.max(_busyUntil, time + 6);
      return;
    }
  }

  /// Whether the texts on the side of a comet are out of the way of its tail.
  bool _clear(OrbitFigure f) =>
      tight || messages.every((m) => m.left != f.side < 0 || depth(m) > 5.9);

  void _launch(OrbitFigure f) {
    final from = f.side;
    final free = comets.every((o) => o == f || o.leaving || _parked(o) == from);
    f
      ..flyAt = f._spokeAt = time
      ..leaveAt = double.infinity
      .._from = from
      .._to = free ? -from : from;
  }

  /// Lets a comet go once nothing more was said for a while. It circles at
  /// least twice, and leaves at the point of its circle from where it swings
  /// out to the side it is heading to.
  void _release(OrbitFigure f) {
    if (f.leaveAt < double.infinity || time - f._spokeAt < _patience) return;
    final id = f.agent.id;
    if (_waiting.any((w) => w.from == id || w.to == id)) return;
    final half = f._to == f._from ? 0.0 : math.pi;
    var at = 0.0;
    for (var turns = 3; at < time + .9; turns++) {
      at = f.flyAt + (half + turns * tau) / _circling - _out;
    }
    f.leaveAt = at;
  }

  // ---- time ----
  void step(double dt) {
    final human = strands.where((f) => f.isHuman && f.leaving).firstOrNull;
    final there = human != null && _stands(human);
    time += dt;
    if (there && !_stands(human)) _place();
    final busy =
        time < _busyUntil ||
        _waiting.isNotEmpty ||
        comets.any(isFlying) ||
        figures.any((f) => f.running);
    wake += ((busy ? 1 : 0) - wake) * (1 - math.exp(-dt / 1.3));
    final pace = mix(.24, 1, wake);
    flow += _flow * pace * dt;
    spin += _spin * pace * dt;
    drift += mix(.4, 1, wake) * dt;
    for (final list in [strands, comets]) {
      list.removeWhere((f) => time - f.outAt > 5);
    }
    _fill();
    _deliver();
    messages.removeWhere((m) => depth(m) > 9.6);
    double toward(double now, double to, double s) =>
        now + (to - now) * (1 - math.exp(-dt / s));
    covered = toward(covered, rightCovered ? 1 : 0, .12);
    textsLeft = toward(textsLeft, _leftIsFree ? 1 : 0, .3);
    stars.removeWhere((s) => time - s.outAt > 3);
    _placeStars(now: false);
    for (final s in stars) {
      s.links.removeWhere(
        (id, link) => time > link.until + 1.3 || find(id) == null,
      );
      final busy = !s.leaving && s.links.values.any((l) => time < l.until);
      s
        ..work = toward(s.work, busy ? 1 : 0, busy ? .7 : 1)
        ..x = toward(s.x, s._xTo, .6)
        ..y = toward(s.y, s._yTo, .6);
    }
    for (final f in figures) {
      f.lit = toward(f.lit, f.running ? 1 : .62, .8);
      f.focus = toward(
        f.focus,
        focused == null
            ? 1
            : (focused == f.agent.id ? 1.3 : (f.isHuman ? .8 : .1)),
        .25,
      );
      if (f.isComet) {
        // While it is wound in, nobody can tell the sides apart.
        if (time >= f.leaveAt) f.side = f._to;
        _release(f);
        continue;
      }
      f.head = toward(f.head, f._headTo, .9);
      f.turn = toward(f.turn, f._turnTo, 1.2);
      if (f.isHuman) {
        for (var c = 0; c < 3; c++) {
          f.color[c] = toward(f.color[c], f._colorTo[c], .25);
        }
        // The ball comes and goes with the end of the line.
        if (f.leaving || time < f.inAt + climb) {
          f.ball = f.leaving
              ? mix(f._riseFrom, .2, ease((time - f.outAt - .2) / 2.2))
              : mix(10.4, runFrom, ease((time - f.inAt) / climb));
          f._push = f.rush = 0;
          continue;
        }
      }
      if (time < f.inAt + .85 * show) {
        f.ball = .9;
        f._push = f.rush = 0;
        continue;
      }
      if (time < f.riseEnd) {
        final way = ease((time - f._riseAt) / _rise);
        f.ball = mix(f._riseFrom, math.min(f._riseFrom, runFrom), way);
        f.rush = toward(f.rush, 0, .18);
        continue;
      }
      // The ball moves as the agent does: a finished step throws it down, an
      // action lets it slide, and while the agent thinks or waits it stands.
      final shove = f._push * (1 - math.exp(-dt / .38));
      f._push -= shove;
      f.rush = toward(f.rush, unit(shove / dt / 1.2), .18);
      final double slide;
      if (!f.running) {
        slide = 0;
      } else if (f.doing == OrbitDoing.thinking || time - f.lineAt > 3) {
        slide = .03;
      } else {
        slide = .2 * f.size.speed;
      }
      f.ball = math.min(
        lowest,
        f.ball + (slide + 1.1 * math.max(0, runFrom - f.ball)) * dt + shove,
      );
    }
  }

  // ---- places ----
  double x = 0, y = 0, z = 0;

  /// 1 while a person's strand still swings wide around the others, 0 once it
  /// has wound in between them.
  double _loose(OrbitFigure f) => !f.isHuman
      ? 0
      : math.max(
          1 - ease((time - f.inAt) / (climb + 1.6)),
          f.leaving ? ease((time - f.outAt) / 2) : 0,
        );

  /// Puts the point at depth [s] of strand [f] into [x], [y], [z].
  void strandAt(OrbitFigure f, double s) {
    final m = ease(s / 3.1), a = f.size.sway, t = drift, i = f.slot;
    final lead =
        a *
        (.2 * math.sin(1.15 * s - t * .95 + i * 2.1) +
            .17 * math.sin(t * .43 + i * 1.7));
    final loose = _loose(f);
    final r =
        radius *
        (1 +
            (tight ? .25 : .7) * loose +
            a *
                (.13 * math.sin(.8 * s - t * .7 + i * 2.6) +
                    .07 * math.sin(1.9 * s - t * 1.25 + i)));
    final th =
        _wind * (s - flow) - spin + .55 + f.turn * tau + lead - 1.4 * loose;
    x = mix(f.head, r * math.sin(th), m);
    y = top - s;
    z = r * math.cos(th) * m;
  }

  /// Where a comet begins. On narrow screens that is beside the helix, because
  /// the place above it belongs to the last strand.
  double get cometBirth => tight ? .1 : top - .1;

  /// A tail is not seen above this height. It grows out of the place where the
  /// comet began.
  double cometSky(OrbitFigure f) =>
      mix(cometBirth + .1, top, ease((time - f.inAt - .6 * show - 1) / 5));

  /// Where a comet waits: high enough for its name and its line of text to stay
  /// clear of the stars below, also with large text.
  double get cometY {
    final stars = tight ? floor / scale - 5 + 96 / scale + .33 : -2.95;
    final text = (12 + (tight ? 36 : 59) * textScale) / scale;
    return math.min(1, math.max(-1.1, stars + text + .35));
  }

  double cometHead(OrbitFigure f) {
    final fall = ease((time - f.inAt - .6 * show) / 3);
    final out = math.max(0.0, time - f.outAt);
    return mix(cometBirth, cometY, fall) +
        .05 * math.sin(time * .55 + f.slot) -
        .55 * out * out -
        .25 * out;
  }

  double cometLight(OrbitFigure f) =>
      unit((time - f.inAt - .58 * show) / .8) * unit((cometHead(f) + 11) / 2);

  /// 0 beside the helix, 1 wound in.
  double wound(OrbitFigure f, [double back = 0]) {
    final then = time - back;
    return ease((then - f.flyAt) / _in) * (1 - ease((then - f.leaveAt) / _out));
  }

  /// A comet's tail is where its head was a moment ago: [d] is the distance
  /// behind the head.
  void cometAt(OrbitFigure f, double d, double head) {
    final then = time - d / 1.7, j = wound(f, d / 1.7);
    final side = then < f.leaveAt ? f._from : f._to;
    final th = f._from * tau / 4 - _circling * math.max(0, then - f.flyAt);
    x = mix(side * cometX, 1.3 * radius * math.sin(th), j);
    // It rises and sinks a little on its way, which runs on into the tail.
    y = head + d + .2 * j * math.sin(1.9 * (then - f.flyAt));
    z = 1.3 * radius * math.cos(th) * j;
  }

  void pointAt(OrbitFigure f, double s) {
    if (!f.isComet) return strandAt(f, s);
    final head = cometHead(f);
    cometAt(f, math.max(0, top - s - head), head);
  }

  double depth(OrbitMessage m) => born + flow - m.flow;

  /// 0..1: whether the name above a strand can be read. A person's appears with
  /// the end of the line and goes with the figure.
  double nameLight(OrbitFigure f) {
    final since = time - f.inAt - (f.isHuman ? climb - .3 : 0);
    final gone = time - f.outAt - (f.isHuman ? stay - .3 : 0);
    return unit(since / 1.2) * (1 - unit(gone / 1.5));
  }

  Offset toScreen(double x, double y, double z) {
    final f = camera / (camera - z) * scale;
    return Offset(width / 2 + x * f, height / 2 - y * f);
  }

  Offset ballOnScreen(OrbitFigure f) {
    strandAt(f, f.ball);
    return toScreen(x, y, z);
  }

  /// The agent whose ball, comet or upper strand is at [at].
  OrbitFigure? hit(Offset at) {
    OrbitFigure? best;
    var near = 30.0;
    for (final f in figures) {
      if (f.leaving || time < f.inAt + show) continue;
      if (f.isComet) {
        final head = cometHead(f);
        for (var d = 0.0; d < 1.6; d += .2) {
          cometAt(f, d, head);
          final gap = (toScreen(x, y, z) - at).distance;
          if (gap < near) (near, best) = (gap, f);
        }
      } else {
        final gap = (ballOnScreen(f) - at).distance;
        if (gap < near) (near, best) = (gap, f);
      }
    }
    return best;
  }

  /// Brightness of the light shaft at a point.
  double pool(double x, double y) {
    final a = width / height, x0 = 3.6 * a;
    final dx = -x0, dy = -10.1, l = math.sqrt(dx * dx + dy * dy);
    final along = ((x - x0) * dx + (y - 8.5) * dy) / l;
    final across = ((x - x0) * dy - (y - 8.5) * dx) / l;
    return .055 +
        1.25 *
            bell(across / (1.25 + along * .125)) *
            (.62 + .38 * ramp(-radius, radius, x)) *
            ramp(-6.2, -3.4, y);
  }
}
