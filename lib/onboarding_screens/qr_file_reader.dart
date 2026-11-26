/// Web-safe default for the onboarding QR file reader.
///
/// A browser never exposes a filesystem path for a picked file: `file_picker`
/// supplies the bytes directly on web, and `connect_screen` feeds those to
/// `decodeQrFromBytes`. The path-based `decodeQrFromFile` helper therefore only
/// fails closed here. The native implementation is selected by the conditional
/// import in `services/qr_scanner.dart` when `dart:io` is available.
Future<List<int>?> readQrFileBytes(String filePath) async => null;
