import 'dart:io';

import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

/// Encodes [text] into a real QR-code PNG (with a quiet zone and 6px modules).
///
/// The QR scanner's real contract is decode-only, so tests that need a
/// scannable image build one here rather than depending on a checked-in binary
/// fixture. Both the encoder and decoder come from `zxing2`, which the app
/// already depends on, keeping the helper hermetic and offline.
List<int> makeQrPngBytes(String text) {
  final matrix = Encoder.encode(text, ErrorCorrectionLevel.m).matrix!;
  const scale = 6;
  const quiet = 4;
  final size = (matrix.width + 2 * quiet) * scale;
  final image = img.Image(width: size, height: size);

  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final mx = x ~/ scale - quiet;
      final my = y ~/ scale - quiet;
      final dark = mx >= 0 &&
          my >= 0 &&
          mx < matrix.width &&
          my < matrix.height &&
          matrix.get(mx, my) == 1;
      image.setPixelRgba(
        x,
        y,
        dark ? 0 : 255,
        dark ? 0 : 255,
        dark ? 0 : 255,
        255,
      );
    }
  }
  return img.encodePng(image);
}

/// Writes a scannable QR PNG for [text] into [dir] and returns the file.
Future<File> writeQrPng(Directory dir, String name, String text) =>
    File('${dir.path}/$name').writeAsBytes(makeQrPngBytes(text));
