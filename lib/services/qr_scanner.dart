import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

// A path is a native-only concept. On Flutter web `dart:io` does not exist, and
// the file picker hands over bytes instead, so the path reader is a conditional
// import: the no-op default compiles on web, the real `File` reader on native.
import '../onboarding_screens/qr_file_reader.dart'
    if (dart.library.io) '../onboarding_screens/qr_file_reader_io.dart';

/// Decode a QR code from raw image bytes.
///
/// This is the web-safe core of QR onboarding: it uses only pure-Dart packages
/// (`image`, `zxing2`) and never imports `dart:io`, so the same decoder runs on
/// Flutter web — where a picked file arrives as [bytes], not a path — and on
/// native. Any failure (empty/corrupt bytes, a valid image with no QR) resolves
/// to `null` so the caller can show one consistent error message.
String? decodeQrFromBytes(List<int> bytes) {
  try {
    final image = img.decodeImage(
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
    );
    if (image == null) return null;

    final source = RGBLuminanceSource(
      image.width,
      image.height,
      image
          .convert(numChannels: 4)
          .getBytes(order: img.ChannelOrder.abgr)
          .buffer
          .asInt32List(),
    );
    final bitmap = BinaryBitmap(GlobalHistogramBinarizer(source));

    final reader = QRCodeReader();
    final result = reader.decode(bitmap);
    return result.text;
  } catch (_) {
    return null;
  }
}

/// Path-based convenience wrapper for native callers and the existing unit
/// suite. The actual decoding lives in [decodeQrFromBytes]; reading a path is
/// delegated to a native-only helper so this library stays web-compilable.
Future<String?> decodeQrFromFile(String filePath) async {
  final bytes = await readQrFileBytes(filePath);
  if (bytes == null) return null;
  return decodeQrFromBytes(bytes);
}
