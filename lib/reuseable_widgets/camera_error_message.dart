import 'package:mobile_scanner/mobile_scanner.dart';

import '../l10n/l10n.dart';

/// Human-readable, actionable wording for camera scanner failures.
///
/// `MobileScannerException.toString()` renders as
/// `MobileScannerException(permissionDenied, …)`, and the scanner error state
/// used to show that raw string verbatim. Technical exception text is
/// meaningless to a user, leaks implementation detail, and — worst of all for
/// a permission failure — gives no clue how to recover. A user who denies
/// camera access sees `MobileScannerException(permissionDenied)` and cannot
/// tell that enabling the permission in device settings would fix it.
///
/// Mapping every [MobileScannerErrorCode] to a short, actionable message keeps
/// the app's error feedback consistent with its other themed feedback widgets
/// and dark-mode-correct, and means the single live-region label on the error
/// state tells the user *what* happened and *what to do next*.
///
/// This formatter is intentionally exhaustive over the enum so a future error
/// code cannot silently reintroduce a raw string: adding a code makes the
/// `switch` non-exhaustive and fails analysis until it is worded here.
String friendlyCameraError(
  MobileScannerException error,
) => switch (error.errorCode) {
  MobileScannerErrorCode.permissionDenied => tr(
    'Camera access was denied. Enable camera permission in your device settings to scan QR codes.',
  ),
  MobileScannerErrorCode.unsupported => tr(
    'This device cannot scan QR codes. No camera is available.',
  ),
  MobileScannerErrorCode.controllerAlreadyInitialized => tr(
    'The camera is already in use. Please try again in a moment.',
  ),
  MobileScannerErrorCode.controllerDisposed => tr(
    'The camera became unavailable. Please try again.',
  ),
  MobileScannerErrorCode.controllerUninitialized => tr(
    'The camera is not ready yet. Please try again.',
  ),
  MobileScannerErrorCode.genericError => tr(
    'The camera could not be started. Please try again.',
  ),
};

/// Actionable wording for a platform where the camera-scanner plugin has **no
/// implementation at all** (Windows/Linux for `mobile_scanner` 6.x, which
/// registers plugins only for Android, iOS, macOS and web).
///
/// There is no [MobileScannerException] to map in that case — the controller's
/// `start()` throws a `MissingPluginException` that the plugin never surfaces
/// through its errorBuilder — so the scanner screen uses this message directly
/// instead of leaving a blank camera view. It points at the working
/// alternatives so the user is not stranded with only an unlabelled Back.
String get cameraUnavailableMessage => tr(
  'Camera scanning is not available on this device. Enter the connection details manually or load a QR code from a file instead.',
);
