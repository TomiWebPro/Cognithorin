import 'dart:typed_data';

/// Web stub: there is no file path on web, so path-based decoding is
/// unsupported and returns null; callers (connect screen file-QR) surface the
/// existing "could not decode" banner.
Future<String?> decodeQrFromFile(String filePath) async => null;

/// Bytes entry point kept for API parity; always unavailable on web.
String? decodeQrFromBytes(Uint8List bytes) => null;
