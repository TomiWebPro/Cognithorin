/// Hermetic coverage for the onboarding connect flow's disposal contract: the
/// four `if (!mounted) return;` guards that sit between an awaited service call
/// and a `setState` / callback in `ConnectContent` (connect_screen.dart L75,
/// L142, L196, L234 and L241).
///
/// These branches had zero coverage. They are a real robustness behaviour, not
/// dead code: a user can navigate away or rotate while a probe, auto-detect or
/// login is in flight. If a guard were removed, the settled future would call
/// `setState` on a disposed State (a `FlutterError` in debug) or fire
/// `onConnected` for a screen the user already left. Each test gates the async
/// call, disposes the widget, then settles the call and asserts the observable
/// aftermath — no exception, no state mutation and no callback.
///
/// No HTTP, secure storage, shared preferences or platform channel is touched:
/// every service member is an in-memory fake, so the suite is fully hermetic
/// and deterministic.
library;

import 'dart:async';

import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _GatedBackend extends BackendConnectionService {
  final tryConnectGates = <Completer<bool>>[];
  final loginGates = <Completer<String?>>[];
  Completer<String?>? autoDetectGate;
  Completer<void> saveUrlGate = Completer<void>();
  bool gateSaveUrl = false;

  final setTokens = <String?>[];
  final savedCredentials = <(String, String)>[];
  final savedUrls = <String>[];

  BackendInfo? infoOverride;
  String? tokenOverride;
  String? errorOverride;

  static final info = BackendInfo(
    message: 'Cognithor',
    status: 'ok',
    version: '1.2.3',
    timestamp: '2026-01-01T00:00:00Z',
  );

  @override
  Future<String?> autoDetect() {
    final gate = Completer<String?>();
    autoDetectGate = gate;
    return gate.future;
  }

  @override
  Future<bool> tryConnect(String url, {String? username, String? password}) {
    final gate = Completer<bool>();
    tryConnectGates.add(gate);
    return gate.future;
  }

  @override
  Future<String?> login(String username, String password) {
    final gate = Completer<String?>();
    loginGates.add(gate);
    return gate.future;
  }

  @override
  void setToken(String? token) {
    setTokens.add(token);
    tokenOverride = token;
  }

  @override
  String? get token => tokenOverride;

  @override
  Future<void> saveCredentials(String username, String password) async =>
      savedCredentials.add((username, password));

  @override
  Future<void> saveUrl(String url) {
    if (gateSaveUrl) return saveUrlGate.future;
    savedUrls.add(url);
    return Future.value();
  }

  @override
  BackendInfo? get backendInfo => infoOverride;

  @override
  String? get error => errorOverride;

  @override
  void startMonitoring() {}

  @override
  void stopMonitoring() {}
}

void main() {
  late _GatedBackend backend;
  late ApiClient apiClient;
  late int connectedCalls;

  const url = 'http://192.168.1.10:4464';

  setUp(() {
    backend = _GatedBackend();
    apiClient = ApiClient();
    connectedCalls = 0;
  });

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );

  Future<void> pumpConnect(WidgetTester tester, {String? initialUrl}) async {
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

  /// Replace the tree so the ConnectContent State is disposed while its async
  /// call is still pending.
  Future<void> disposeConnect(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
    );
    await tester.pump();
  }

  /// Boots with an initial URL, probes it without credentials and settles the
  /// gate so the "Backend Found" card (and its Login button) is on screen.
  Future<void> reachConnectedCard(WidgetTester tester) async {
    await pumpConnect(tester, initialUrl: url);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
    await tester.pump();
    backend.infoOverride = _GatedBackend.info;
    backend.tokenOverride = 'connected-token';
    backend.tryConnectGates.single.complete(true);
    await tester.pump();
    expect(find.text('Backend Found'), findsOneWidget);
  }

  Future<void> startLogin(WidgetTester tester, String password) async {
    await tester.enterText(fieldByLabel('Password'), password);
    await tester.tap(find.widgetWithText(FilledButton, 'Login'));
    await tester.pump();
    expect(backend.loginGates, hasLength(1));
  }

  group('disposal during in-flight onboarding work', () {
    testWidgets('a settled auto-detect does not setState a disposed screen',
        (tester) async {
      // No initial URL -> initState kicks off _autoDetect under a gate.
      await pumpConnect(tester);
      expect(backend.autoDetectGate, isNotNull);

      await disposeConnect(tester);
      backend.autoDetectGate!.complete(url);
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Backend Found'), findsNothing);
      expect(connectedCalls, 0);
    });

    testWidgets('a settled Test Connection never reports onConnected after '
        'disposal', (tester) async {
      await pumpConnect(tester, initialUrl: url);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
      await tester.pump();
      expect(backend.tryConnectGates, hasLength(1));

      await disposeConnect(tester);
      backend.infoOverride = _GatedBackend.info;
      backend.tryConnectGates.single.complete(true);
      await tester.pump();
      await tester.pump();

      // _testConnection's `if (!mounted) return;` short-circuits before the
      // success branch saves anything or reports onboarding complete.
      expect(tester.takeException(), isNull);
      expect(connectedCalls, 0);
      expect(backend.savedUrls, isEmpty);
      expect(backend.savedCredentials, isEmpty);
      expect(backend.setTokens, isEmpty);
      expect(apiClient.token, isNull);
    });

    testWidgets('a settled login installs no token and fires no callback '
        'after disposal', (tester) async {
      await reachConnectedCard(tester);
      await startLogin(tester, 'secret');

      await disposeConnect(tester);
      backend.loginGates.single.complete('jwt-123');
      await tester.pump();
      await tester.pump();

      // _login's `if (!mounted) return;` after the await keeps all of its
      // side effects (token, credentials, URL and onConnected) from landing.
      expect(tester.takeException(), isNull);
      expect(backend.setTokens, isEmpty);
      expect(backend.savedCredentials, isEmpty);
      expect(backend.savedUrls, isEmpty);
      expect(apiClient.token, isNull);
      expect(connectedCalls, 0);
    });
  });

  /// The narrowest guard: _login awaits saveUrl between installing the token
  /// and calling onConnected (connect_screen.dart L240-242). Disposing in that
  /// window must still install the token but must NOT report completion — the
  /// `if (!mounted) return;` at L241 is the only thing preventing it.
  testWidgets('a disposal between saveUrl and onConnected suppresses only the '
      'callback', (tester) async {
    backend.gateSaveUrl = true;
    await reachConnectedCard(tester);
    await startLogin(tester, 'secret');

    // Settle the token: setToken/saveCredentials/apiClient.setToken all land,
    // then _login blocks on the gated saveUrl.
    backend.loginGates.single.complete('jwt-123');
    await tester.pump();
    await tester.pump();
    expect(backend.setTokens, ['jwt-123']);
    expect(backend.savedCredentials, [('admin', 'secret')]);
    expect(apiClient.token, 'jwt-123');
    expect(backend.savedUrls, isEmpty);
    expect(connectedCalls, 0);

    await disposeConnect(tester);
    backend.saveUrlGate.complete();
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(connectedCalls, 0);
    // The side effects that happened before the await are unchanged.
    expect(backend.setTokens, ['jwt-123']);
    expect(apiClient.token, 'jwt-123');
  });
}
