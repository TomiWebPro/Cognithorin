import 'dart:io';

/// Native implementation of the onboarding QR file reader.
///
/// Kept out of `services/qr_scanner.dart` so that library stays free of
/// `dart:io` and can be compiled for Flutter web.
Future<List<int>?> readQrFileBytes(String filePath) async {
  try {
    return await File(filePath).readAsBytes();
  } catch (_) {
    return null;
  }
}
