/// Hermetic coverage for the camera QR scanner screen. The onboarding flow's
/// *consumer* of a scan result is already covered by `connect_screen_qr_test.dart`,
/// but the scanner screen itself had effectively zero coverage: its detection
/// handling, dedup guard, torch / flip controls and camera-error fallback were
/// never exercised.
///
/// A fake [MobileScannerPlatform] is swapped in for the duration of each test,
/// so no camera, method channel or event channel is ever touched. Detections
/// are simulated by invoking the real `MobileScanner.onDetect` callback that
/// the screen wires to its `_onDetect` handler.
library;

import 'dart:async';

import 'package:cognithor_frontend/reuseable_widgets/qr_scanner_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mobile_scanner/src/mobile_scanner_view_attributes.dart'
    show MobileScannerViewAttributes;
import 'package:mobile_scanner/src/objects/start_options.dart' show StartOptions;

/// In-memory platform implementation. `start` reports a configurable camera
/// count (driving the flip button) and can be made to fail with a
/// [MobileScannerException] (driving the error builder).
class FakeScannerPlatform extends MobileScannerPlatform {
  int numberOfCameras = 1;
  Object? startError;

  int startCalls = 0;
  int stopCalls = 0;
  int toggleTorchCalls = 0;

  final StreamController<BarcodeCapture?> _barcodes =
      StreamController<BarcodeCapture?>.broadcast();
  final StreamController<TorchState> _torch =
      StreamController<TorchState>.broadcast();
  final StreamController<double> _zoom =
      StreamController<double>.broadcast();

  @override
  Stream<BarcodeCapture?> get barcodesStream => _barcodes.stream;

  @override
  Stream<TorchState> get torchStateStream => _torch.stream;

  @override
  Stream<double> get zoomScaleStateStream => _zoom.stream;

  @override
  Widget buildCameraView() => const SizedBox();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    startCalls++;
    if (startError != null) throw startError!;
    return MobileScannerViewAttributes(
      currentTorchMode: TorchState.off,
      numberOfCameras: numberOfCameras,
      size: const Size(200, 200),
    );
  }

  @override
  Future<void> stop() async => stopCalls++;

  @override
  Future<void> pause() async {}

  @override
  Future<void> toggleTorch() async => toggleTorchCalls++;

  @override
  Future<void> resetZoomScale() async {}

  @override
  Future<void> setZoomScale(double zoomScale) async {}

  @override
  Future<void> updateScanWindow(Rect? window) async {}

  @override
  Future<void> dispose() async {}

  void close() {
    _barcodes.close();
    _torch.close();
    _zoom.close();
  }
}

void main() {
  late MobileScannerPlatform originalPlatform;
  late FakeScannerPlatform platform;
  late GlobalKey<NavigatorState> navigatorKey;
  Future<String?>? scanResult;

  setUp(() {
    originalPlatform = MobileScannerPlatform.instance;
    platform = FakeScannerPlatform();
    MobileScannerPlatform.instance = platform;
    navigatorKey = GlobalKey<NavigatorState>();
    scanResult = null;
  });

  tearDown(() {
    MobileScannerPlatform.instance = originalPlatform;
    platform.close();
  });

  /// Pushes the scanner over a sentinel home route. The pushed future is stored
  /// in [scanResult] so the popped value can be asserted, and a double pop is
  /// observable because the sentinel home would disappear too.
  Future<void> pushScanner(WidgetTester tester, {int cameras = 1}) async {
    platform.numberOfCameras = cameras;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Center(child: _Sentinel())),
      ),
    );
    scanResult = navigatorKey.currentState!.push<String>(
      MaterialPageRoute(builder: (_) => const QrScannerScreen()),
    );
    // Let the page transition finish so taps hit on-screen widgets.
    await tester.pumpAndSettle();
  }

  /// Invokes the screen's real detection handler with [capture].
  void detect(WidgetTester tester, BarcodeCapture capture) {
    tester
        .widget<MobileScanner>(find.byType(MobileScanner))
        .onDetect!(capture);
  }

  BarcodeCapture captureWith(String? value) => BarcodeCapture(
        barcodes: [Barcode(rawValue: value)],
      );

  group('screen shell', () {
    testWidgets('shows the title, torch button and single-camera layout',
        (tester) async {
      await pushScanner(tester);

      expect(find.byType(QrScannerScreen), findsOneWidget);
      expect(find.text('Scan QR Code'), findsOneWidget);
      // The torch control mirrors TorchState: initially off, so the glyph is
      // flash_off with the next-action label.
      expect(find.byIcon(Icons.flash_off), findsOneWidget);
      expect(find.byTooltip('Turn torch on'), findsOneWidget);
      expect(find.byIcon(Icons.flip_camera_ios), findsNothing);
      expect(platform.startCalls, 1);
    });

    testWidgets('shows the flip button only when multiple cameras exist',
        (tester) async {
      await pushScanner(tester, cameras: 2);

      expect(find.byIcon(Icons.flip_camera_ios), findsOneWidget);
    });
  });

  group('detection handling', () {
    testWidgets('pops the scanner with the scanned raw value', (tester) async {
      await pushScanner(tester);

      detect(tester, captureWith('http://192.168.1.10:4464'));
      await tester.pumpAndSettle();

      expect(await scanResult, 'http://192.168.1.10:4464');
      expect(find.byType(QrScannerScreen), findsNothing);
      expect(find.byKey(const Key('sentinel')), findsOneWidget);
    });

    testWidgets('ignores an empty capture and a blank value', (tester) async {
      await pushScanner(tester);

      detect(tester, const BarcodeCapture(barcodes: <Barcode>[]));
      detect(tester, captureWith(''));
      await tester.pump();

      expect(find.byType(QrScannerScreen), findsOneWidget);
      expect(platform.stopCalls, 0);
    });

    testWidgets('ignores a barcode without a raw value', (tester) async {
      await pushScanner(tester);

      detect(tester, captureWith(null));
      await tester.pump();

      expect(find.byType(QrScannerScreen), findsOneWidget);
      expect(platform.stopCalls, 0);
    });

    testWidgets('dedups repeated detections before the route settles',
        (tester) async {
      await pushScanner(tester);

      // Two detections arrive in the same frame; the _done guard must ensure
      // only one pop (so the sentinel route underneath survives).
      detect(tester, captureWith('first'));
      detect(tester, captureWith('second'));
      await tester.pumpAndSettle();

      expect(await scanResult, 'first');
      expect(find.byType(QrScannerScreen), findsNothing);
      expect(find.byKey(const Key('sentinel')), findsOneWidget);
    });
  });

  group('controls and error path', () {
    testWidgets('the torch button calls toggleTorch', (tester) async {
      await pushScanner(tester);

      await tester.tap(find.byIcon(Icons.flash_off));
      await tester.pumpAndSettle();

      expect(platform.toggleTorchCalls, 1);
    });

    testWidgets('the flip button restarts the camera on the other lens',
        (tester) async {
      await pushScanner(tester, cameras: 2);

      await tester.tap(find.byIcon(Icons.flip_camera_ios));
      await tester.pumpAndSettle();

      expect(platform.stopCalls, 1);
      expect(platform.startCalls, 2);
    });

    testWidgets('a camera error shows the fallback with a working Go Back',
        (tester) async {
      platform.startError = MobileScannerException(
        errorCode: MobileScannerErrorCode.genericError,
        errorDetails: const MobileScannerErrorDetails(message: 'denied'),
      );
      await pushScanner(tester);

      expect(find.textContaining('Camera error:'), findsOneWidget);
      expect(find.byIcon(Icons.error_outline), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Go Back'));
      await tester.pumpAndSettle();

      expect(await scanResult, isNull);
      expect(find.byType(QrScannerScreen), findsNothing);
      expect(find.byKey(const Key('sentinel')), findsOneWidget);
    });
  });
}

/// Sentinel home route. A double pop would remove this too, which the tests
/// detect via its key.
class _Sentinel extends StatelessWidget {
  const _Sentinel();

  @override
  Widget build(BuildContext context) => const SizedBox(key: Key('sentinel'));
}
