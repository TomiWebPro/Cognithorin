import 'dart:math' as math;
import 'dart:typed_data';

/// How many points a closed line of a mark has.
const int markPoints = 160;

/// A drawing made of closed lines.
class OrbitMark {
  OrbitMark(this.outline);

  /// Reads lines written as text, two letters per number.
  factory OrbitMark.of(List<String> data) {
    const letters =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    return OrbitMark([
      for (final line in data)
        Float32List.fromList([
          for (var k = 0; k < line.length; k += 2)
            (letters.indexOf(line[k]) * 64 + letters.indexOf(line[k + 1])) /
                    4095 -
                .5,
        ]),
    ]);
  }

  /// For whoever has none: a core and two orbits crossing around it.
  factory OrbitMark.orbits() {
    Float32List loop(double long, double short, double tilt) {
      final c = math.cos(tilt), s = math.sin(tilt);
      return Float32List.fromList([
        for (var k = 0; k < markPoints; k++)
          for (final up in const [false, true])
            () {
              final a = k / markPoints * 2 * math.pi;
              final x = long * math.cos(a), y = short * math.sin(a);
              return up ? x * s + y * c : x * c - y * s;
            }(),
      ]);
    }

    return OrbitMark([
      loop(.1, .1, 0),
      for (final tilt in const [.62, -.62]) ...[
        loop(.49, .2, tilt),
        loop(.455, .165, tilt),
      ],
    ]);
  }

  /// Closed lines, each [markPoints] points as x, y in -0.5..0.5 with y upwards.
  final List<Float32List> outline;

  /// Points spread evenly over the area, as x, y pairs.
  late final Float32List area = _area();

  Float32List _area() {
    const rows = 72;
    final points = <double>[];
    for (var row = 0; row < rows; row++) {
      final y = (row + .5) / rows - .5, cuts = <double>[];
      for (final line in outline) {
        for (var k = 0; k < markPoints; k++) {
          final n = (k + 1) % markPoints;
          final y0 = line[k * 2 + 1], y1 = line[n * 2 + 1];
          if ((y0 > y) == (y1 > y)) continue;
          final x0 = line[k * 2], x1 = line[n * 2];
          cuts.add(x0 + (y - y0) / (y1 - y0) * (x1 - x0));
        }
      }
      cuts.sort();
      for (var i = 0; i + 1 < cuts.length; i += 2) {
        for (var x = cuts[i] + .5 / rows; x < cuts[i + 1]; x += 1 / rows) {
          points
            ..add(x)
            ..add(y);
        }
      }
    }
    return Float32List.fromList(points);
  }
}
