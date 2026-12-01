/// Web-safe QR decoder dispatcher (Issue #358).
///
/// The decoder needs `dart:io` file access off-web, which prevents `flutter
/// build web` from compiling. This dispatcher re-exports a platform
/// implementation via conditional import so web builds compile; on web the
/// caller falls back to bytes-based decoding.
library;

export 'qr_scanner_stub.dart' if (dart.library.io) 'qr_scanner_io.dart';
