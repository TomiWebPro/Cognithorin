import 'dart:async';
import 'dart:convert';

import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/qr_scanner_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mobile_scanner/src/mobile_scanner_view_attributes.dart'
    show MobileScannerViewAttributes;
import 'package:mobile_scanner/src/objects/start_options.dart' show StartOptions;

/// The onboarding QR paths (camera result handling) had zero coverage. These
/// tests simulate the QrScannerScreen route returning a scan result by popping
/// that route *before it builds* — so no camera/platform channel is involved —
/// and assert the resulting connect behavior through a hand fake.
class _FakeBackend extends BackendConnectionService {
  bool connectResult = true;
  String? tokenToReturn = 'qr-token';
  String? loginTokenToReturn = 'login-jwt';

  final List<(String, String?, String?)> tries = [];
  final List<String> savedUrls = [];
  final List<(String, String)> savedCredentials = [];
  final List<String?> setTokens = [];

  String? _token;

  @override
  Future<String?> autoDetect() async => null; // hermetic: no port probes

  @override
  Future<bool> tryConnect(
    String url, {
    String? username,
    String? password,
  }) async {
    tries.add((url, username, password));
    if (connectResult) _token = tokenToReturn;
    return connectResult;
  }

  @override
  Future<String?> login(String username, String password) async =>
      loginTokenToReturn;

  @override
  BackendInfo? get backendInfo => BackendInfo(
        message: 'Cognithor',
        status: 'ok',
        version: '1.0',
        timestamp: 'now',
      );

  @override
  String? get token => _token;

  @override
  String? get error => connectResult ? null : 'connect failed';

  @override
  void setToken(String? value) {
    setTokens.add(value);
    _token = value;
  }

  @override
  Future<void> saveUrl(String url) async => savedUrls.add(url);

  @override
  Future<void> saveCredentials(String username, String password) async =>
      savedCredentials.add((username, password));
}

/// Minimal in-memory platform so the real [QrScannerScreen] route can be built
/// during widget tests without touching a camera or method channel.
class _FakeScannerPlatform extends MobileScannerPlatform {
  final StreamController<BarcodeCapture?> _barcodes =
      StreamController<BarcodeCapture?>.broadcast();
  final StreamController<TorchState> _torch =
      StreamController<TorchState>.broadcast();
  final StreamController<double> _zoom = StreamController<double>.broadcast();

  @override
  Stream<BarcodeCapture?> get barcodesStream => _barcodes.stream;

  @override
  Stream<TorchState> get torchStateStream => _torch.stream;

  @override
  Stream<double> get zoomScaleStateStream => _zoom.stream;

  @override
  Widget buildCameraView() => const SizedBox();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async =>
      MobileScannerViewAttributes(
        currentTorchMode: TorchState.off,
        numberOfCameras: 1,
        size: const Size(200, 200),
      );

  @override
  Future<void> stop() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> toggleTorch() async {}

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
  late _FakeBackend backend;
  late ApiClient apiClient;
  late int connectedCalls;

  setUp(() {
    backend = _FakeBackend();
    apiClient = ApiClient();
    connectedCalls = 0;
  });

  Future<void> pumpConnect(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectContent(
            backendService: backend,
            apiClient: apiClient,
            onConnected: () => connectedCalls++,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// Taps "Scan with Camera", then pops the pushed QrScannerScreen route with
  /// [result] before the route builds — no camera plugin is ever touched.
  Future<void> simulateScan(WidgetTester tester, String? result) async {
    await tester.tap(find.widgetWithText(TextButton, 'Scan with Camera'));
    final navigator = Navigator.of(tester.element(find.byType(ConnectContent)));
    navigator.pop(result);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  String passkey({
    required String host,
    required int port,
    required String username,
    required String password,
  }) =>
      base64.encode(utf8.encode(jsonEncode({
            'host': host,
            'port': port,
            'username': username,
            'password': password,
          })));

  testWidgets('a scanned URL detects the backend, then login completes it',
      (tester) async {
    await pumpConnect(tester);

    await simulateScan(tester, 'http://192.168.5.7:9001');

    // A URL QR carries only an address: it connects to detect the backend but
    // (with no credentials) stops at the "Backend Found" card. The user must
    // still log in before onboarding completes.
    const url = 'http://192.168.5.7:9001';
    expect(backend.tries, [(url, null, null)]);
    expect(find.text('Backend Found'), findsOneWidget);
    expect(backend.savedUrls, isEmpty);
    expect(backend.savedCredentials, isEmpty);
    expect(connectedCalls, 0);

    final password = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == 'Password',
    );
    await tester.enterText(password, 'pw');
    await tester.tap(find.widgetWithText(FilledButton, 'Login'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(backend.savedUrls, [url]);
    expect(backend.savedCredentials, [('admin', 'pw')]);
    expect(backend.setTokens, ['login-jwt']);
    expect(apiClient.token, 'login-jwt');
    expect(connectedCalls, 1);
  });

  testWidgets('a scanned https URL is probed over http and drives the found '
      'card', (tester) async {
    await pumpConnect(tester);

    await simulateScan(tester, 'https://10.0.0.5:8443');

    // _processQrText accepts an https:// QR, but _buildUrl always emits http://.
    // The probe and the "Backend Found" card therefore both carry the
    // downgraded URL; the scanned https string is never used as-is.
    expect(backend.tries, [('http://10.0.0.5:8443', null, null)]);
    expect(find.text('Backend Found'), findsOneWidget);
    expect(find.text('http://10.0.0.5:8443'), findsOneWidget);
    expect(find.text('https://10.0.0.5:8443'), findsNothing);
    expect(connectedCalls, 0);
  });

  testWidgets('a scanned passkey connects with its embedded credentials',
      (tester) async {
    await pumpConnect(tester);

    await simulateScan(
      tester,
      passkey(
        host: '10.0.0.2',
        port: 4464,
        username: 'scanner',
        password: 'pw',
      ),
    );

    expect(backend.tries, [
      ('http://10.0.0.2:4464', 'scanner', 'pw'),
    ]);
    expect(backend.savedUrls, ['http://10.0.0.2:4464']);
    expect(backend.savedCredentials, [('scanner', 'pw')]);
    expect(connectedCalls, 1);
    expect(find.text('Passkey loaded'), findsOneWidget);
  });

  testWidgets('an unrecognised scan shows an error and never connects',
      (tester) async {
    await pumpConnect(tester);

    await simulateScan(tester, 'not a url or passkey');

    expect(
      find.text('Scanned QR does not contain a valid URL or passkey'),
      findsOneWidget,
    );
    expect(backend.tries, isEmpty);
    expect(backend.savedUrls, isEmpty);
    expect(connectedCalls, 0);
  });

  testWidgets('a valid scan after an invalid one clears the error banner',
      (tester) async {
    await pumpConnect(tester);

    await simulateScan(tester, 'not a url or passkey');
    expect(
      find.text('Scanned QR does not contain a valid URL or passkey'),
      findsOneWidget,
    );

    // A second, valid scan must reset `_error` and drive the normal connect
    // contract. No test previously sequenced two scans, so the banner's
    // disappearance after recovery was never observed.
    await simulateScan(tester, 'http://192.168.5.7:9001');

    expect(
      find.text('Scanned QR does not contain a valid URL or passkey'),
      findsNothing,
    );
    expect(find.text('Backend Found'), findsOneWidget);
    expect(backend.tries, [
      ('http://192.168.5.7:9001', null, null),
    ]);
    expect(connectedCalls, 0);
  });

  testWidgets('cancelling the scanner does nothing', (tester) async {
    await pumpConnect(tester);

    await simulateScan(tester, null);

    expect(backend.tries, isEmpty);
    expect(backend.savedUrls, isEmpty);
    expect(connectedCalls, 0);
    expect(find.text('Manual Entry'), findsOneWidget);
  });

  testWidgets('a malformed http QR payload throws and leaves no connection '
      'side effects', (tester) async {
    await pumpConnect(tester);

    // The FormatException escapes the async scan callback after the pop, so it
    // is not available via takeException(); capture it in a nested zone the
    // same way apps_tab_load_failure_test.dart captures its escaping error.
    final captured = <Object>[];
    await runZonedGuarded(
      () async {
        await tester.tap(find.widgetWithText(TextButton, 'Scan with Camera'));
        final navigator =
            Navigator.of(tester.element(find.byType(ConnectContent)));
        navigator.pop('http://[');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      },
      (error, _) => captured.add(error),
    );

    // Tripwire: _processQrText only checks the http(s) prefix before calling
    // Uri.parse, with no try/catch. A string that starts with http:// but is
    // not a valid URI crashes onboarding instead of showing the invalid-QR
    // error. Filed in UX-REVIEW.md; once guarded, expect the error text here.
    expect(captured, [isA<FormatException>()]);
    expect(backend.tries, isEmpty);
    expect(backend.savedUrls, isEmpty);
    expect(connectedCalls, 0);
    expect(find.text('Manual Entry'), findsOneWidget);
  });

  testWidgets('Scan with Camera opens the real scanner route and a detected '
      'URL flows back into the connect probe', (tester) async {
    final originalPlatform = MobileScannerPlatform.instance;
    final platform = _FakeScannerPlatform();
    MobileScannerPlatform.instance = platform;
    addTearDown(() {
      MobileScannerPlatform.instance = originalPlatform;
      platform.close();
    });

    await pumpConnect(tester);

    await tester.tap(find.widgetWithText(TextButton, 'Scan with Camera'));
    await tester.pumpAndSettle();

    // The button must push QrScannerScreen itself, not a stand-in route.
    expect(find.byType(QrScannerScreen), findsOneWidget);
    expect(find.text('Scan QR Code'), findsOneWidget);

    // Popping the built scanner with a URL drives the same connect contract
    // the route-pop simulations in the other tests assert.
    Navigator.of(tester.element(find.byType(QrScannerScreen)))
        .pop('http://192.168.7.7:9002');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(backend.tries, [('http://192.168.7.7:9002', null, null)]);
    expect(find.text('Backend Found'), findsOneWidget);
    expect(connectedCalls, 0);
  });
}
