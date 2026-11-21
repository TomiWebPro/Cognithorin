import 'dart:async';

import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Hermetic backend fake whose async calls stay gated until the test settles
/// them. Gating is what makes *overlapping* re-entrant probes/logins observable:
/// an in-flight first call keeps its gate pending while a second call is made,
/// so the number of gates equals the number of overlapping flows. No HTTP,
/// secure storage, shared preferences or platform channel is touched.
class GatedBackendService extends BackendConnectionService {
  final List<Completer<String?>> autoDetectGates = [];
  final List<Completer<bool>> tryConnectGates = [];
  final List<Completer<String?>> loginGates = [];

  int autoDetectCalls = 0;
  int tryConnectCalls = 0;
  int loginCalls = 0;

  String? lastTryUrl;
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
    autoDetectCalls++;
    final gate = Completer<String?>();
    autoDetectGates.add(gate);
    return gate.future;
  }

  @override
  Future<bool> tryConnect(
    String url, {
    String? username,
    String? password,
  }) {
    tryConnectCalls++;
    lastTryUrl = url;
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

  /// All re-entry entry points are [ButtonStyleButton]s; reading `onPressed`
  /// off the widget and invoking it directly lets two callbacks be delivered
  /// in the same frame (no rebuild between them), which is the exact window a
  /// synchronous re-entry guard is meant to close. `tester.tap` pumps between
  /// taps and so cannot reproduce it.
  VoidCallback onPressedOf(WidgetTester tester, Finder finder) =>
      (tester.widget(finder) as ButtonStyleButton).onPressed!;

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

  void settle(Iterable<Completer<dynamic>> gates, Object? value) {
    for (final gate in gates) {
      if (!gate.isCompleted) gate.complete(value);
    }
  }

  group('manual Test Connection re-entry', () {
    testWidgets('two same-frame taps start two overlapping probes',
        (tester) async {
      await pumpConnect(tester, initialUrl: 'http://192.168.1.10:4464');

      final onPressed = onPressedOf(
        tester,
        find.widgetWithText(OutlinedButton, 'Test Connection'),
      );
      onPressed();
      onPressed();
      await tester.pump();

      // TRIPWIRE: the baseline `_testConnection` has no synchronous re-entry
      // guard — the button's spinner rebuild lands a frame too late, so both
      // callbacks reach `tryConnect` and both gates stay pending. A guard (the
      // sibling fe-flow fix 79ac982) would leave exactly one call.
      expect(backend.tryConnectCalls, 2);
      expect(backend.tryConnectGates, hasLength(2));
      expect(backend.lastTryUrl, 'http://192.168.1.10:4464');
      expect(find.text('Connecting...'), findsOneWidget);

      settle(backend.tryConnectGates, true);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('Retry Auto-Detect re-entry', () {
    testWidgets('two same-frame taps start two overlapping auto-detects',
        (tester) async {
      // An initial URL keeps initState from auto-detecting, so the only probes
      // are the two triggered below.
      await pumpConnect(tester, initialUrl: 'http://unreachable.invalid:1');
      expect(backend.autoDetectGates, isEmpty);

      final onPressed = onPressedOf(
        tester,
        find.widgetWithText(TextButton, 'Retry Auto-Detect'),
      );
      onPressed();
      onPressed();
      await tester.pump();

      // TRIPWIRE: `_autoDetect` is likewise unguarded on the baseline, so two
      // callbacks start two concurrent full scans — each mutating the service's
      // shared status/url/backendInfo. The fe-flow 79ac982 fix reduces this to
      // one; when it lands, flip this expectation to 1.
      expect(backend.autoDetectCalls, 2);
      expect(backend.autoDetectGates, hasLength(2));
      expect(find.text('Scanning common ports...'), findsOneWidget);

      settle(backend.autoDetectGates, null);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('Login re-entry', () {
    testWidgets('two same-frame taps start two logins and report connected '
        'twice', (tester) async {
      await pumpConnect(tester, initialUrl: 'http://192.168.1.10:4464');

      // Reach the "Backend Found" card with a credential-less probe.
      onPressedOf(
        tester,
        find.widgetWithText(OutlinedButton, 'Test Connection'),
      )();
      await tester.pump();
      backend.backendInfoOverride = backend.info;
      backend.tokenOverride = 'connected-token';
      settle(backend.tryConnectGates, true);
      await tester.pump();
      expect(find.text('Backend Found'), findsOneWidget);

      await tester.enterText(fieldByLabel('Password'), 'secret');
      final onPressed = onPressedOf(
        tester,
        find.widgetWithText(FilledButton, 'Login'),
      );
      onPressed();
      onPressed();
      await tester.pump();

      // TRIPWIRE: `_isLoggingIn ? null : _login` is evaluated at build time;
      // the second same-frame callback still points at the old `_login`. With
      // no synchronous guard both logins run, racing the shared URL/token. The
      // sibling fe-flow fix 449fb51 collapses this to one — flip it then.
      expect(backend.loginCalls, 2);
      expect(backend.loginGates, hasLength(2));
      expect(backend.lastLoginUsername, 'admin');
      expect(backend.lastLoginPassword, 'secret');
      expect(find.text('Logging in...'), findsOneWidget);

      settle(backend.loginGates, 'jwt-123');
      await tester.pump();
      await tester.pump();

      // Both flows complete onboarding — the double `onConnected` is the user-
      // visible hazard the guard prevents.
      expect(connectedCalls, 2);
      expect(backend.setTokens, ['jwt-123', 'jwt-123']);
      expect(tester.takeException(), isNull);
    });
  });
}
