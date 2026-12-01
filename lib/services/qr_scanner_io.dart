import 'dart:io';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

/// Decode a QR code from an image file on IO platforms.
Future<String?> decodeQrFromFile(String filePath) async {
  try {
    final bytes = await File(filePath).readAsBytes();
    return decodeQrFromBytes(bytes);
  } catch (_) {
    return null;
  }
}

/// Decode a QR code from raw image bytes.
///
/// Shared entry point also used by the web fallback, where `FilePicker`
/// yields bytes instead of a path.
String? decodeQrFromBytes(Uint8List bytes) {
  try {
    final image = img.decodeImage(bytes);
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
