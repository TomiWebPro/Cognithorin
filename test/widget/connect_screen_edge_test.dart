import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Locks onboarding connect/login edge paths that had no coverage: the
/// "Load QR from File" picker contract and cancellation, host-only URL building
/// when the port is blank, blank-host no-ops, and the empty-username login
/// guard. All platform and network boundaries are faked; nothing is decoded
/// from a real file here (see test/unit/qr_scanner_test.dart for the decode
/// happy path, which runs as a fast pure unit test).
class FakeBackendService extends BackendConnectionService {
  String? autoDetectUrl;
  String? errorOverride;
  String? tokenOverride;

  int tryConnectCalls = 0;
  int loginCalls = 0;
  int connectedCalls = 0;

  String? lastTryUrl;
  String? lastTryUsername;

  final List<String> savedUrls = [];
  final List<(String, String)> savedCredentials = [];
  final List<String?> setTokens = [];

  BackendInfo? get _info => BackendInfo(
        message: 'Cognithor',
        status: 'ok',
        version: '1.2.3',
        timestamp: '2026-01-01T00:00:00Z',
      );

  @override
  Future<String?> autoDetect() async {
    if (autoDetectUrl != null) {
      backendInfoOverride ??= _info;
      tokenOverride ??= 'detected-token';
    }
    return autoDetectUrl;
  }

  @override
  Future<bool> tryConnect(String url, {String? username, String? password}) async {
    tryConnectCalls++;
    lastTryUrl = url;
    lastTryUsername = username;
    backendInfoOverride ??= _info;
    tokenOverride ??= 'connected-token';
    errorOverride = null;
    return true;
  }

  @override
  Future<String?> login(String username, String password) async {
    loginCalls++;
    return 'jwt-123';
  }

  @override
  Future<void> saveUrl(String url) async => savedUrls.add(url);

  @override
  Future<void> saveCredentials(String username, String password) async =>
      savedCredentials.add((username, password));

  @override
  void setToken(String? token) {
    setTokens.add(token);
    tokenOverride = token;
  }

  BackendInfo? backendInfoOverride;

  @override
  BackendInfo? get backendInfo => backendInfoOverride;

  @override
  String? get token => tokenOverride;

  @override
  String? get error => errorOverride;
}

const MethodChannel _pickerChannel =
    MethodChannel('miguelruivo.flutter.plugins.filepicker');

void main() {
  late FakeBackendService backend;
  late ApiClient apiClient;

  setUp(() {
    backend = FakeBackendService();
    apiClient = ApiClient();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pickerChannel, null);
  });

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.labelText == label,
      );

  Future<void> pumpConnect(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectContent(
            backendService: backend,
            apiClient: apiClient,
            onConnected: () => backend.connectedCalls++,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  group('Load QR from File', () {
    testWidgets('requests image files and a cancelled pick is a no-op',
        (tester) async {
      MethodCall? pickCall;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_pickerChannel, (call) async {
        pickCall = call;
        return null; // user cancelled
      });

      await pumpConnect(tester);

      final finder = find.widgetWithText(TextButton, 'Load QR from File');
      await tester.ensureVisible(finder);
      await tester.pump();
      await tester.tap(finder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(pickCall, isNotNull);
      final call = pickCall!;
      expect(call.method, 'custom');
      expect(call.arguments, isA<Map<dynamic, dynamic>>());
      final args = call.arguments as Map;
      expect(args['allowedExtensions'], ['png', 'jpg', 'jpeg']);
      expect(args['allowMultipleSelection'], false);

      expect(find.text('Manual Entry'), findsOneWidget);
      expect(find.text('Could not decode QR code from file'), findsNothing);
      expect(backend.tryConnectCalls, 0);
      expect(backend.connectedCalls, 0);
    });
  });

  group('manual entry validation', () {
    testWidgets('a blank host makes no connection attempt', (tester) async {
      await pumpConnect(tester);

      await tester.enterText(fieldByLabel('IP / Host'), '   ');
      await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
      await tester.pump();

      expect(backend.tryConnectCalls, 0);
      expect(backend.connectedCalls, 0);
      expect(backend.savedUrls, isEmpty);
    });

    testWidgets('an empty port builds a host-only URL', (tester) async {
      await pumpConnect(tester);

      await tester.enterText(fieldByLabel('IP / Host'), 'backend.local');
      await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(backend.tryConnectCalls, 1);
      expect(backend.lastTryUrl, 'http://backend.local');
    });
  });

  group('Login', () {
    testWidgets('an empty username blocks login before any backend call',
        (tester) async {
      backend.autoDetectUrl = 'http://localhost:4464';

      await pumpConnect(tester);
      expect(find.text('Backend Found'), findsOneWidget);

      await tester.enterText(fieldByLabel('Username'), '');
      await tester.enterText(fieldByLabel('Password'), 'pw');
      await tester.tap(find.widgetWithText(FilledButton, 'Login'));
      await tester.pump();

      // The connected card does not render _error (UX-REVIEW.md), so assert
      // the observable state rather than the missing message.
      expect(backend.loginCalls, 0);
      expect(backend.setTokens, isEmpty);
      expect(backend.savedCredentials, isEmpty);
      expect(apiClient.token, isNull);
      expect(backend.connectedCalls, 0);
      expect(find.widgetWithText(FilledButton, 'Login'), findsOneWidget);
    });
  });
}
