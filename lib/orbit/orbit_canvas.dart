import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'orbit_engine.dart';

/// A picture that is put together point by point on the CPU.
///
/// The particles are far too many to hand each of them to the graphics card as
/// a sprite, above all where that card is only emulated. Adding a few pixels
/// per particle here and handing over one finished picture costs a fraction of
/// that, and looks the same everywhere.
class OrbitCanvas {
  int width = 0, height = 0;

  /// Pixels of this picture for one pixel of the layout.
  double scale = 1;

  Uint32List _words = Uint32List(0);

  /// The light of the fine dots, three parts for each pixel. It is added up as
  /// light and only then turned into screen colours, so that many dots in one
  /// place still look like dots and not like a white line.
  Int32List _light = Int32List(0);

  /// What a light of 1 is in [_light], and the brightest that is told apart.
  static const double unitLight = 4096;
  static const int _brightest = 9 * 4096 - 1;
  static final Uint8List _tone = () {
    final tone = Uint8List(_brightest + 1);
    for (var k = 0; k <= _brightest; k++) {
      tone[k] = screenByte(k / unitLight);
    }
    return tone;
  }();

  /// How bright a light is on the screen, 0 to 255.
  static int screenByte(double x) {
    final c = x * (2.51 * x + .03) / (x * (2.43 * x + .59) + .14);
    return (math.pow(unit(c), 1 / 2.2) * 255).round();
  }

  // Everything soft is kept in a picture of a quarter of the size.
  static const int _coarse = 4;
  int _wide = 0, _high = 0;
  Float32List _haze = Float32List(0);
  Int32List _line = Int32List(0);

  /// The shaft of light: two pictures to fade between, and the next one in the
  /// making.
  List<Float32List> _rooms = const [];
  int _row = 0;
  double _drift = 0, _wake = 1;
  double _fade = 0;

  ui.Image? _ready;
  bool _waiting = false, _closed = false;

  /// The last finished picture.
  ui.Image? get image => _ready;

  /// False while the picture before is still on its way.
  bool get free => !_waiting;

  void dispose() {
    _closed = true;
    clear();
  }

  void clear() {
    _ready?.dispose();
    _ready = null;
  }

  // ---- the falloff of a soft dot, over the square of the distance ----
  static const int _steps = 64;
  static final Int32List _fall = Int32List.fromList([
    for (var k = 0; k < _steps; k++)
      (256 * math.max(0, math.exp(-(k + .5) / _steps * 2.6) - .0743) / .9257)
          .round(),
  ]);

  /// Tiny differences in brightness, so that dark steps do not show as bands,
  /// in parts of 256.
  static final Int32List _noise = () {
    final random = math.Random(3);
    return Int32List.fromList([
      for (var k = 0; k < 4096; k++) (random.nextDouble() * 2.4 * 256).toInt(),
    ]);
  }();

  void begin(ui.Size size, double scale, double drift, double wake) {
    this.scale = scale;
    final w = math.max(8, (size.width * scale).round());
    final h = math.max(8, (size.height * scale).round());
    final fresh = w != width || h != height;
    if (fresh) {
      width = w;
      height = h;
      _words = Uint32List(w * h);
      _light = Int32List(w * h * 3);
      _wide = w ~/ _coarse + 2;
      _high = h ~/ _coarse + 2;
      _haze = Float32List(_wide * _high * 3);
      _line = Int32List(_wide * 3);
      _rooms = [for (var i = 0; i < 3; i++) Float32List(_wide * _high)];
    }
    _light.fillRange(0, _light.length, 0);
    _advance(drift, wake, fresh);
    // The room is grey: the same light in all three parts of a colour.
    final a = _rooms[0], b = _rooms[1], m = _fade, haze = _haze;
    for (var k = 0, o = 0; k < a.length; k++, o += 3) {
      haze[o] = haze[o + 1] = haze[o + 2] = a[k] + (b[k] - a[k]) * m;
    }
  }

  /// A large soft light, around something bright. Its colour is given in
  /// bytes.
  void glow(double x, double y, double across, int r, int g, int b) {
    final reach = across * scale / 2 / _coarse;
    final cx = x * scale / _coarse, cy = y * scale / _coarse;
    final x0 = math.max(0, (cx - reach).ceil());
    final x1 = math.min(_wide - 1, (cx + reach).floor());
    final y0 = math.max(0, (cy - reach).ceil());
    final y1 = math.min(_high - 1, (cy + reach).floor());
    final k = _steps / (reach * reach), haze = _haze, fall = _fall;
    for (var v = y0; v <= y1; v++) {
      final dy = v - cy, rest = dy * dy;
      var o = (v * _wide + x0) * 3;
      for (var u = x0; u <= x1; u++, o += 3) {
        final dx = u - cx, at = ((dx * dx + rest) * k).toInt();
        if (at >= _steps) continue;
        final w = fall[at] / 256;
        haze[o] += r * w;
        haze[o + 1] += g * w;
        haze[o + 2] += b * w;
      }
    }
  }

  /// Puts everything soft and the fine dots together.
  void _merge() {
    final words = _words, haze = _haze, noise = _noise, w = width;
    final line = _line, parts = _wide * 3;
    final light = _light, tone = _tone;
    var seed = 7, p = 0;
    for (var y = 0; y < height; y++) {
      final v = (y + .5) / _coarse, top = v.toInt(), down = v - top;
      final a = top * parts, b = top + 1 < _high ? a + parts : a;
      // In parts of 256, and with room for the noise at both ends.
      for (var k = 0; k < parts; k++) {
        final soft = (haze[a + k] * (1 - down) + haze[b + k] * down - .7) * 256;
        line[k] = soft <= 0 ? 0 : (soft >= 64500 ? 64500 : soft.toInt());
      }
      // A different start in each row, or the noise would show as a pattern.
      seed = (seed * 1103 + 12345) & 4095;
      var n = seed;
      var r = line[0], g = line[1], c = line[2];
      final end = (y + 1) * w;
      for (var o = y * w, k = 3; o < end; k += 3) {
        final r1 = line[k], g1 = line[k + 1], c1 = line[k + 2];
        final dr = (r1 - r) >> 2, dg = (g1 - g) >> 2, dc = (c1 - c) >> 2;
        final stop = o + _coarse < end ? o + _coarse : end;
        for (; o < stop; o++) {
          final grain = noise[n];
          n = (n + 1) & 4095;
          final red = light[p], green = light[p + 1], blue = light[p + 2];
          p += 3;
          if (red | green | blue == 0) {
            words[o] =
                0xFF000000 |
                ((c + grain) & 0xFF00) << 8 |
                ((g + grain) & 0xFF00) |
                (r + grain) >> 8;
          } else {
            final x = tone[red < _brightest ? red : _brightest];
            final y = tone[green < _brightest ? green : _brightest];
            final z = tone[blue < _brightest ? blue : _brightest];
            words[o] =
                0xFF000000 |
                z + ((c + grain) * (255 - z) >> 16) << 16 |
                y + ((g + grain) * (255 - y) >> 16) << 8 |
                x + ((r + grain) * (255 - x) >> 16);
          }
          r += dr;
          g += dg;
          c += dc;
        }
        r = r1;
        g = g1;
        c = c1;
      }
    }
  }

  /// A fine dot, added to what is there. Its light is given in parts of
  /// [unitLight].
  void dot(double x, double y, double across, int r, int g, int b) {
    final reach = math.max(.72, across * scale / 2);
    final cx = x * scale - .5, cy = y * scale - .5;
    if (cx < -reach || cy < -reach) return;
    final w = width;
    var x0 = (cx - reach + 1).toInt(), y0 = (cy - reach + 1).toInt();
    var x1 = (cx + reach).toInt(), y1 = (cy + reach).toInt();
    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x1 >= w) x1 = w - 1;
    if (y1 >= height) y1 = height - 1;
    final k = _steps / (reach * reach), fall = _fall, light = _light;
    for (var v = y0; v <= y1; v++) {
      final dy = v - cy, rest = dy * dy;
      var o = (v * w + x0) * 3;
      for (var u = x0; u <= x1; u++, o += 3) {
        final dx = u - cx, at = ((dx * dx + rest) * k).toInt();
        if (at >= _steps) continue;
        final much = fall[at];
        light[o] += (r * much) >> 8;
        light[o + 1] += (g * much) >> 8;
        light[o + 2] += (b * much) >> 8;
      }
    }
  }

  /// Hands the picture over. It can be drawn from the next frame on.
  void finish() {
    _merge();
    _waiting = true;
    ui.decodeImageFromPixels(
      _words.buffer.asUint8List(),
      width,
      height,
      ui.PixelFormat.rgba8888,
      (image) {
        _waiting = false;
        if (_closed) return image.dispose();
        _ready?.dispose();
        _ready = image;
      },
    );
  }

  // ---- the shaft of light ----

  /// Works on the next picture of the room, a few rows at a time.
  void _advance(double drift, double wake, bool fresh) {
    if (fresh) {
      for (final (i, ahead) in [(0, 0.0), (1, 1.5)]) {
        _drift = drift + ahead;
        _wake = wake;
        for (var y = 0; y < _high; y++) {
          _shine(_rooms[i], y);
        }
      }
      _row = 0;
      _fade = 0;
      _drift = drift + 3;
      return;
    }
    final rows = (_high / 45).ceil();
    for (var k = 0; k < rows && _row < _high; k++) {
      _shine(_rooms[2], _row++);
    }
    _fade = math.min(1, _row / _high);
    if (_row < _high) return;
    _rooms = [_rooms[1], _rooms[2], _rooms[0]];
    _row = 0;
    _fade = 0;
    _drift = drift + 3;
    _wake = wake;
  }

  static double _hash(double x, double y) {
    final v = math.sin(x * 127.1 + y * 311.7) * 43758.5;
    return v - v.floorToDouble();
  }

  static double _cloud(double x, double y) {
    final i = x.floorToDouble(), j = y.floorToDouble();
    var u = x - i, v = y - j;
    u = u * u * (3 - 2 * u);
    v = v * v * (3 - 2 * v);
    return mix(
      mix(_hash(i, j), _hash(i + 1, j), u),
      mix(_hash(i, j + 1), _hash(i + 1, j + 1), u),
      v,
    );
  }

  /// One row of the room; the same light as in `shaders/orbit_light.frag`.
  void _shine(Float32List out, int row) {
    final wide = width / height, t = _drift, glow = mix(.45, 1, _wake);
    final fromX = wide * .86, fromY = 1.35;
    var dx = wide * .5 - fromX, dy = .34 - fromY;
    final l = math.sqrt(dx * dx + dy * dy);
    dx /= l;
    dy /= l;
    final v = 1 - row * _coarse / height;
    for (var x = 0; x < _wide; x++) {
      final u = x * _coarse / width;
      final rx = u * wide - fromX, ry = v - fromY;
      final along = rx * dx + ry * dy, across = -rx * dy + ry * dx;
      final w = (.035 + along * .105) * (wide * 1.05).clamp(.4, 1);
      final off = across.abs() / w;
      var c = 0.0;
      if (off < 2.6) {
        final haze =
            .55 * _cloud(along * 2.2 - t * .05, across * 5 + t * .03) +
            .3 * _cloud(along * 5 - t * .08, across * 11) +
            .15 * _cloud(along * 11, across * 23 - t * .06);
        c =
            .062 *
            math.exp(-math.pow(off, 2.2) - along * 1.55) *
            (.45 + 1.1 * haze) *
            (.8 + .2 * _cloud(across / w * 5, t * .04)) *
            glow;
      }
      final mx = u - .45, my = v - .5, ox = u - .5;
      c += .0018 * math.exp(-(mx * mx + my * my) * 5);
      c *= 1 - .9 * (ox * ox + my * my);
      c = c * (2.51 * c + .03) / (c * (2.43 * c + .59) + .14);
      out[row * _wide + x] = 255 * math.pow(unit(c), 1 / 2.2).toDouble();
    }
  }
}
