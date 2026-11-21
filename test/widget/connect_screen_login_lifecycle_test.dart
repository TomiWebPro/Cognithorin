/// Hermetic coverage for the onboarding *login* lifecycle states that the
/// existing connect suites never assert: what the Login button looks like after
/// a successful login, what happens when the user abandons a pending login via
/// "Choose Different", and the (currently invisible) login error messages.
///
/// All three are documented app bugs in UX-REVIEW.md (the 2026-11-20
/// "Login button has no same-frame re-entry guard" entry and the 2026-11-19
/// "Onboarding login errors are invisible" entry). Each test below is a
/// TRIPWIRE that locks the *current observable* contract, so the suite stays
/// green until a fix lands; the comments say exactly what to flip then.
///
/// No HTTP, secure storage, shared preferences or platform channel is touched:
/// a gated backend fake keeps every async call pending until the test settles
/// it, making the transient and post-settlement states deterministic.
library;

import 'dart:async';

import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class GatedBackendService extends BackendConnectionService {
  final List<Completer<bool>> tryConnectGates = [];
  final List<Completer<String?>> loginGates = [];

  int loginCalls = 0;

  String? lastTryUrl;

  final List<String> savedUrls = [];
  final List<(String, String)> savedCredentials = [];
  final List<String?> setTokens = [];

  BackendInfo? backendInfoOverride;
  String? tokenOverride;

  BackendInfo get info => BackendInfo(
        message: 'Cognithor',
        status: 'ok',
        version: '1.2.3',
        timestamp: '2026-01-01T00:00:00Z',
      );

  @override
  Future<bool> tryConnect(
    String url, {
    String? username,
    String? password,
  }) {
    lastTryUrl = url;
    final gate = Completer<bool>();
    tryConnectGates.add(gate);
    return gate.future;
  }

  @override
  Future<String?> login(String username, String password) {
    loginCalls++;
    final gate = Completer<String?>();
    loginGates.add(gate);
    return gate.future;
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

  @override
  BackendInfo? get backendInfo => backendInfoOverride;

  @override
  String? get token => tokenOverride;

  @override
  String? get error => null;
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

  Future<void> reachConnectedCard(WidgetTester tester) async {
    // Supplying an initial URL skips initState's auto-detect; the credential-
    // less probe then reveals the "Backend Found" card without onboarding.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectContent(
            backendService: backend,
            apiClient: apiClient,
            onConnected: () => connectedCalls++,
            initialUrl: 'http://192.168.1.10:4464',
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
    await tester.pump();
    backend.backendInfoOverride = backend.info;
    backend.tokenOverride = 'connected-token';
    backend.tryConnectGates.single.complete(true);
    await tester.pump();

    expect(find.text('Backend Found'), findsOneWidget);
    expect(backend.lastTryUrl, 'http://192.168.1.10:4464');
  }

  Future<void> startLogin(WidgetTester tester, String password) async {
    await tester.enterText(fieldByLabel('Password'), password);
    await tester.tap(find.widgetWithText(FilledButton, 'Login'));
    await tester.pump();
    expect(backend.loginGates, hasLength(1));
  }

  group('post-login button state', () {
    testWidgets('a successful login leaves Login disabled on "Logging in..."',
        (tester) async {
      await reachConnectedCard(tester);
      await startLogin(tester, 'secret');

      backend.loginGates.single.complete('jwt-123');
      await tester.pump();
      await tester.pump();

      expect(backend.setTokens, ['jwt-123']);
      expect(backend.savedCredentials, [('admin', 'secret')]);
      expect(backend.savedUrls, ['http://192.168.1.10:4464']);
      expect(apiClient.token, 'jwt-123');
      expect(connectedCalls, 1);

      // TRIPWIRE: `_login` never resets `_isLoggingIn` on the success branch
      // (connect_screen.dart:236-242), so the button keeps its spinner and a
      // null onPressed forever. UX-REVIEW.md (2026-11-20) documents this — once
      // fixed, flip to an enabled "Login" button with a non-null onPressed.
      expect(find.widgetWithText(FilledButton, 'Logging in...'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Login'), findsNothing);
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Logging in...'),
      );
      expect(button.onPressed, isNull);
      expect(tester.takeException(), isNull);
    });
  });

  group('abandoning a pending login', () {
    testWidgets('Choose Different does not cancel an in-flight login',
        (tester) async {
      await reachConnectedCard(tester);
      await startLogin(tester, 'secret');
      expect(find.text('Logging in...'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Choose Different'));
      await tester.pump();
      expect(find.text('Manual Entry'), findsOneWidget);
      expect(find.text('Backend Found'), findsNothing);
      expect(backend.setTokens, isEmpty);

      backend.loginGates.single.complete('jwt-123');
      await tester.pump();
      await tester.pump();

      // TRIPWIRE: `_login` captures `url` before the await and only checks
      // `mounted` (still true) afterwards, so abandoning via "Choose Different"
      // does NOT stop the login: it still persists credentials, installs the
      // token and reports onboarding complete (UX-REVIEW.md:97-98). The manual
      // entry stays on screen because no setState restores the connected card.
      // Once a fix cancels in-flight work, flip these to no token/onConnected.
      expect(backend.setTokens, ['jwt-123']);
      expect(backend.savedCredentials, [('admin', 'secret')]);
      expect(backend.savedUrls, ['http://192.168.1.10:4464']);
      expect(apiClient.token, 'jwt-123');
      expect(connectedCalls, 1);
      expect(find.text('Manual Entry'), findsOneWidget);
      expect(find.text('Backend Found'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('invisible login errors', () {
    testWidgets('a failed login re-enables Login but renders no error',
        (tester) async {
      await reachConnectedCard(tester);
      await startLogin(tester, 'wrong');

      backend.loginGates.single.complete(null);
      await tester.pump();
      await tester.pump();

      expect(backend.loginCalls, 1);
      expect(backend.setTokens, isEmpty);
      expect(apiClient.token, isNull);
      expect(connectedCalls, 0);

      // The failure branch DOES reset _isLoggingIn, unlike the success branch.
      final loginButton = find.widgetWithText(FilledButton, 'Login');
      expect(loginButton, findsOneWidget);
      expect((tester.widget(loginButton) as FilledButton).onPressed, isNotNull);
      expect(find.text('Logging in...'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // TRIPWIRE: `_error` is assigned 'Login failed. Check credentials.' but
      // the connected card never renders it (the error banner lives only in
      // _buildManualEntry). UX-REVIEW.md (2026-11-19) documents this — once the
      // UI shows the banner, flip this to find.text(...), findsOneWidget.
      expect(find.text('Login failed. Check credentials.'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('empty credentials render no validation message',
        (tester) async {
      await reachConnectedCard(tester);
      await tester.enterText(fieldByLabel('Username'), '  ');
      await tester.enterText(fieldByLabel('Password'), '  ');
      await tester.tap(find.widgetWithText(FilledButton, 'Login'));
      await tester.pump();

      expect(backend.loginCalls, 0);
      expect(backend.setTokens, isEmpty);
      expect(apiClient.token, isNull);
      expect(connectedCalls, 0);
      expect(find.widgetWithText(FilledButton, 'Login'), findsOneWidget);

      // TRIPWIRE: the early return assigns 'Username and password are required'
      // to _error, which the connected card still never renders. Once the UI
      // surfaces it, flip this to find.text(...), findsOneWidget.
      expect(find.text('Username and password are required'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
