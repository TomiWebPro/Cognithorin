import 'dart:async';
import 'dart:convert';

import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Hermetic backend fake whose async calls stay pending until the test settles
/// them, so the transient connect/login UI states can be observed. No HTTP,
/// secure storage, shared preferences or platform channel is touched.
class GatedBackendService extends BackendConnectionService {
  final List<Completer<String?>> autoDetectGates = [];
  final List<Completer<bool>> tryConnectGates = [];
  final List<Completer<String?>> loginGates = [];

  int tryConnectCalls = 0;
  int loginCalls = 0;

  String? lastTryUrl;
  String? lastTryUsername;
  String? lastTryPassword;
  String? lastLoginUsername;
  String? lastLoginPassword;

  final List<String> savedUrls = [];
  final List<(String, String)> savedCredentials = [];
  final List<String?> setTokens = [];

  BackendInfo? backendInfoOverride;
  String? errorOverride;
  String? tokenOverride;

  BackendInfo get info => BackendInfo(
        message: 'Cognithor',
        status: 'ok',
        version: '1.2.3',
        timestamp: '2026-01-01T00:00:00Z',
      );

  @override
  Future<String?> autoDetect() {
    final gate = Completer<String?>();
    autoDetectGates.add(gate);
    return gate.future;
  }

  // The merged init path awaits loadCredentials (secure storage) before its
  // first probe; stub it so pumps are not gated on a platform channel.
  @override
  Future<(String?, String?)> loadCredentials() async => (null, null);

  @override
  Future<bool> tryConnect(
    String url, {
    String? username,
    String? password,
  }) {
    tryConnectCalls++;
    lastTryUrl = url;
    lastTryUsername = username;
    lastTryPassword = password;
    final gate = Completer<bool>();
    tryConnectGates.add(gate);
    return gate.future;
  }

  @override
  Future<String?> login(String username, String password) {
    loginCalls++;
    lastLoginUsername = username;
    lastLoginPassword = password;
    final gate = Completer<String?>();
    loginGates.add(gate);
    return gate.future;
  }

  @override
  Future<void> saveUrl(String url) async {
    savedUrls.add(url);
  }

  @override
  Future<void> saveCredentials(String username, String password) async {
    savedCredentials.add((username, password));
  }

  @override
  void setToken(String? token) {
    setTokens.add(token);
    tokenOverride = token;
  }

  @override
  BackendInfo? get backendInfo => backendInfoOverride;

  @override
  String? get token => tokenOverride;

  @override
  String? get error => errorOverride;
}

void main() {
  late GatedBackendService backend;
  late ApiClient apiClient;
  late int connectedCalls;

  setUp(() {
    backend = GatedBackendService();
    apiClient = ApiClient();
    connectedCalls = 0;
  });

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == label,
      );

  Future<void> pumpConnect(
    WidgetTester tester, {
    String? initialUrl,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectContent(
            backendService: backend,
            apiClient: apiClient,
            onConnected: () => connectedCalls++,
            initialUrl: initialUrl,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> tapApplyPasskey(WidgetTester tester) async {
    final finder = find.widgetWithText(OutlinedButton, 'Apply Passkey');
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
  }

  String makePasskey({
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

  group('auto-detect transient state', () {
    testWidgets('shows the spinner and scanning label until the probe settles',
        (tester) async {
      await pumpConnect(tester);

      // initState kicked off one gated probe and nothing has settled yet.
      expect(backend.autoDetectGates, hasLength(1));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Scanning common ports...'), findsOneWidget);
      expect(find.text('Manual Entry'), findsNothing);
      expect(find.text('Backend Found'), findsNothing);
      expect(connectedCalls, 0);

      backend.backendInfoOverride = backend.info;
      backend.tokenOverride = 'detected-token';
      backend.autoDetectGates.single.complete('http://localhost:4464');
      await tester.pump();

      // The detected URL is verified with one deterministic probe before the
      // card shows, so the spinner stays up through the verification.
      expect(backend.tryConnectGates, hasLength(1));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Connecting...'), findsOneWidget);
      expect(find.text('Backend Found'), findsNothing);

      backend.tryConnectGates.single.complete(true);
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Connecting...'), findsNothing);
      expect(find.text('Backend Found'), findsOneWidget);
      expect(find.text('http://localhost:4464'), findsOneWidget);
    });

    testWidgets('Retry Auto-Detect re-enters the scanning state',
        (tester) async {
      backend.backendInfoOverride = backend.info;
      backend.tokenOverride = 'detected-token';
      await pumpConnect(tester);
      backend.autoDetectGates.single.complete('http://localhost:4464');
      await tester.pump();
      backend.tryConnectGates.single.complete(true);
      await tester.pump();
      expect(find.text('Backend Found'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Choose Different'));
      await tester.pump();
      expect(find.text('Manual Entry'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Retry Auto-Detect'));
      await tester.pump();

      expect(backend.autoDetectGates, hasLength(2));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Scanning common ports...'), findsOneWidget);
      expect(find.text('Manual Entry'), findsNothing);

      // A failed retry settles back to manual entry with the no-backend hint.
      backend.autoDetectGates.last.complete(null);
      await tester.pump();
      expect(find.text('Scanning common ports...'), findsNothing);
      expect(find.textContaining('No backend found on common ports'),
          findsOneWidget);
      expect(find.text('Manual Entry'), findsOneWidget);
    });
  });

  group('Test Connection transient state', () {
    testWidgets('shows Connecting... until tryConnect settles',
        (tester) async {
      await pumpConnect(tester, initialUrl: 'http://192.168.1.10:4464');

      // The mount's own saved-URL probe is still gated; refuse it so the
      // manual form (with the Test Connection button) comes up.
      expect(backend.tryConnectGates, hasLength(1));
      backend.tryConnectGates.first.complete(false);
      await tester.pump();
      expect(find.text('Manual Entry'), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
      await tester.pump();

      // The manual probe keeps the form mounted and drives the button's own
      // busy state instead of the full-form spinner.
      expect(backend.tryConnectCalls, 2);
      expect(backend.lastTryUrl, 'http://192.168.1.10:4464');
      expect(find.text('Testing...'), findsOneWidget);
      expect(find.text('Manual Entry'), findsOneWidget);
      expect(find.text('Backend Found'), findsNothing);

      backend.backendInfoOverride = backend.info;
      backend.tokenOverride = 'connected-token';
      backend.tryConnectGates.last.complete(true);
      await tester.pump();

      expect(find.text('Testing...'), findsNothing);
      expect(find.text('Backend Found'), findsOneWidget);
      // No credentials were entered, so a successful probe does not onboard.
      expect(connectedCalls, 0);
    });

    testWidgets('a failure with no backend error shows the Connection failed '
        'fallback', (tester) async {
      await pumpConnect(tester, initialUrl: 'http://192.168.1.10:4464');

      backend.tryConnectGates.first.complete(false);
      await tester.pump();
      expect(find.text('Manual Entry'), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
      await tester.pump();
      // Reachability-only probe: the button spins in place on the kept form.
      expect(find.text('Testing...'), findsOneWidget);
      expect(find.text('Manual Entry'), findsOneWidget);

      // The fake's error getter stays null: the widget must supply its own
      // fallback message rather than the specific-error branch.
      backend.errorOverride = null;
      backend.tryConnectGates.last.complete(false);
      await tester.pump();

      expect(find.text('Connection failed'), findsOneWidget);
      expect(find.text('Testing...'), findsNothing);
      expect(find.text('Manual Entry'), findsOneWidget);
      expect(connectedCalls, 0);
      expect(backend.savedUrls, isEmpty);
    });
  });

  group('Login transient state', () {
    testWidgets('disables the button and shows Logging in... until login '
        'settles', (tester) async {
      backend.backendInfoOverride = backend.info;
      backend.tokenOverride = 'detected-token';
      await pumpConnect(tester);
      backend.autoDetectGates.single.complete('http://localhost:4464');
      await tester.pump();
      // The verification probe must settle before the card (with Login) shows.
      backend.tryConnectGates.single.complete(true);
      await tester.pump();
      expect(find.text('Backend Found'), findsOneWidget);

      // Login re-probes with the entered credentials via tryConnect.
      await tester.enterText(fieldByLabel('Username'), 'admin');
      await tester.enterText(fieldByLabel('Password'), 'secret');
      await tester.tap(find.widgetWithText(FilledButton, 'Login'));
      await tester.pump();

      expect(backend.tryConnectCalls, 2);
      expect(backend.lastTryUsername, 'admin');
      expect(backend.lastTryPassword, 'secret');
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Logging in...'),
      );
      expect(button.onPressed, isNull);
      expect(find.widgetWithText(FilledButton, 'Login'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Logging in...'), findsOneWidget);
      expect(connectedCalls, 0);

      backend.tryConnectGates.last.complete(true);
      await tester.pump();
      await tester.pump();

      // The hand-off installs the live session token on the shared client.
      expect(backend.setTokens, isEmpty);
      expect(backend.savedCredentials, [('admin', 'secret')]);
      expect(backend.savedUrls, ['http://localhost:4464']);
      expect(apiClient.token, 'detected-token');
      expect(connectedCalls, 1);
    });
  });

  group('passkey input edges', () {
    testWidgets('empty/whitespace apply is a no-op and a padded passkey is '
        'trimmed', (tester) async {
      await pumpConnect(tester, initialUrl: 'http://unreachable.invalid:1');
      // The mount's own probe is still gated; refuse it so the manual form
      // (with the passkey controls) comes up.
      backend.tryConnectGates.single.complete(false);
      await tester.pump();
      await tester.tap(find.widgetWithText(TextButton, 'Paste Passkey'));
      await tester.pump();

      // Empty apply reports inline beside the field and probes nothing.
      await tapApplyPasskey(tester);
      await tester.pump();
      expect(backend.tryConnectGates, hasLength(1));
      expect(find.text('Enter a passkey to apply.'), findsOneWidget);
      expect(find.text('Invalid passkey format'), findsNothing);
      expect(find.text('Manual Entry'), findsOneWidget);

      // Whitespace-only is trimmed to empty and reported the same way.
      await tester.enterText(fieldByLabel('Paste passkey here'), '  \n ');
      await tapApplyPasskey(tester);
      await tester.pump();
      expect(backend.tryConnectGates, hasLength(1));
      expect(find.text('Enter a passkey to apply.'), findsOneWidget);
      expect(find.text('Invalid passkey format'), findsNothing);

      // A valid passkey wrapped in whitespace is trimmed before decoding.
      final passkey = makePasskey(
        host: '192.168.1.10',
        port: 4464,
        username: 'admin',
        password: 'pw',
      );
      await tester.enterText(fieldByLabel('Paste passkey here'), '  $passkey\n');
      await tapApplyPasskey(tester);
      await tester.pump();

      expect(backend.tryConnectGates, hasLength(2));
      expect(backend.lastTryUrl, 'http://192.168.1.10:4464');
      expect(backend.lastTryUsername, 'admin');
      expect(backend.lastTryPassword, 'pw');
      expect(find.text('Invalid passkey format'), findsNothing);

      backend.backendInfoOverride = backend.info;
      backend.tokenOverride = 'connected-token';
      backend.tryConnectGates.last.complete(true);
      await tester.pump();
      expect(connectedCalls, 1);
      expect(find.text('Backend Found'), findsOneWidget);
      expect(find.text('Passkey loaded'), findsOneWidget);
    });
  });
}
