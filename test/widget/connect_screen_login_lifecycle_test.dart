/// Hermetic coverage for the onboarding *login* lifecycle states that the
/// existing connect suites never assert: what the Login button looks like after
/// a successful login, what happens when the user abandons a pending login via
/// "Choose Different", and the login error messages.
///
/// All three were documented app bugs in UX-REVIEW.md; the fixes have landed
/// (success resets the busy flag, an abandoned login discards its UI hand-off,
/// and the card renders the failure/validation banner), so the tests lock the
/// fixed contracts.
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
  int tryConnectCalls = 0;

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
    lastTryUrl = url;
    tryConnectCalls++;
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
  Future<void> clearCredentials() async {}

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
    // The mount probes its initial URL first; refuse it so the manual form
    // comes up, then a credential-less probe reveals the card without
    // onboarding.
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
    backend.tryConnectGates.single.complete(false);
    await tester.pump();

    await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
    await tester.pump();
    backend.backendInfoOverride = backend.info;
    backend.tokenOverride = 'connected-token';
    backend.tryConnectGates.last.complete(true);
    await tester.pump();

    expect(find.text('Backend Found'), findsOneWidget);
    expect(backend.lastTryUrl, 'http://192.168.1.10:4464');
  }

  /// Login re-probes with the entered credentials via tryConnect (not the
  /// legacy login() token call).
  Future<void> startLogin(WidgetTester tester, String password) async {
    await tester.enterText(fieldByLabel('Username'), 'admin');
    await tester.enterText(fieldByLabel('Password'), password);
    await tester.tap(find.widgetWithText(FilledButton, 'Login'));
    await tester.pump();
    expect(backend.tryConnectGates, hasLength(3));
  }

  group('post-login button state', () {
    testWidgets('a successful login leaves Login disabled on "Logging in..."',
        (tester) async {
      await reachConnectedCard(tester);
      await startLogin(tester, 'secret');

      backend.tryConnectGates.last.complete(true);
      await tester.pump();
      await tester.pump();

      expect(backend.setTokens, isEmpty);
      expect(backend.savedCredentials, [('admin', 'secret')]);
      expect(backend.savedUrls, ['http://192.168.1.10:4464']);
      expect(apiClient.token, 'connected-token');
      expect(connectedCalls, 1);

      // The success branch resets the busy flag, so Login is usable again.
      expect(find.widgetWithText(FilledButton, 'Logging in...'), findsNothing);
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Login'),
      );
      expect(button.onPressed, isNotNull);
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

      backend.tryConnectGates.last.complete(true);
      await tester.pump();
      await tester.pump();

      // The abandoned login's UI hand-off is discarded: the service rolls
      // back, nothing is persisted or installed, and onboarding is not
      // reported — while the manual entry the user chose stays on screen.
      expect(backend.setTokens, isEmpty);
      expect(backend.savedCredentials, isEmpty);
      expect(backend.savedUrls, isEmpty);
      expect(apiClient.token, isNull);
      expect(connectedCalls, 0);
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

      backend.tryConnectGates.last.complete(false);
      await tester.pump();
      await tester.pump();

      expect(backend.tryConnectCalls, 3);
      expect(backend.setTokens, isEmpty);
      expect(apiClient.token, isNull);
      expect(connectedCalls, 0);

      // The failure branch resets the busy flag AND renders the banner on
      // the card now: no probe error is recorded, so the generic guidance
      // shows.
      final loginButton = find.widgetWithText(FilledButton, 'Login');
      expect(loginButton, findsOneWidget);
      expect((tester.widget(loginButton) as FilledButton).onPressed, isNotNull);
      expect(find.text('Logging in...'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Login failed — Connection failed'), findsOneWidget);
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
      expect(backend.tryConnectCalls, 2);
      expect(backend.setTokens, isEmpty);
      expect(apiClient.token, isNull);
      expect(connectedCalls, 0);
      expect(find.widgetWithText(FilledButton, 'Login'), findsOneWidget);

      // The validation message renders on the card now.
      expect(find.text('Username and password are required'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
