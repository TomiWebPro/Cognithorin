import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import 'orbit_canvas.dart';
import 'orbit_choices.dart';
import 'orbit_engine.dart';
import 'orbit_mark.dart';
import 'orbit_star.dart';

/// Draws an [OrbitEngine] as fine lines or as particles.
///
/// Everything is worked out on the CPU and handed over in one piece per frame,
/// so it looks the same on every platform Flutter runs on.
class OrbitPainter extends CustomPainter {
  OrbitPainter({
    required this.engine,
    required this.brush,
    required this.style,
    super.repaint,
  });

  final OrbitEngine engine;
  final OrbitBrush brush;
  final OrbitStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    engine.layout(size);
    brush.paint(canvas, size, engine, style);
  }

  @override
  bool shouldRepaint(OrbitPainter old) =>
      old.engine != engine || old.brush != brush || old.style != style;
}

/// How the lines of a strand are wound. Agents of the same maker get different
/// ones, so they can be told apart although their colours are close.
class _Weave {
  const _Weave(this.threads, this.twist, [this.span = 1]);
  final int threads;
  final double twist;

  /// Part of the way round that carries lines; the rest stays open.
  final double span;
}

const _weaves = [
  _Weave(7, 2.3),
  _Weave(4, .8),
  _Weave(10, 5.2),
  _Weave(6, 2.3, .62),
  _Weave(8, -3.4),
  _Weave(3, 3),
];

/// The buffers and pictures needed for drawing, kept from frame to frame.
class OrbitBrush {
  OrbitBrush({int seed = 7}) : _random = math.Random(seed) {
    _seed();
  }

  final math.Random _random;

  /// 0 is the finest picture. Raised while the device cannot keep up.
  int level = 0;
  static const levels = 4;
  static const _perStrand = [36000, 28000, 21000, 15000];
  static const _pixels = [2.1e6, 1.4e6, 1e6, .7e6];

  /// Pixels of the screen for one pixel of the layout.
  double ratio = 1;

  /// The particles of a strand. Until the first picture of them is ready they
  /// are drawn as sprites, and then fewer have to do.
  int get _count => _onCanvas ? _perStrand[level] : 14000;

  // ---- pictures ----
  static const double _spriteSize = 64;
  ui.Image? _sprite;
  ui.FragmentShader? _light;
  final ui.Paint _lightPaint = ui.Paint();
  final ui.Paint _add = ui.Paint()
    ..blendMode = ui.BlendMode.plus
    ..filterQuality = ui.FilterQuality.low;
  final ui.Paint _over = ui.Paint();

  Future<void> load() async {
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/orbit_light.frag',
      );
      _light = program.fragmentShader();
    } catch (error) {
      // Without the shaft of light the background is plain black.
      debugPrint('Orbit light unavailable: $error');
    }
  }

  void dispose() {
    _sprite?.dispose();
    _light?.dispose();
    _room?.dispose();
    _canvas.dispose();
  }

  static ui.Image _makeSprite() {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    const c = ui.Offset(_spriteSize / 2, _spriteSize / 2);
    final stops = [for (var k = 0; k <= 12; k++) k / 12];
    canvas.drawCircle(
      c,
      _spriteSize / 2,
      ui.Paint()
        ..shader = ui.Gradient.radial(c, _spriteSize / 2, [
          for (final d in stops)
            ui.Color.fromRGBO(
              255,
              255,
              255,
              math.max(0, math.exp(-d * d * 2.6) - .0743) / .9257,
            ),
        ], stops),
    );
    final picture = recorder.endRecording();
    final image = picture.toImageSync(_spriteSize.toInt(), _spriteSize.toInt());
    picture.dispose();
    return image;
  }

  // ---- light to screen colour ----
  static const double _most = 9;
  static final Uint8List _tone = Uint8List.fromList([
    for (var k = 0; k < 2048; k++)
      () {
        final x = k / 2047;
        return OrbitCanvas.screenByte(x * x * _most);
      }(),
  ]);

  static int _byte(double light) => light <= 0
      ? 0
      : _tone[light >= _most
            ? 2047
            : (math.sqrt(light / _most) * 2047).toInt()];

  // ---- grains ----
  static const int _maxGrains = 76000;
  final Float32List _place = Float32List(_maxGrains * 4);
  final Float32List _cut = Float32List(_maxGrains * 4);
  final Int32List _ink = Int32List(_maxGrains);
  int _grains = 0;

  // Random but lasting properties of the grains.
  static const int _pool = 56000;
  final Float32List _along = Float32List(_pool);
  final Float32List _speed = Float32List(_pool);
  final Float32List _size = Float32List(_pool);
  final Float32List _glint = Float32List(_pool);
  final Float32List _side = Float32List(_pool);
  final Float32List _deep = Float32List(_pool);
  final Float32List _chance = Float32List(_pool);

  // The comet's threads.
  static const int _tails = 30;
  final Float32List _tail = Float32List(_tails * 4);

  double _gauss() =>
      math.sqrt(-2 * math.log(_random.nextDouble() + 1e-9)) *
      math.cos(tau * _random.nextDouble());

  void _seed() {
    double rnd() => _random.nextDouble();
    for (var k = 0; k < _maxGrains; k++) {
      _cut[k * 4 + 2] = _cut[k * 4 + 3] = _spriteSize;
    }
    for (var k = 0; k < _pool; k++) {
      final far = rnd() < .07 ? 3.2 : 1.0;
      final lane = (rnd() * 4 - 2).round() / 2;
      _along[k] = rnd();
      _speed[k] = 1 + .35 * rnd() * rnd();
      _size[k] = .42 + .95 * math.pow(rnd(), 9);
      _glint[k] =
          (far > 1 ? .3 : 1) *
          (.07 + 1.25 * math.pow(rnd(), 4)) *
          (1 - .55 * lane.abs());
      _side[k] = (lane * .75 + _gauss() * .11) * far;
      _deep[k] = _gauss() * far;
      _chance[k] = rnd();
    }
    for (var k = 0; k < _tails; k++) {
      final lane = _gauss() * .62;
      _tail[k * 4] = lane;
      _tail[k * 4 + 1] = _gauss() * .6;
      _tail[k * 4 + 2] = rnd();
      _tail[k * 4 + 3] =
          1.1 + 3.9 * math.pow(rnd(), .8) * math.exp(-lane * lane * .5);
    }
  }

  // ---- lines ----
  static const int _maxPoints = 65000;
  final Float32List _xy = Float32List(_maxPoints * 2);
  final Int32List _rgba = Int32List(_maxPoints);
  Uint16List _index = Uint16List(300000);
  int _points = 0;
  final List<_Chunk> _chunks = [];
  int _chunksUsed = 0;

  // ---- the curve of each strand, worked out once per frame ----
  static const int _n = 240, _f = 12;
  final List<Float64List> _curves = [
    for (var i = 0; i < 5; i++) Float64List(_n * _f),
  ];
  static const int _cn = 90;
  static const double _tailLength = 6.4;
  final List<Float64List> _comets = [
    for (var i = 0; i < 2; i++) Float64List(_cn * 10),
  ];

  late OrbitEngine _e;
  late bool _dust;
  double _w2 = 0, _h2 = 0, _px = 1, _glow = 1;

  void paint(
    ui.Canvas canvas,
    ui.Size size,
    OrbitEngine engine,
    OrbitStyle style,
  ) {
    _e = engine;
    _dust = style == OrbitStyle.particles;
    _w2 = size.width / 2;
    _h2 = size.height / 2;
    _px = engine.scale;
    _glow = mix(.3, 1, engine.wake);
    _grains = _points = _chunksUsed = 0;

    if (_dust) {
      if (_canvas.free) _paintParticles(size);
      final image = _canvas.image;
      if (image != null) {
        canvas.drawImageRect(
          image,
          ui.Rect.fromLTWH(0, 0, image.width * 1.0, image.height * 1.0),
          ui.Offset.zero & size,
          _roomPaint,
        );
        return;
      }
    } else {
      _canvas.clear();
    }

    final light = _light;
    if (light == null) {
      canvas.drawColor(const ui.Color(0xFF000000), ui.BlendMode.src);
    } else if (level == 0) {
      _shine(light, size);
      canvas.drawRect(ui.Offset.zero & size, _lightPaint);
    } else {
      _drawRoom(canvas, size, light);
    }

    _paintFigures();
    if (!_dust) _drawLines(canvas);
    if (_grains > 0) {
      canvas.drawRawAtlas(
        _sprite ??= _makeSprite(),
        Float32List.sublistView(_place, 0, _grains * 4),
        Float32List.sublistView(_cut, 0, _grains * 4),
        Int32List.sublistView(_ink, 0, _grains),
        ui.BlendMode.modulate,
        null,
        _add,
      );
    }
  }

  void _paintFigures() {
    final engine = _e;
    for (final f in engine.strands) {
      if (engine.time >= f.inAt) _strand(f);
    }
    for (final f in engine.comets) {
      if (engine.time >= f.inAt) _comet(f);
    }
    for (final m in engine.messages) {
      _message(m);
    }
    for (final s in engine.stars) {
      if (engine.time >= s.inAt) _star(s);
    }
    for (final f in engine.figures) {
      final p = _mark(f);
      if (p > 0 && p < 1) _dust ? _markDust(f, p) : _markLines(f, p);
    }
  }

  final OrbitCanvas _canvas = OrbitCanvas();
  bool _onCanvas = false;

  /// Makes the picture for the next frame.
  void _paintParticles(ui.Size size) {
    final most = math.sqrt(_pixels[level] / (size.width * size.height));
    _canvas.begin(size, math.min(ratio, most), _e.drift, _e.wake);
    _onCanvas = true;
    _paintFigures();
    _onCanvas = false;
    _canvas.finish();
  }

  void _shine(ui.FragmentShader light, ui.Size size) {
    light
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, _e.drift)
      ..setFloat(3, mix(.45, 1, _e.wake));
    _lightPaint.shader = light;
  }

  ui.Image? _room;
  double _roomAt = -9;

  /// The shaft of light from a small picture that is renewed now and then. It
  /// drifts so slowly that this is hardly seen, and saves most of the work.
  void _drawRoom(ui.Canvas canvas, ui.Size size, ui.FragmentShader light) {
    final small = ui.Size(
      (size.width / 2).ceilToDouble(),
      (size.height / 2).ceilToDouble(),
    );
    final old = _room;
    if (old == null ||
        old.width != small.width ||
        old.height != small.height ||
        (_e.drift - _roomAt).abs() > 1.5) {
      _shine(light, small);
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawRect(ui.Offset.zero & small, _lightPaint);
      final picture = recorder.endRecording();
      _room = picture.toImageSync(small.width.toInt(), small.height.toInt());
      picture.dispose();
      old?.dispose();
      _roomAt = _e.drift;
    }
    canvas.drawImageRect(
      _room!,
      ui.Offset.zero & small,
      ui.Offset.zero & size,
      _roomPaint,
    );
  }

  final ui.Paint _roomPaint = ui.Paint()..filterQuality = ui.FilterQuality.low;

  /// How far the maker's mark has got: it gathers, stands for a moment and
  /// runs down the strand; the same backwards when the agent leaves.
  ///
  /// A person has none: the strand itself winds in and comes loose again.
  double _mark(OrbitFigure f) => f.isHuman
      ? 1
      : f.leaving
      ? 1 - unit((_e.time - f.outAt - .9) / OrbitEngine.show)
      : unit((_e.time - f.inAt) / OrbitEngine.show);

  /// Where the grains of a strand begin in their store.
  static int _firstGrain(OrbitFigure f) =>
      f.slot < 4 ? f.slot * 14000 : _pool ~/ 8;

  // ---- helpers ----

  /// One soft dot at a place in the world. [wide] is its size in pixels.
  void _grain(
    double x,
    double y,
    double z,
    double r,
    double g,
    double b,
    double light,
    double wide,
  ) {
    if (light < .004) return;
    final f = OrbitEngine.camera / (OrbitEngine.camera - z) * _px;
    final far = 1 + 1.5 * ramp(.1, -1.7, z * 1.62 / _e.radius);
    final d = wide * (1 + (z > 0 ? z * .18 : 0)),
        shown = math.max(d * far, 1.5);
    light *= d * d / (shown * shown) * (1 + .5 * (far - 1));
    _dot(_w2 + x * f, _h2 - y * f, shown, r, g, b, light);
  }

  void _dot(
    double sx,
    double sy,
    double wide,
    double r,
    double g,
    double b,
    double light,
  ) {
    if (sy < -wide || sy > _h2 * 2 + wide) return;
    if (_onCanvas) {
      final much = math.min(light, _most) * OrbitCanvas.unitLight;
      return _canvas.dot(
        sx,
        sy,
        wide,
        (r * much).toInt(),
        (g * much).toInt(),
        (b * much).toInt(),
      );
    }
    if (_grains >= _maxGrains) return;
    final at = _grains * 4, scale = wide / _spriteSize;
    _place[at] = scale;
    _place[at + 1] = 0;
    _place[at + 2] = sx - wide / 2;
    _place[at + 3] = sy - wide / 2;
    _ink[_grains++] =
        0xFF000000 |
        _byte(r * light) << 16 |
        _byte(g * light) << 8 |
        _byte(b * light);
  }

  /// Light spilling around something bright. [much] is its brightness on
  /// screen, 0..1.
  void _halo(
    double x,
    double y,
    double z,
    double wide,
    Float64List c,
    double much,
  ) {
    if (much < .004 || _grains >= _maxGrains) return;
    final f = OrbitEngine.camera / (OrbitEngine.camera - z) * _px;
    final at = _grains * 4, d = wide * _px;
    int part(double v) => (math.min(1, much) * (.35 + .65 * v) * 255).round();
    if (_onCanvas) {
      final sx = _w2 + x * f, sy = _h2 - y * f;
      return _canvas.glow(sx, sy, d, part(c[0]), part(c[1]), part(c[2]));
    }
    _place[at] = d / _spriteSize;
    _place[at + 1] = 0;
    _place[at + 2] = _w2 + x * f - d / 2;
    _place[at + 3] = _h2 - y * f - d / 2;
    _ink[_grains++] =
        0xFF000000 | part(c[0]) << 16 | part(c[1]) << 8 | part(c[2]);
  }

  /// A colour for lines: as bright as [light] allows, the rest as transparency.
  static int _shade(double r, double g, double b, double light) {
    final x = _byte(r * light), y = _byte(g * light), z = _byte(b * light);
    final most = math.max(x, math.max(y, z));
    if (most == 0) return 0;
    return most << 24 |
        (x * 255 ~/ most) << 16 |
        (y * 255 ~/ most) << 8 |
        (z * 255 ~/ most);
  }

  /// Strands, balls and rings all darken in the same way at the back.
  double _back(double z) =>
      .05 + .95 * math.pow(ramp(-1.7, 1.5, z * 1.62 / _e.radius), 1.8);

  // ---- strand ----
  void _strand(OrbitFigure f) {
    final e = _e, t = e.time, table = _curves[f.slot];
    final since = t - f.inAt, gone = t - f.outAt;
    final double from, to;
    if (f.isHuman) {
      from = 11 - 12 * ease(since / OrbitEngine.climb);
      to = f.leaving ? 10.6 - 10.7 * ease((gone - .2) / 2.2) : 99;
    } else {
      from = f.leaving ? 11 * ease((gone - .5) / 2.8) : -1;
      to = since > 4
          ? 99
          : 10.6 * ease((since - .58 * OrbitEngine.show) / 3.1) - .05;
    }
    final gw = e.thick * f.size.width;
    final hot = math.exp(-math.pow(math.max(0, t - f.hitAt) / 3.4, 3));
    final ball =
        (_dust ? .135 * (1 + .14 * hot * math.sin(t * 2.4)) : .08) *
        e.thick *
        mix(f.size.width, 1, .35) *
        (f.isHuman ? 1 : ease((since - .8 * OrbitEngine.show) / .8)) *
        (f.leaving ? 1 - ease((gone - (f.isHuman ? 1 : 0)) / 1.2) : 1);
    final news = t - f.lineAt, at = news * 1.9;
    final pulse = news < 4.4 ? 2.2 * math.sin(unit(news / 4.4) * math.pi) : 0.0;
    final strength = f.size.glow * f.lit * f.focus * (_dust ? 1.9 : 1);
    final lift = _dust ? .035 : .05;

    for (var n = 0; n < _n; n++) {
      final s = n / (_n - 1) * 10;
      e.strandAt(f, s - .01);
      final x0 = e.x, y0 = e.y, z0 = e.z;
      e.strandAt(f, s + .01);
      var tx = e.x - x0, ty = e.y - y0, tz = e.z - z0;
      final px = (e.x + x0) / 2, py = (e.y + y0) / 2, pz = (e.z + z0) / 2;
      final length = math.sqrt(tx * tx + ty * ty + tz * tz),
          stretch = length / .02;
      tx /= length;
      ty /= length;
      tz /= length;
      // A frame around the strand that does not flip.
      final m = ease(s / 3.1), grow = ease(s / 2.4);
      final ox = px * m, oy = .25 * (1 - m), oz = 1 - m + pz * m;
      var bx = ty * oz - tz * oy,
          by = tz * ox - tx * oz,
          bz = tx * oy - ty * ox;
      final bl = math.sqrt(bx * bx + by * by + bz * bz) + 1e-9;
      bx /= bl;
      by /= bl;
      bz /= bl;
      final cx = by * tz - bz * ty,
          cy = bz * tx - bx * tz,
          cz = bx * ty - by * tx;

      final loose =
          math.exp(-math.max(to - s, 0) / .42) +
          math.exp(-math.max(s - from, 0) / .42);
      final q = ball > .003 ? (s - f.ball) * stretch / ball : 9.0;
      final bulge = _dust ? .55 * ball * math.exp(-q * q * .9) : 0.0;
      // The ball leaves a fading wake above it, and none below.
      final above = f.ball - s;
      final wake = ball <= .003
          ? 0.0
          : (above > 0
                    ? (.9 + 2.8 * f.rush) *
                          math.exp(-above / (.4 + .9 * f.rush))
                    : .9 * bell(above / .07)) *
                unit(ball / (.05 * gw));
      final seen = ramp(from - .02, from + .1, s) * ramp(to + .02, to - .1, s);
      final front = ramp(-1.7, 1.5, pz * 1.62 / e.radius);
      final light =
          seen *
          (1 + 1.6 * loose + wake + pulse * bell((s - at) / .38)) *
          mix(
            .6,
            lift + (1.05 - lift) * math.pow(front, 1.8),
            ramp(0, 2.6, s),
          ) *
          e.pool(px, py) *
          strength;
      final double rx, ry;
      final r = _dust
          ? (1 + 4.5 * loose) * gw + 4 * bulge
          : (.022 + .068 * grow) * (1 + 1.9 * loose) * gw;
      if (_dust) {
        rx = (.016 + .088 * grow) * r;
        ry = (.012 + .02 * grow + .35 * bulge) * r;
      } else {
        rx = ry = r;
      }
      final o = n * _f;
      table[o] = px;
      table[o + 1] = py;
      table[o + 2] = pz;
      table[o + 3] = light;
      table[o + 4] = bx * rx;
      table[o + 5] = by * rx;
      table[o + 6] = bz * rx;
      table[o + 7] = cx * ry;
      table[o + 8] = cy * ry;
      table[o + 9] = cz * ry;
      table[o + 10] = r;
      table[o + 11] = .86 * (.022 + .068 * grow) * gw;
      // The haze around a strand: large soft dots, fewer on slow devices.
      final sparse = level > 1 && !_onCanvas;
      if (n % (sparse ? 14 : 7) == 3) {
        final much = math.min(light / (_dust ? 1.9 : 1), 3.0);
        _halo(
          px,
          py,
          pz,
          1.5,
          f.color,
          (sparse ? .060 : .030) * math.pow(much, 1.5) * _glow,
        );
      }
    }
    if (_onCanvas) {
      _strandDots(f, table);
    } else {
      _dust ? _strandDust(f, table) : _strandLines(f, table);
    }
    if (ball > .004) _ball(f, table, ball, hot);
  }

  void _strandDust(OrbitFigure f, Float64List table) {
    final count = _count, first = _firstGrain(f);
    final fair =
        math.pow(count / 105000, -.8) * (_e.tight ? .55 : 1) * _glow * .95;
    final r = f.color[0], g = f.color[1], b = f.color[2];
    final run = _e.flow * f.size.speed / 10, weave = f.weave % 4;
    for (var n = 0; n < count; n++) {
      var k = first + n;
      if (k >= _pool) k -= _pool;
      final own = _along[k];
      var u = own + run * _speed[k];
      u -= u.floorToDouble();
      final at = u * (_n - 1), i = at.toInt(), m = at - i;
      if (i >= _n - 1) continue;
      final o = i * _f, p = o + _f;
      var light = table[o + 3] + (table[p + 3] - table[o + 3]) * m;
      if (light < .0006) continue;
      var side = _side[k], deep = _deep[k];
      if (weave == 1) {
        // Beads: denser and thinner places that travel with the grains.
        final w = .5 + .5 * math.sin(own * 150);
        light *= .12 + 1.5 * w * w;
      } else if (weave == 2) {
        // Two thin lanes with a dark seam between them.
        side = (k.isEven ? 1.05 : -1.05) + side * .2;
        deep *= .5;
      } else if (weave == 3) {
        // One thin thread winding around the axis of the strand.
        final a = own * 95;
        side = side * .28 + 1.1 * math.sin(a);
        deep = deep * .5 + 1.6 * math.cos(a);
      }
      light *= _glint[k] * fair;
      if (light < .004) continue;
      final l = 1 - m;
      _grain(
        table[o] * l +
            table[p] * m +
            (table[o + 4] * l + table[p + 4] * m) * side +
            (table[o + 7] * l + table[p + 7] * m) * deep,
        table[o + 1] * l +
            table[p + 1] * m +
            (table[o + 5] * l + table[p + 5] * m) * side +
            (table[o + 8] * l + table[p + 8] * m) * deep,
        table[o + 2] * l +
            table[p + 2] * m +
            (table[o + 6] * l + table[p + 6] * m) * side +
            (table[o + 9] * l + table[p + 9] * m) * deep,
        r,
        g,
        b,
        light,
        _size[k] * 1.5,
      );
    }
  }

  // The curve of a strand in pixels: place, light, size of the dots, how much
  // larger they are at the back, and the two directions across the strand.
  static const int _q = 9;
  final Float64List _flat = Float64List(_n * _q);

  /// The same as [_strandDust], straight onto the canvas. There are so many of
  /// these dots that everything they share is worked out beforehand.
  void _strandDots(OrbitFigure f, Float64List table) {
    final count = _count, flat = _flat;
    final red = f.color[0] * OrbitCanvas.unitLight;
    final green = f.color[1] * OrbitCanvas.unitLight;
    final blue = f.color[2] * OrbitCanvas.unitLight;
    final fair =
        math.pow(count / 105000, -.8) * (_e.tight ? .55 : 1) * _glow * .95;
    for (var n = 0; n < _n; n++) {
      final o = n * _f, p = n * _q, z = table[o + 2];
      final k = OrbitEngine.camera / (OrbitEngine.camera - z) * _px;
      final far = 1 + 1.5 * ramp(.1, -1.7, z * 1.62 / _e.radius);
      flat[p] = _w2 + table[o] * k;
      flat[p + 1] = _h2 - table[o + 1] * k;
      flat[p + 2] = table[o + 3] * fair;
      flat[p + 3] = 1.5 * (1 + (z > 0 ? z * .18 : 0));
      flat[p + 4] = far;
      flat[p + 5] = table[o + 4] * k;
      flat[p + 6] = -table[o + 5] * k;
      flat[p + 7] = table[o + 7] * k;
      flat[p + 8] = -table[o + 8] * k;
    }
    final run = _e.flow * f.size.speed / 10, weave = f.weave % 4;
    final low = -4.0, high = _h2 * 2 + 4;
    var k = _firstGrain(f) - 1;
    for (var c = 0; c < count; c++) {
      if (++k == _pool) k = 0;
      final own = _along[k];
      var u = own + run * _speed[k];
      u -= u.floorToDouble();
      final at = u * (_n - 1), i = at.toInt(), m = at - i;
      if (i >= _n - 1) continue;
      final o = i * _q, p = o + _q;
      var light = (flat[o + 2] + (flat[p + 2] - flat[o + 2]) * m) * _glint[k];
      if (light < .004) continue;
      var side = _side[k], deep = _deep[k];
      if (weave != 0) {
        if (weave == 1) {
          final w = .5 + .5 * math.sin(own * 150);
          light *= .12 + 1.5 * w * w;
        } else if (weave == 2) {
          side = (k.isEven ? 1.05 : -1.05) + side * .2;
          deep *= .5;
        } else {
          final a = own * 95;
          side = side * .28 + 1.1 * math.sin(a);
          deep = deep * .5 + 1.6 * math.cos(a);
        }
      }
      final y =
          flat[o + 1] +
          (flat[p + 1] - flat[o + 1]) * m +
          flat[o + 6] * side +
          flat[o + 8] * deep;
      if (y < low || y > high) continue;
      final x =
          flat[o] +
          (flat[p] - flat[o]) * m +
          flat[o + 5] * side +
          flat[o + 7] * deep;
      final far = flat[o + 4], wide = _size[k] * flat[o + 3];
      var shown = wide * far;
      if (shown < 1.5) shown = 1.5;
      light *= wide * wide / (shown * shown) * (.5 + .5 * far);
      if (light > _most) light = _most;
      _canvas.dot(
        x,
        y,
        shown,
        (red * light).toInt(),
        (green * light).toInt(),
        (blue * light).toInt(),
      );
    }
  }

  // Screen positions and light of one line, before it gets its width.
  final Float64List _lx = Float64List(400), _ly = Float64List(400);
  final Int32List _lc = Int32List(400);
  final Float64List _lw = Float64List(400);

  /// Gives the line in [_lx], [_ly] a soft width; returns its first point.
  int _ribbon(int count) {
    final first = _points;
    if (first + count * 3 > _maxPoints) return -1;
    for (var n = 0; n < count; n++) {
      final a = n == 0 ? 0 : n - 1, b = n == count - 1 ? n : n + 1;
      var dx = _lx[b] - _lx[a], dy = _ly[b] - _ly[a];
      final l = math.sqrt(dx * dx + dy * dy) + 1e-6, w = _lw[n];
      dx *= w / l;
      dy *= w / l;
      final v = _points, o = v * 2;
      _xy[o] = _lx[n] + dy;
      _xy[o + 1] = _ly[n] - dx;
      _xy[o + 2] = _lx[n];
      _xy[o + 3] = _ly[n];
      _xy[o + 4] = _lx[n] - dy;
      _xy[o + 5] = _ly[n] + dx;
      final c = _lc[n];
      _rgba[v] = _rgba[v + 2] = c & 0xFFFFFF;
      _rgba[v + 1] = c;
      _points += 3;
    }
    return first;
  }

  _Chunk _chunk(double z) {
    if (_chunksUsed == _chunks.length) _chunks.add(_Chunk());
    return _chunks[_chunksUsed++]
      ..z = z
      ..strips.clear();
  }

  double get _fine => (_e.tight ? .0062 : .0078) * _px;
  double get _hair => math.max(1.15, _fine * 2);

  /// A line cannot be thinner than a pixel; in small windows it is fainter.
  double get _thin => math.min(1, _fine / .55);

  void _strandLines(OrbitFigure f, Float64List table) {
    final weave = _weaves[f.weave % _weaves.length];
    const per = 12;
    final first = _chunksUsed;
    for (var n = 0; n + 1 < _n; n += per) {
      _chunk(table[math.min(n + per ~/ 2, _n - 1) * _f + 2]);
    }
    // The dark inside of the strand hides what is behind it.
    final core = _points;
    if (core + _n * 4 > _maxPoints) return;
    for (var n = 0; n < _n; n++) {
      final o = n * _f,
          a = math.max(0, n - 1) * _f,
          b = math.min(_n - 1, n + 1) * _f;
      final k = OrbitEngine.camera / (OrbitEngine.camera - table[o + 2]) * _px;
      final sx = _w2 + table[o] * k, sy = _h2 - table[o + 1] * k;
      var dx = table[b] - table[a], dy = -(table[b + 1] - table[a + 1]);
      final l = math.sqrt(dx * dx + dy * dy) + 1e-9, h = table[o + 11] * k;
      dx /= l;
      dy /= l;
      for (var side = 0; side < 4; side++) {
        final w =
            const [-1, -1, 1, 1][side] *
            (side == 0 || side == 3 ? h + .8 : math.max(0, h - .8));
        final v = _points++;
        _xy[v * 2] = sx - dy * w;
        _xy[v * 2 + 1] = sy + dx * w;
        _rgba[v] = (side == 1 || side == 2) && table[o + 3] > 1e-4
            ? 0xFF000000
            : 0;
      }
    }
    for (var c = first; c < _chunksUsed; c++) {
      final n = (c - first) * per, end = math.min(n + per, _n - 1);
      for (var side = 0; side < 3; side++) {
        _chunks[c].strips.add((core + n * 4 + side, end - n, 4, 1));
      }
    }
    final r = f.color[0], g = f.color[1], b = f.color[2];
    final run = _e.flow * f.size.speed,
        hair = _hair * mix(f.size.width, 1, .25),
        thin = _thin;
    for (var t = 0; t < weave.threads; t++) {
      final a0 = t / weave.threads * weave.span * tau;
      for (var n = 0; n < _n; n++) {
        final o = n * _f, s = n / (_n - 1) * 10;
        final a = a0 + (s - run) * weave.twist;
        final ca = math.cos(a), sa = math.sin(a), w = table[o + 10];
        final ox = table[o + 4] * ca + table[o + 7] * sa;
        final oy = table[o + 5] * ca + table[o + 8] * sa;
        final oz = table[o + 6] * ca + table[o + 9] * sa;
        final z = table[o + 2] + oz;
        final k = OrbitEngine.camera / (OrbitEngine.camera - z) * _px;
        final facing = (ox * .497 + oy * .547 + oz * .676) / w;
        final far = 1 + .9 * ramp(.1, -1.7, z * 1.62 / _e.radius);
        final light =
            table[o + 3] *
            _glow *
            thin /
            far *
            (.42 + .75 * math.pow(math.max(facing, 0), 1.4)) *
            ramp(-.7, -.35, oz / w);
        _lx[n] = _w2 + (table[o] + ox) * k;
        _ly[n] = _h2 - (table[o + 1] + oy) * k;
        _lw[n] = hair * far;
        _lc[n] = _shade(r, g, b, light);
      }
      final at = _ribbon(_n);
      if (at < 0) return;
      for (var c = first; c < _chunksUsed; c++) {
        final n = (c - first) * per, end = math.min(n + per, _n - 1);
        _chunks[c].strips
          ..add((at + n * 3, end - n, 3, 1))
          ..add((at + n * 3 + 1, end - n, 3, 1));
      }
    }
  }

  // ---- ball ----
  void _ball(OrbitFigure f, Float64List table, double size, double hot) {
    final e = _e;
    e.strandAt(f, f.ball);
    final x = e.x, y = e.y, z = e.z;
    // It is darker at the back, but never so dark that one loses sight of it.
    final back = math.max(.36, _back(z));
    final bright = .95 + .7 * hot;
    final white = .04 + .16 * math.max(bright - .95, 0);
    final r = mix(f.color[0], 1, white);
    final g = mix(f.color[1], 1, white), b = mix(f.color[2], 1, white);
    final much = back * f.focus * mix(.7, 1, f.lit) * _glow;
    _halo(x, y, z, .9, f.color, (.05 + .13 * hot) * much);
    final since = e.time - f.hitAt, rim = ease(since / 1.5);
    final ring = since < 1.5 ? .55 * (1 - rim) * (1 - rim) * much : 0.0;
    final ringSize = math.max(size, .1 * e.thick) * (1.05 + 1.5 * rim);
    if (_dust) {
      const count = 900;
      final fair = math.pow(count / 4500, -.8) * (e.tight ? .5 : 1);
      final h = f.slot * 2.1, d = e.drift;
      for (var k = 0; k < count; k++) {
        final far = _along[k], c = _chance[k];
        // Dense in the middle, loose and uneven outside.
        final q = far < .6
            ? math.pow(c, 1 / 3) * (.5 + .34 * _chance[k + count])
            : far < .9
            ? .6 - math.log(c + 1e-4) * .3
            : .95 - math.log(c + 1e-3) * .5;
        final v = 2 * _along[k + count] - 1;
        final a = _along[k + 2 * count] * tau + d * (.35 + c * 1.3);
        final w = math.sqrt(1 - v * v);
        final dx0 = math.cos(a) * w, dz = math.sin(a) * w;
        final dx = dx0 * .8 - v * .6, dy = dx0 * .6 + v * .8;
        final lump =
            1 +
            math.min(q, 1.2) *
                (.34 * math.sin(dx * 2.7 + d * .8 + h) +
                    .3 * math.sin(dy * 3.9 - d * .6 + h * 1.7) +
                    .22 * math.sin(dz * 5.3 + dx * 3.1 + d * .45));
        final wide = size * q * lump;
        _grain(
          x + dx * wide,
          y + dy * wide + .16 * size * _deep[k].clamp(-2, 2) * q,
          z + dz * wide,
          r,
          g,
          b,
          .7 *
              math.exp(-q * .55) *
              bright *
              (.72 + .5 * (dx * .445 + dy * .545 + dz * .693)) *
              (.1 + 1.25 * math.pow(_chance[k + 3 * count], 3.2)) *
              fair *
              much,
          _size[k] * 1.5,
        );
      }
      if (ring > 0) {
        for (var k = 0; k < 150; k++) {
          final a = _along[k] * tau, q = ringSize + _deep[k] * .008;
          _grain(
            x + math.cos(a) * q,
            y + math.sin(a) * q,
            z + .3 * e.thick,
            r,
            g,
            b,
            ring * 6 * (.1 + math.pow(_chance[k], 3)),
            _size[k] * 1.5,
          );
        }
      }
      return;
    }
    // A small matt ball inside the tube of lines.
    final i = (f.ball / 10 * (_n - 1)).round().clamp(0, _n - 1);
    final wide = math.min(size, table[i * _f + 10] * .92);
    final k = OrbitEngine.camera / (OrbitEngine.camera - z) * _px;
    final sx = _w2 + x * k, sy = _h2 - y * k, rad = wide * k;
    final light = (.17 + .26 * bright) * much;
    final white2 = mix(.1, .2, hot);
    final cr = mix(f.color[0], 1, white2);
    final cg = mix(f.color[1], 1, white2), cb = mix(f.color[2], 1, white2);
    const sides = 20;
    if (_points + sides * 4 + 2 + 150 > _maxPoints) return;
    // Opaque, so that the lines behind it do not show through. Once more on
    // top of everything, but fainter, so that it shines through the strands
    // that pass in front of it.
    for (final (at, alpha) in [(z + .002, 255), (90.0, 120)]) {
      final chunk = _chunk(at);
      final mid = _points++;
      _xy[mid * 2] = sx;
      _xy[mid * 2 + 1] = sy;
      int solid(double l) =>
          alpha << 24 |
          _byte(cr * l) << 16 |
          _byte(cg * l) << 8 |
          _byte(cb * l);
      _rgba[mid] = solid(light * 1.35);
      for (var s = 0; s < sides; s++) {
        final a = s / sides * tau;
        for (final edge in const [-.5, .8]) {
          final v = _points++;
          _xy[v * 2] = sx + math.cos(a) * (rad + edge);
          _xy[v * 2 + 1] = sy + math.sin(a) * (rad + edge);
          final c = solid(light * .85);
          _rgba[v] = edge < 0 ? c : c & 0xFFFFFF;
        }
      }
      chunk.strips.add((mid, sides, 0, 0));
    }
    if (ring > 0) {
      for (var s = 0; s <= 48; s++) {
        final a = s / 48 * tau;
        _lx[s] = sx + math.cos(a) * ringSize * k;
        _ly[s] = sy + math.sin(a) * ringSize * k;
        _lw[s] = _hair;
        _lc[s] = _shade(r, g, b, ring);
      }
      final at = _ribbon(49);
      if (at >= 0) {
        _chunk(z + .5).strips
          ..add((at, 48, 3, 1))
          ..add((at + 1, 48, 3, 1));
      }
    }
  }

  // ---- comet ----
  void _comet(OrbitFigure f) {
    final e = _e, head = e.cometHead(f), table = _comets[f.slot];
    final sky = e.cometSky(f);
    final comes =
        e.cometLight(f) *
        mix(f.size.glow, 1, .75) *
        f.focus *
        mix(.7, 1, f.lit);
    for (var n = 0; n < _cn; n++) {
      final d = n / (_cn - 1) * _tailLength;
      e.cometAt(f, d + .06, head);
      final x1 = e.x, y1 = e.y, z1 = e.z;
      e.cometAt(f, d, head);
      var tx = x1 - e.x, ty = y1 - e.y, tz = z1 - e.z;
      final l = math.sqrt(tx * tx + ty * ty + tz * tz) + 1e-9;
      tx /= l;
      ty /= l;
      tz /= l;
      var ax = ty + 1e-4, ay = -tx;
      final al = math.sqrt(ax * ax + ay * ay) + 1e-9;
      ax /= al;
      ay /= al;
      final o = n * 10;
      table[o] = e.x;
      table[o + 1] = e.y;
      table[o + 2] = e.z;
      table[o + 3] =
          comes *
          ramp(sky + .02, sky - .55, e.y) *
          (e.z.abs() > .05 ? .3 + .7 * ramp(-1.5, 1, e.z) : 1) *
          mix(1, .5, ramp(.1, 1.2, (e.x.abs() - e.cometX).abs()));
      table[o + 4] = ax;
      table[o + 5] = ay;
      table[o + 6] = 0;
      table[o + 7] = ay * tz;
      table[o + 8] = -ax * tz;
      table[o + 9] = ax * ty - ay * tx;
    }
    _halo(table[0], table[1], table[2], 2.6, f.color, .17 * table[3] * _glow);
    for (var n = 6; n < 34; n += 7) {
      final o = n * 10;
      _halo(
        table[o],
        table[o + 1],
        table[o + 2],
        1.6,
        f.color,
        .05 * table[o + 3] * _glow * math.exp(-n * .05),
      );
    }
    if (_dust) {
      final count = _count * 2 ~/ 5;
      final first = f.slot * 14000;
      final fair = math.pow(count / 34000, -.8) * _glow * .8;
      for (var k = first; k < first + count; k++) {
        var w = _along[k] + e.drift * .1 * (.7 + .6 * _chance[k]) * 1.2;
        w -= w.floorToDouble();
        final d = -math.log(1 - w * .985) * 1.35;
        final wide = .012 + .045 * math.pow(d, 1.25);
        final light = math.exp(-d * .42) * 1.1 * math.min(1, w * 30 + .5);
        // _side has lanes; the tail needs an even spread.
        final side = (_deep[k] * .7 + _side[k] * .3) * 1.05;
        _tailPoint(table, d, side * wide, _side[_pool - 1 - k] * .5 * wide);
        if (_tl <= 0) continue;
        final m = unit(.1 + d * 1.25);
        _grain(
          _tx,
          _ty,
          _tz,
          mix(1, f.color[0], m),
          mix(1, f.color[1], m),
          mix(.97, f.color[2], m),
          light * _tl * _glint[k] * fair,
          _size[k] * 1.5,
        );
      }
      return;
    }
    const points = 54;
    final parts = [for (var c = 0; c < 6; c++) _chunk(0)];
    for (var t = 0; t < _tails; t++) {
      final j = t * 4, long = _tail[j + 3], phase = _tail[j + 2];
      for (var n = 0; n < points; n++) {
        // Closer together near the head, where the tail bends most.
        final u = math.pow(n / (points - 1), 1.35).toDouble(), d = u * long;
        final e0 = .012 + .27 * (1 - math.exp(-d * .5));
        final sway = math.sin(d * 1.7 + phase * tau - e.drift * 2.2) * .011 * d;
        _tailPoint(table, d, _tail[j] * e0 + sway, _tail[j + 1] * e0);
        final k = OrbitEngine.camera / (OrbitEngine.camera - _tz) * _px;
        final m = unit(.1 + d * 1.25);
        _lx[n] = _w2 + _tx * k;
        _ly[n] = _h2 - _ty * k;
        _lw[n] = _hair;
        _lc[n] = _shade(
          mix(1, f.color[0], m),
          mix(1, f.color[1], m),
          mix(.97, f.color[2], m),
          (.2 + .75 * (1 - math.exp(-d * 1.3))) *
              math.exp(-d * .5) *
              math.pow(1 - u, .8) *
              _tl *
              _thin *
              _glow,
        );
      }
      final at = _ribbon(points);
      if (at < 0) return;
      for (var c = 0; c < parts.length; c++) {
        final n = c * 9, end = math.min(n + 9, points - 1);
        parts[c].strips
          ..add((at + n * 3, end - n, 3, 1))
          ..add((at + n * 3 + 1, end - n, 3, 1));
      }
    }
    for (var c = 0; c < parts.length; c++) {
      final d = math.pow((c * 9 + 4) / (points - 1), 1.35) * 2.6;
      parts[c].z = table[(d / _tailLength * (_cn - 1)).round() * 10 + 2];
    }
  }

  double _tx = 0, _ty = 0, _tz = 0, _tl = 0;
  void _tailPoint(Float64List table, double d, double a, double b) {
    final at = d / _tailLength * (_cn - 1), i = at.toInt();
    if (i >= _cn - 1) {
      _tl = 0;
      return;
    }
    final m = at - i, n = 1 - m, o = i * 10, p = o + 10;
    double v(int k) => table[o + k] * n + table[p + k] * m;
    _tl = v(3);
    _tx = v(0) + v(4) * a + v(7) * b;
    _ty = v(1) + v(5) * a + v(8) * b;
    _tz = v(2) + v(9) * b;
  }

  // ---- message: lines or grains leaving one strand and joining the other ----
  final Float64List _curve = Float64List(12);

  void _message(OrbitMessage m) {
    final e = _e, a = e.time - m.bornAt, s = e.depth(m);
    var held = 1.0;
    for (final f in [m.from, m.to]) {
      if (f.leaving) held *= 1 - unit((e.time - f.outAt) / 1.2);
      if (!f.isComet) continue;
      // A comet lets go of the line before it leaves, and when the line has
      // sunk below its head.
      held *= f.flyAt > m.bornAt
          ? 0
          : ease((f.leaveAt - e.time + 1.2) / 1.6) * ramp(6.4, 5.4, s);
    }
    held *= math.max(m.from.focus, m.to.focus);
    if (held <= 0) return;
    final h = .85 * e.radius / 1.62;
    void end(OrbitFigure f, double d, double way, int o) {
      e.pointAt(f, s + d + way);
      final x = e.x, y = e.y, z = e.z;
      e.pointAt(f, s + d);
      final dx = x - e.x, dy = y - e.y, dz = z - e.z;
      final l = math.sqrt(dx * dx + dy * dy + dz * dz) + 1e-9;
      _curve[o] = e.x;
      _curve[o + 1] = e.y;
      _curve[o + 2] = e.z;
      _curve[o + 3] = dx / l * h;
      _curve[o + 4] = dy / l * h;
      _curve[o + 5] = dz / l * h;
    }

    end(m.from, -.24, .04, 0);
    end(m.to, .24, .04, 6);
    final c = _curve;
    final gap = math.sqrt(math.pow(c[6] - c[0], 2) + math.pow(c[7] - c[1], 2));
    final wide = math.max(.2, unit(gap / (1.5 * e.radius)));
    final reach = 1.06 * ease(a / 1.1), near = math.exp(-math.pow(a / 5.2, 4));
    final base = mix(.3, .62, math.exp(-a / 9)) * held,
        extra = near * .55 * held;
    final pulse = (a * .5) % 1.35 - .15;
    final ca = m.from.color, cb = m.to.color;
    var x = 0.0, y = 0.0, z = 0.0, light = 0.0, r = 0.0, g = 0.0, b = 0.0;
    void at(double q, double turn, double off) {
      final q2 = q * q, q3 = q2 * q;
      final w0 = 2 * q3 - 3 * q2 + 1, w1 = q3 - 2 * q2 + q;
      final w2 = 3 * q2 - 2 * q3, w3 = q3 - q2;
      final spread = (2 * q - 1).abs();
      final gather = (.012 + .068 * spread * math.sqrt(spread)) * off * e.thick;
      final t = turn + q * 5 - e.drift * .9, co = math.cos(t), si = math.sin(t);
      x = c[0] * w0 + c[3] * w1 + c[6] * w2 + c[9] * w3 + co * .25 * gather;
      y = c[1] * w0 + c[4] * w1 + c[7] * w2 + c[10] * w3 + si * gather;
      z = c[2] * w0 + c[5] * w1 + c[8] * w2 + c[11] * w3 + co * .6 * gather;
      final run = bell((q - pulse) / .17);
      final join = ease((q - .1) / .8), white = .45 * run * extra;
      r = mix(mix(ca[0], cb[0], join), 1, white);
      g = mix(mix(ca[1], cb[1], join), 1, white);
      b = mix(mix(ca[2], cb[2], join), 1, white);
      light =
          ramp(reach + .01, reach - .05, q) *
          (base +
              extra * (.25 + 1.6 * run) +
              1.4 *
                  held *
                  bell((q - reach) / .05) *
                  (1 - ease((reach - .8) / .2))) *
          (.06 + .94 * ease(q / .16) * ease((1 - q) / .16)) *
          (.3 + .7 * ramp(-1.5, .6, z * 1.62 / e.radius)) *
          wide *
          _glow;
    }

    if (_dust) {
      final count = _count ~/ 7, first = m.id % 6 * 5000;
      final fair = math.pow(count / 15000, -.8) * (e.tight ? .6 : 1) * .8;
      for (var k = first; k < first + count; k++) {
        at(_along[k], _chance[k] * tau, _deep[k].abs() * .62);
        _grain(
          x,
          y,
          z,
          r,
          g,
          b,
          light * _glint[k] * 1.15 * fair,
          _size[k] * 1.5,
        );
      }
      return;
    }
    const points = 37, parts = 4;
    final first = _chunksUsed;
    for (var p = 0; p < parts; p++) {
      at((p + .5) / parts, 0, 0);
      _chunk(z);
    }
    for (var t = 0; t < 5; t++) {
      for (var n = 0; n < points; n++) {
        at(n / (points - 1), t / 5 * tau, 1);
        final k = OrbitEngine.camera / (OrbitEngine.camera - z) * _px;
        final far = 1 + .9 * ramp(.1, -1.7, z * 1.62 / e.radius);
        _lx[n] = _w2 + x * k;
        _ly[n] = _h2 - y * k;
        _lw[n] = _hair * far;
        _lc[n] = _shade(r, g, b, light * _thin / far);
      }
      final v = _ribbon(points);
      if (v < 0) return;
      for (var p = 0; p < parts; p++) {
        _chunks[first + p].strips
          ..add((v + p * 27, 9, 3, 1))
          ..add((v + p * 27 + 1, 9, 3, 1));
      }
    }
  }

  // ---- the maker's mark ----
  final List<double> _spot = [0, 0, 0, 0];

  /// Where a point of the mark is at progress [p]. [lag] spreads the points
  /// out on their way down the strand.
  void _markAt(OrbitFigure f, double x, double y, double p, double lag) {
    final e = _e, go = ease((p - .56 - .2 * lag) / .24);
    if (f.isComet) {
      e.cometAt(f, _tailLength * .14 * lag, e.cometHead(f));
    } else {
      e.strandAt(f, .1 + 1.5 * lag);
    }
    final size = e.tight ? .74 : 1.3;
    final mid = f.isComet ? f.side * e.cometX : f.head;
    final high = f.isComet ? e.cometBirth - .64 : OrbitEngine.top - .74;
    _spot[0] = mix(mid + x * size, e.x, go);
    _spot[1] = mix(high + y * size, e.y, go);
    _spot[2] = mix(0, e.z, go);
    _spot[3] = (1 - .55 * go) * (1 - ease((p - .84) / .16)) * f.focus;
  }

  void _markLines(OrbitFigure f, double p) {
    const points = markPoints + 1;
    final pen = ease(p / .42) * 1.06, chunk = _chunk(3);
    for (final line in f.agent.maker.outline) {
      for (var n = 0; n < points; n++) {
        final u = n / (points - 1), i = n % markPoints;
        _markAt(f, line[i * 2], line[i * 2 + 1], p, (2 * u - 1).abs());
        final k = OrbitEngine.camera / (OrbitEngine.camera - _spot[2]) * _px;
        final drawn =
            ramp(pen + .001, pen - .02, u) *
            (.5 + (pen < 1.03 ? 1.3 * bell((u - pen) / .03) : 0));
        _lx[n] = _w2 + _spot[0] * k;
        _ly[n] = _h2 - _spot[1] * k;
        _lw[n] = _hair;
        _lc[n] = _shade(
          mix(f.color[0], 1, .06),
          mix(f.color[1], 1, .06),
          mix(f.color[2], 1, .06),
          _spot[3] * drawn,
        );
      }
      final at = _ribbon(points);
      if (at < 0) return;
      chunk.strips
        ..add((at, points - 1, 3, 1))
        ..add((at + 1, points - 1, 3, 1));
    }
    _halo(
      _spot[0],
      OrbitEngine.top - .74,
      0,
      2.4,
      f.color,
      .05 * ease(p / .3) * (1 - ease((p - .6) / .3)),
    );
  }

  void _markDust(OrbitFigure f, double p) {
    final area = f.agent.maker.area, lines = f.agent.maker.outline;
    const count = 2600;
    final fair = math.pow(count / 8000, -.8) * 1.5;
    for (var k = 0; k < count; k++) {
      final q = k + f.slot * 2600, edge = _chance[q] < .42, h = _along[q];
      double x, y;
      if (edge) {
        final line = lines[(q * 7) % lines.length],
            i = (h * markPoints).toInt();
        x = line[i * 2];
        y = line[i * 2 + 1];
      } else {
        final i = (h * (area.length ~/ 2)).toInt();
        x = area[i * 2];
        y = area[i * 2 + 1];
      }
      final lag = _chance[q + 9000];
      // The grains arrive from around, each a little later than the last.
      final come = ease((p - .12 * lag) / .26),
          a = (1 - come) * (1.2 + lag * 2);
      final co = math.cos(a), si = math.sin(a);
      final wide = 1 + (1 - come) * (.9 + lag * 1.6);
      _markAt(
        f,
        (x * co - y * si) * wide + _deep[q] * .005,
        (x * si + y * co) * wide + _side[q] * .006,
        p,
        lag,
      );
      _grain(
        _spot[0],
        _spot[1],
        _spot[2],
        mix(f.color[0], 1, .06),
        mix(f.color[1], 1, .06),
        mix(f.color[2], 1, .06),
        _spot[3] *
            come *
            come *
            1.25 *
            (edge ? 1.3 : .55) *
            (.1 + math.pow(_chance[q + 5000], 2.4)) *
            fair,
        _size[q] * 1.5,
      );
    }
  }

  // ---- programs on this computer ----
  static const int _starGrains = 1100;

  void _star(OrbitStarFigure s) {
    final e = _e, t = e.time - s.inAt;
    final there = ease(t / 1.6) * (1 - ease((e.time - s.outAt) / 1.8));
    if (there <= .002) return;
    for (final MapEntry(:key, :value) in s.links.entries) {
      final f = e.find(key);
      if (f != null) _link(s, f, value);
    }
    final mark = s.star.mark, intro = s.intro(e.time);
    final work = math.max(s.work, intro);
    final form = s.work >= intro ? s.star.form : OrbitStarForm.think;
    // It breathes at rest; at work its own movement takes over.
    final breath = mix(s.breath(e.time), .62, ease(work));
    final light = there * mix(.62, 1, e.wake) * mix(.34, 1.4, breath);
    _dust
        ? _starDust(s, form, mark, work, light, breath)
        : _starLines(s, form, mark, work, light, breath);
    final wide = mix(.4, .66, breath);
    _halo(
      s.x,
      s.y,
      0,
      mix(wide, 1.7, work),
      s.color,
      (.1 + .03 * work) * light,
    );
  }

  /// 0..1 and back: how far a picture has come out of the noise.
  double _developed(OrbitStarFigure s) {
    final p = (_e.time - s.busyAt) / 6.4 % 1;
    return ease(p / .5) * (1 - ease((p - .84) / .16));
  }

  double get _starSize => _e.tight ? .62 : .92;

  void _starDust(
    OrbitStarFigure s,
    OrbitStarForm form,
    OrbitMark? mark,
    double work,
    double light,
    double breath,
  ) {
    final t = _e.time, size = _starSize, c = s.color;
    final come = form == OrbitStarForm.develop ? _developed(s) : 1.0;
    final area = mark?.area, lines = mark?.outline;
    // At rest a few grains make the star. The others are only there for work.
    final count = work < .01 ? 220 : _starGrains;
    final fair = math.pow(_starGrains / 8000, -.8) * 1.1;
    for (var k = 0; k < count; k++) {
      final q = k + s.slot * _starGrains + 9000, lag = _chance[q + 5000];
      final rest = k < 220;
      final go = ease(work * 1.35 - .35 * lag);
      if (!rest && go <= 0) continue;
      var x = 0.0, y = 0.0, much = 1.0;
      if (go > 0) {
        final edge = _chance[q] < .5, h = _along[q];
        if (mark != null && form != OrbitStarForm.speak) {
          final from = edge ? lines![(q * 7) % lines.length] : area!;
          final i = (h * (from.length ~/ 2)).toInt();
          x = from[i * 2];
          y = from[i * 2 + 1];
          much = edge ? 1.25 : .5;
          if (form == OrbitStarForm.think) {
            much *= .5 + 1.1 * bell(((t * .42 + y + .5) % 1.6 - .8) / .22);
          }
        } else {
          final (lx, ly, lit) = orbitStarLine(form, h, t);
          x = lx + _side[q] * .012;
          y = ly + _deep[q] * .014;
          much = lit;
        }
        if (form == OrbitStarForm.develop) {
          // Every grain finds its place at its own moment.
          final found = ease(come * 1.5 - .5 * lag), away = 1 - found;
          final a = t * .5 * (lag - .5) + q;
          x = x * found + away * (_side[q] * .2 + .1 * math.cos(a));
          y = y * found + away * (_deep[q] * .17 + .1 * math.sin(a));
          much *= .45 + .55 * found;
        }
      }
      // A loose, slightly uneven grain of light.
      final sway = .006 * math.sin(t * 1.1 + q);
      final loose = mix(.72, 1.3, breath);
      final rx = _side[q] * .05 * loose + sway, ry = _deep[q] * .03 * loose;
      _grain(
        s.x + mix(rx, x * size, go),
        s.y + mix(ry, y * size, go),
        0,
        mix(c[0], 1, .08),
        mix(c[1], 1, .08),
        mix(c[2], 1, .08),
        light *
            (rest ? mix(1.5, much, go) : much * go) *
            (.1 + math.pow(_chance[q + 2000], 2.4)) *
            fair,
        _size[q] * 1.5,
      );
    }
  }

  void _starLines(
    OrbitStarFigure s,
    OrbitStarForm form,
    OrbitMark? mark,
    double work,
    double light,
    double breath,
  ) {
    const points = markPoints + 1;
    final t = _e.time, size = _starSize, chunk = _chunk(3);
    final r = mix(s.color[0], 1, .08),
        g = mix(s.color[1], 1, .08),
        b = mix(s.color[2], 1, .08);
    void line(int count, (double, double, double) Function(double u) at) {
      for (var n = 0; n < count; n++) {
        final (x, y, lit) = at(n / (count - 1));
        _lx[n] = _w2 + (s.x + x) * _px;
        _ly[n] = _h2 - (s.y + y) * _px;
        _lw[n] = _hair;
        _lc[n] = _shade(r, g, b, lit * light * _thin);
      }
      final v = _ribbon(count);
      if (v < 0) return;
      chunk.strips
        ..add((v, count - 1, 3, 1))
        ..add((v + 1, count - 1, 3, 1));
    }

    // At rest: two fine rays crossing, which grow and shrink with the breath.
    final calm = 1 - ease(work * 1.6);
    if (calm > .01) {
      final long = mix(.085, .175, breath);
      for (final up in const [true, false]) {
        line(13, (u) {
          final d = (2 * u - 1) * long * (up ? 1 : .68);
          final lit = calm * 1.15 * math.pow(1 - (2 * u - 1).abs(), 1.7);
          return up ? (0, d, lit) : (d, 0, lit);
        });
      }
    }
    final go = ease(work);
    if (go < .01) return;
    final come = form == OrbitStarForm.develop ? _developed(s) : 1.0;
    final away = (1 - come) * .2, grown = size * mix(.3, 1, go);
    // Loose, slowly waving loops. They stay closed and never get tangled.
    (double, double) stray(double u, int of) {
      final a = u * tau, k = of * 1.7 + s.slot;
      return (
        away * (math.sin(2 * a + t * .8 + k) + .5 * math.sin(3 * a - t * .6)),
        away * (math.cos(2 * a - t * .7 + k) + .5 * math.cos(3 * a + t * .9)),
      );
    }

    if (mark != null && form != OrbitStarForm.speak) {
      for (final (of, outline) in mark.outline.indexed) {
        line(points, (u) {
          final i = (u * markPoints).round() % markPoints;
          final (dx, dy) = stray(u, of);
          final run = form == OrbitStarForm.think
              ? .42 + .8 * bell(((t * .3 - u) % 1 - .5) / .13)
              : .16 + .59 * come;
          return (
            (outline[i * 2] * mix(.55, 1, come) + dx) * grown,
            (outline[i * 2 + 1] * mix(.55, 1, come) + dy) * grown,
            go * run,
          );
        });
      }
      return;
    }
    // A voice is three lines that swing a little apart.
    final many = form == OrbitStarForm.speak ? 3 : 1;
    for (var of = 0; of < many; of++) {
      line(points, (u) {
        final (x, y, lit) = orbitStarLine(form, u, t - of * .16);
        final (dx, dy) = form == OrbitStarForm.develop
            ? stray(u, of)
            : (0.0, 0.0);
        return (
          (x + dx) * grown,
          (y * (1 - .22 * of) + dy) * grown,
          go * lit * (.85 - .25 * of),
        );
      });
    }
  }

  /// The line from the ball of an agent to what it uses.
  void _link(OrbitStarFigure s, OrbitFigure f, OrbitLink link) {
    final e = _e, a = e.time - link.from;
    final held =
        (1 - ease((e.time - link.until) / 1.2)) *
        f.focus *
        (f.leaving ? 1 - unit((e.time - f.outAt) / 1) : 1);
    if (held <= .01) return;
    if (f.isComet) {
      e.cometAt(f, 0, e.cometHead(f));
    } else {
      e.strandAt(f, f.ball);
    }
    final x0 = e.x, y0 = e.y, z0 = e.z, reach = 1.04 * ease(a / 1.2);
    // It leaves sideways and comes to the star from above.
    final cx = mix(x0, s.x, .78), cy = mix(y0, s.y, .12);
    final ca = f.color, cb = s.color;
    // What is asked runs out to the star, and what it gives comes back.
    final beat = a * .42 % 2,
        pulse = beat < 1 ? beat * 1.3 - .15 : 2.45 - beat * 1.3;
    var x = 0.0, y = 0.0, z = 0.0, r = 0.0, g = 0.0, b = 0.0, light = 0.0;
    void at(double q) {
      final p = 1 - q, w0 = p * p, w1 = 2 * p * q, w2 = q * q;
      x = x0 * w0 + cx * w1 + s.x * w2;
      y = y0 * w0 + cy * w1 + s.y * w2;
      z = z0 * w0;
      final run = bell((q - pulse) / .1);
      r = mix(ca[0], cb[0], q) * (1 - .3 * run) + .3 * run;
      g = mix(ca[1], cb[1], q) * (1 - .3 * run) + .3 * run;
      b = mix(ca[2], cb[2], q) * (1 - .3 * run) + .3 * run;
      light =
          held *
          ramp(reach + .01, reach - .05, q) *
          (.2 + .75 * run) *
          ease(q / .06) *
          // It ends before it touches the star.
          ramp(.28, .8, math.sqrt(math.pow(x - s.x, 2) + math.pow(y - s.y, 2)));
    }

    if (_dust) {
      const count = 900;
      for (var k = 0; k < count; k++) {
        final n = k + s.slot * count + 21000;
        at(_along[n]);
        _grain(
          x + _side[n] * .014,
          y + _deep[n] * .012,
          z,
          r,
          g,
          b,
          light * (.12 + math.pow(_chance[n], 2.2)) * 4.2,
          _size[n] * 1.4,
        );
      }
      return;
    }
    const points = 61;
    final chunk = _chunk(.5);
    for (var n = 0; n < points; n++) {
      at(n / (points - 1));
      final k = OrbitEngine.camera / (OrbitEngine.camera - z) * _px;
      _lx[n] = _w2 + x * k;
      _ly[n] = _h2 - y * k;
      _lw[n] = _hair;
      _lc[n] = _shade(r, g, b, light * _thin);
    }
    final v = _ribbon(points);
    if (v < 0) return;
    chunk.strips
      ..add((v, points - 1, 3, 1))
      ..add((v + 1, points - 1, 3, 1));
  }

  // ---- all lines at once, from the back to the front ----
  void _drawLines(ui.Canvas canvas) {
    final order = _chunks.sublist(0, _chunksUsed)
      ..sort((a, b) => a.z.compareTo(b.z));
    var n = 0;
    for (final chunk in order) {
      for (final (first, count, across, side) in chunk.strips) {
        if (n + count * 9 > _index.length) {
          _index = Uint16List(_index.length * 2)..setAll(0, _index);
        }
        if (across == 0) {
          // A disc: a fan around its middle and a soft rim.
          for (var s = 0; s < count; s++) {
            final a = first + 1 + s * 2, b = first + 1 + (s + 1) % count * 2;
            for (final v in [first, a, b, a, a + 1, b, b, a + 1, b + 1]) {
              _index[n++] = v;
            }
          }
          continue;
        }
        for (var s = 0; s < count; s++) {
          final a = first + s * across, b = a + across;
          if (_rgba[a] >>> 24 == 0 &&
              _rgba[b] >>> 24 == 0 &&
              _rgba[a + side] >>> 24 == 0 &&
              _rgba[b + side] >>> 24 == 0) {
            continue;
          }
          _index[n++] = a;
          _index[n++] = a + side;
          _index[n++] = b;
          _index[n++] = b;
          _index[n++] = a + side;
          _index[n++] = b + side;
        }
      }
    }
    if (n == 0) return;
    final mesh = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(_xy, 0, _points * 2),
      colors: Int32List.sublistView(_rgba, 0, _points),
      indices: Uint16List.sublistView(_index, 0, n),
    );
    canvas.drawVertices(mesh, ui.BlendMode.dst, _over);
    mesh.dispose();
  }
}

/// A short piece of the picture with one distance from the viewer.
class _Chunk {
  double z = 0;

  /// First point, number of steps, points per step, and the neighbour across.
  final List<(int, int, int, int)> strips = [];
}
