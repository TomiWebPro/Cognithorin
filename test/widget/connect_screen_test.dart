import 'dart:convert';

import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Hermetic fake: overrides every platform/network-touching member used by
/// [ConnectContent] so no HTTP, secure storage or shared preferences is hit.
class FakeBackendService extends BackendConnectionService {
  String? autoDetectUrl;
  bool tryConnectResult = true;
  String? loginToken;
  String? errorOverride;
  String? tokenOverride;

  int autoDetectCalls = 0;
  int tryConnectCalls = 0;
  int loginCalls = 0;
  int connectedCalls = 0;

  String? lastTryUrl;
  String? lastTryUsername;
  String? lastTryPassword;
  String? lastLoginUsername;
  String? lastLoginPassword;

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
    autoDetectCalls++;
    if (autoDetectUrl != null) {
      backendInfoOverride ??= _info;
      tokenOverride ??= 'detected-token';
    }
    return autoDetectUrl;
  }

  @override
  Future<bool> tryConnect(
    String url, {
    String? username,
    String? password,
  }) async {
    tryConnectCalls++;
    lastTryUrl = url;
    lastTryUsername = username;
    lastTryPassword = password;
    if (tryConnectResult) {
      backendInfoOverride ??= _info;
      tokenOverride ??= 'connected-token';
      errorOverride = null;
    } else {
      errorOverride = 'Server returned status 500';
    }
    return tryConnectResult;
  }

  @override
  Future<String?> login(String username, String password) async {
    loginCalls++;
    lastLoginUsername = username;
    lastLoginPassword = password;
    return loginToken;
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
  Future<(String?, String?)> loadCredentials() async => (null, null);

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

void main() {
  late FakeBackendService backend;
  late ApiClient apiClient;
  late int connectedCalls;

  setUp(() {
    backend = FakeBackendService();
    apiClient = ApiClient();
    connectedCalls = 0;
  });

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == label,
      );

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
    await tester.pump(const Duration(milliseconds: 50));
  }

  group('auto-detect', () {
    testWidgets('a detected backend shows the connected card', (tester) async {
      backend.autoDetectUrl = 'http://localhost:4464';

      await pumpConnect(tester);

      expect(backend.autoDetectCalls, 1);
      expect(find.text('Backend Found'), findsOneWidget);
      expect(find.text('http://localhost:4464'), findsOneWidget);
      expect(find.text('1.2.3'), findsOneWidget);
      expect(find.textContaining('No backend found'), findsNothing);
      expect(connectedCalls, 0);
    });

    testWidgets('failed detection shows the manual entry and an error',
        (tester) async {
      await pumpConnect(tester);

      expect(find.text('Manual Entry'), findsOneWidget);
      expect(
        find.textContaining('No backend found on common ports'),
        findsOneWidget,
      );
      expect(find.text('Backend Found'), findsNothing);
    });

    testWidgets('Retry Auto-Detect re-probes and reaches the connected card',
        (tester) async {
      // First probe fails; the user retries after the backend comes online.
      await pumpConnect(tester);
      expect(find.text('Manual Entry'), findsOneWidget);
      expect(backend.autoDetectCalls, 1);

      backend.autoDetectUrl = 'http://localhost:4464';
      await tester.tap(find.widgetWithText(TextButton, 'Retry Auto-Detect'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(backend.autoDetectCalls, 2);
      expect(find.text('Backend Found'), findsOneWidget);
      expect(find.text('http://localhost:4464'), findsOneWidget);
      expect(
        find.textContaining('No backend found on common ports'),
        findsNothing,
      );
      expect(connectedCalls, 0);
    });
  });

  group('connected card recovery', () {
    testWidgets('Choose Different returns to manual entry without connecting',
        (tester) async {
      backend.autoDetectUrl = 'http://localhost:4464';
      await pumpConnect(tester);
      expect(find.text('Backend Found'), findsOneWidget);

      // Auto-detect verifies the detected URL with one deterministic probe.
      expect(backend.tryConnectCalls, 1);

      await tester.tap(find.widgetWithText(TextButton, 'Choose Different'));
      await tester.pump();

      // The detected URL/passkey/error are cleared and manual entry returns;
      // choosing a different backend probes nothing further.
      expect(find.text('Backend Found'), findsNothing);
      expect(find.text('Manual Entry'), findsOneWidget);
      expect(connectedCalls, 0);
      expect(backend.tryConnectCalls, 1);
      expect(backend.loginCalls, 0);
      expect(backend.savedUrls, isEmpty);
    });
  });

  group('initial URL', () {
    testWidgets('prefills host/port and reports an unreachable saved URL',
        (tester) async {
      backend.tryConnectResult = false;
      await pumpConnect(
        tester,
        initialUrl: 'http://192.168.1.50:9000',
      );

      // The mount probes the saved URL instead of just prefilling it; a
      // refusal lands back on the prefilled manual form with the error.
      expect(backend.autoDetectCalls, 0);
      expect(backend.tryConnectCalls, 1);
      expect(backend.lastTryUrl, 'http://192.168.1.50:9000');
      expect(
        tester.widget<TextField>(fieldByLabel('IP / Host')).controller!.text,
        '192.168.1.50',
      );
      expect(
        tester.widget<TextField>(fieldByLabel('Port')).controller!.text,
        '9000',
      );
      expect(find.text('Manual Entry'), findsOneWidget);
      expect(
        find.text('Server returned status 500'),
        findsOneWidget,
      );
    });

    testWidgets('a reachable saved URL lands straight on the found card',
        (tester) async {
      await pumpConnect(
        tester,
        initialUrl: 'http://192.168.1.50:9000',
      );

      expect(backend.autoDetectCalls, 0);
      expect(backend.tryConnectCalls, 1);
      expect(find.text('Backend Found'), findsOneWidget);
      expect(find.text('http://192.168.1.50:9000'), findsOneWidget);
      expect(find.text('Manual Entry'), findsNothing);
    });
  });

  group('Test Connection', () {
    testWidgets('a pasted passkey connects with its embedded credentials',
        (tester) async {
      const host = '192.168.1.10';
      const port = 4464;
      final passkey = makePasskey(
        host: host,
        port: port,
        username: 'admin',
        password: 'pw',
      );
      backend.tryConnectResult = false;
      await pumpConnect(
        tester,
        initialUrl: 'http://unreachable.invalid:1',
      );
      expect(find.text('Manual Entry'), findsOneWidget);
      backend.tryConnectResult = true;

      await tester.tap(find.widgetWithText(TextButton, 'Paste Passkey'));
      await tester.pump();
      await tester.enterText(fieldByLabel('Paste passkey here'), passkey);
      await tapApplyPasskey(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      const url = 'http://192.168.1.10:4464';
      // The refused mount probe plus the authenticated passkey probe.
      expect(backend.tryConnectCalls, 2);
      expect(backend.lastTryUrl, url);
      expect(backend.lastTryUsername, 'admin');
      expect(backend.lastTryPassword, 'pw');
      expect(backend.savedUrls, [url]);
      expect(backend.savedCredentials, [('admin', 'pw')]);
      expect(apiClient.baseUrl, url);
      expect(apiClient.token, 'connected-token');
      expect(connectedCalls, 1);
      expect(find.text('Backend Found'), findsOneWidget);
      expect(find.text('Passkey loaded'), findsOneWidget);
    });

    testWidgets('an invalid passkey is rejected without a network attempt',
        (tester) async {
      // The mount probe must fail so the manual passkey form is up.
      backend.tryConnectResult = false;
      await pumpConnect(tester, initialUrl: 'http://192.168.1.10:4464');
      await tester.tap(find.widgetWithText(TextButton, 'Paste Passkey'));
      await tester.pump();
      await tester.enterText(
        fieldByLabel('Paste passkey here'),
        'not-a-passkey!!!',
      );
      await tapApplyPasskey(tester);
      await tester.pump();

      expect(find.text('Invalid passkey format'), findsOneWidget);
      // Only the mount's refused probe; decoding never reaches the network.
      expect(backend.tryConnectCalls, 1);
      expect(connectedCalls, 0);
    });

    testWidgets('surfaces the backend error and never reports connected',
        (tester) async {
      backend.tryConnectResult = false;
      await pumpConnect(tester, initialUrl: 'http://192.168.1.10:4464');
      expect(find.text('Manual Entry'), findsOneWidget);

      // The manual button is a reachability-only check now: it re-probes and
      // reports, but persists nothing and never completes onboarding.
      await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(backend.tryConnectCalls, 2);
      expect(find.text('Server returned status 500'), findsOneWidget);
      expect(find.text('Manual Entry'), findsOneWidget);
      expect(connectedCalls, 0);
      expect(backend.savedUrls, isEmpty);
      expect(backend.savedCredentials, isEmpty);
    });

    testWidgets('a passkey carrying encryption_available=false still '
        'connects with an encrypted client', (tester) async {
      final passkey = base64.encode(utf8.encode(jsonEncode({
        'host': '10.0.0.9',
        'port': 4464,
        'username': 'enc-user',
        'password': 'pw',
        'encryption_available': false,
      })));

      backend.tryConnectResult = false;
      await pumpConnect(tester, initialUrl: 'http://unreachable.invalid:1');
      expect(find.text('Manual Entry'), findsOneWidget);
      backend.tryConnectResult = true;

      await tester.tap(find.widgetWithText(TextButton, 'Paste Passkey'));
      await tester.pump();
      await tester.enterText(fieldByLabel('Paste passkey here'), passkey);
      await tapApplyPasskey(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // OnboardingPasskey parses the flag, but _processPasskey/_testConnection
      // ignore it: a successful probe always installs the token and ApiClient
      // derives an AES key from it. Lock that interop contract here.
      expect(backend.tryConnectCalls, 2);
      expect(backend.lastTryUrl, 'http://10.0.0.9:4464');
      expect(backend.lastTryUsername, 'enc-user');
      expect(connectedCalls, 1);
      expect(apiClient.token, 'connected-token');
      expect(apiClient.derivedKey, isNotNull);
      expect(
        apiClient.derivedKey,
        EncryptionService.deriveKey('connected-token'),
      );
    });
  });

  group('Login', () {
    setUp(() {
      backend.autoDetectUrl = 'http://localhost:4464';
    });

    testWidgets('success stores the token and completes onboarding',
        (tester) async {
      await pumpConnect(tester);
      await tester.enterText(fieldByLabel('Username'), 'admin');
      await tester.enterText(fieldByLabel('Password'), 'secret');

      await tester.tap(find.widgetWithText(FilledButton, 'Login'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Login re-probes with the entered credentials via tryConnect (not the
      // legacy login() token call): one verification probe plus the login.
      expect(backend.tryConnectCalls, 2);
      expect(backend.lastTryUsername, 'admin');
      expect(backend.lastTryPassword, 'secret');
      expect(backend.savedCredentials, [('admin', 'secret')]);
      expect(backend.savedUrls, ['http://localhost:4464']);
      expect(apiClient.token, 'detected-token');
      expect(connectedCalls, 1);
    });

    testWidgets('failure leaves the client unauthenticated', (tester) async {
      await pumpConnect(tester);
      await tester.enterText(fieldByLabel('Username'), 'admin');
      await tester.enterText(fieldByLabel('Password'), 'wrong');
      // The verification probe succeeds; only the login attempt is refused.
      backend.tryConnectResult = false;

      await tester.tap(find.widgetWithText(FilledButton, 'Login'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // The card renders the failure banner now instead of failing silently.
      expect(find.textContaining('Login failed'), findsOneWidget);
      expect(backend.tryConnectCalls, 2);
      expect(backend.setTokens, isEmpty);
      expect(backend.savedCredentials, isEmpty);
      expect(apiClient.token, isNull);
      expect(connectedCalls, 0);
      expect(find.widgetWithText(FilledButton, 'Login'), findsOneWidget);
    });

    testWidgets('empty credentials are rejected before calling the backend',
        (tester) async {
      await pumpConnect(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Login'));
      await tester.pump();

      // The validation message renders on the card; only the verification
      // probe ran, and no login request or state change occurred.
      expect(find.text('Username and password are required'), findsOneWidget);
      expect(backend.tryConnectCalls, 1);
      expect(backend.setTokens, isEmpty);
      expect(apiClient.token, isNull);
      expect(connectedCalls, 0);
      expect(find.widgetWithText(FilledButton, 'Login'), findsOneWidget);
    });
  });
}
