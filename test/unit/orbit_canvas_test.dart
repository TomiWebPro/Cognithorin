import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import 'package:cognithor_frontend/orbit/orbit_canvas.dart';
import 'package:cognithor_frontend/orbit/orbit_engine.dart';
import 'package:cognithor_frontend/orbit/orbit_choices.dart';
import 'package:cognithor_frontend/orbit/orbit_model.dart';
import 'package:cognithor_frontend/orbit/orbit_painter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ByteData> finished(OrbitCanvas canvas) async {
    canvas
      ..dot(30.5, 60.5, 2, 800, 400, 0)
      ..dot(50.5, 40.5, 2, 800, 400, 0)
      ..dot(50.5, 40.5, 2, 800, 400, 0)
      // Outside, or only partly inside.
      ..dot(-9, 40, 3, 9999, 9999, 9999)
      ..dot(50, 999, 3, 9999, 9999, 9999)
      ..dot(99.8, 79.8, 4, 99999999, 9, 9)
      ..finish();
    expect(canvas.free, isFalse);
    while (!canvas.free) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    return (await canvas.image!.toByteData(format: ImageByteFormat.rawRgba))!;
  }

  testWidgets('dots add up, and nothing is drawn outside', (tester) async {
    await tester.runAsync(() async {
      final canvas = OrbitCanvas()..begin(const Size(100, 80), 1, 0, 1);
      canvas.glow(20, 40, 30, 0, 90, 0);
      final bytes = await finished(canvas);
      int at(int x, int y, int part) =>
          bytes.getUint8((y * 100 + x) * 4 + part);
      // Two dots at one place are brighter than one, and never run over.
      final single = at(30, 60, 0);
      expect(single, inInclusiveRange(60, 200));
      expect(at(50, 40, 0), inInclusiveRange(single + 20, 255));
      expect(at(50, 40, 1), lessThan(at(50, 40, 0)));
      expect(at(99, 79, 0), 255);
      expect(at(50, 40, 3), 255);
      // The glow is soft: strongest in the middle, gone further out.
      expect(at(20, 40, 1) - at(20, 40, 0), greaterThan(60));
      expect(at(28, 40, 1) - at(28, 40, 0), inInclusiveRange(10, 60));
      expect(at(40, 40, 1) - at(40, 40, 0), 0);
      expect(at(5, 75, 0), lessThan(20));
      canvas.dispose();
      expect(canvas.image, isNull);
    });
  });

  testWidgets('another size starts a new picture', (tester) async {
    await tester.runAsync(() async {
      final canvas = OrbitCanvas()..begin(const Size(100, 80), 1, 0, 1);
      await finished(canvas);
      canvas.begin(const Size(64, 48), 1.5, 9, .5);
      await finished(canvas);
      expect((canvas.image!.width, canvas.image!.height), (96, 72));
      // The light changes slowly while time goes by.
      for (var i = 0; i < 120; i++) {
        canvas.begin(const Size(64, 48), 1.5, 9 + i / 30, 1);
      }
      await finished(canvas);
      canvas.dispose();
    });
  });

  testWidgets('particles are shown in both ways at the same places', (
    tester,
  ) async {
    await tester.runAsync(() async {
      const size = Size(516, 620);
      final engine = OrbitEngine()..layout(size);
      engine.cast([
        for (final (i, m) in ['a/claude-opus-5-6', 'b/gpt-6-astra'].indexed)
          OrbitAgent(id: 'a$i', name: 'A$i', modelRef: 'x::$m'),
      ], const []);
      for (var t = 0.0; t < 9; t += 1 / 30) {
        engine.step(1 / 30);
      }
      final brush = OrbitBrush();
      Future<List<double>> rows() async {
        final recorder = PictureRecorder();
        brush.paint(Canvas(recorder), size, engine, OrbitStyle.particles);
        final image = recorder.endRecording().toImageSync(516, 620);
        final data = (await image.toByteData())!;
        image.dispose();
        // Where the light is in each of six bands from top to bottom.
        return [
          for (var band = 0; band < 6; band++)
            () {
              var sum = 0.0, all = 0.0;
              for (var y = 90 + band * 80; y < 170 + band * 80; y++) {
                for (var x = 0; x < 516; x++) {
                  final v = data.getUint8((y * 516 + x) * 4);
                  if (v < 60) continue;
                  sum += v * x;
                  all += v;
                }
              }
              return sum / all;
            }(),
        ];
      }

      // The first picture is not ready at once, so sprites are drawn.
      final sprites = await rows();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final points = await rows();
      for (var band = 0; band < 6; band++) {
        expect(points[band], closeTo(sprites[band], 12), reason: '$band');
      }
      brush.dispose();
    });
  });
}
