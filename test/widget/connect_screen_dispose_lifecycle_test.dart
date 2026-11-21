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
import 'dart:convert';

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

  // The merged init path awaits loadCredentials (secure storage) before its
  // first probe; stub it so pumps are not gated on a platform channel.
  @override
  Future<(String?, String?)> loadCredentials() async => (null, null);

  String? currentUrlOverride;

  @override
  String? get currentUrl => currentUrlOverride;

  @override
  Future<bool> tryConnect(String url, {String? username, String? password}) {
    currentUrlOverride = url;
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

  String makePasskey({required String host}) => base64.encode(utf8.encode(
        jsonEncode({
          'host': host,
          'port': 4464,
          'username': 'admin',
          'password': 'pw',
        }),
      ));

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

  /// Boots with an initial URL, refuses the mount's own saved-URL probe so the
  /// manual form comes up, then probes without credentials and settles the
  /// gate so the "Backend Found" card (and its Login button) is on screen.
  Future<void> reachConnectedCard(WidgetTester tester) async {
    await pumpConnect(tester, initialUrl: url);
    backend.tryConnectGates.single.complete(false);
    await tester.pump();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
    await tester.pump();
    backend.infoOverride = _GatedBackend.info;
    backend.tokenOverride = 'connected-token';
    backend.tryConnectGates.last.complete(true);
    await tester.pump();
    expect(find.text('Backend Found'), findsOneWidget);
  }

  /// Login re-probes with the entered credentials via tryConnect (not the
  /// legacy login() token call).
  Future<void> startLogin(WidgetTester tester) async {
    await tester.enterText(fieldByLabel('Username'), 'admin');
    await tester.enterText(fieldByLabel('Password'), 'secret');
    await tester.tap(find.widgetWithText(FilledButton, 'Login'));
    await tester.pump();
    expect(backend.tryConnectGates, hasLength(3));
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
      // Refuse the mount's own probe so the manual form (and its button)
      // comes up; the tapped probe is the second gate.
      backend.tryConnectGates.single.complete(false);
      await tester.pump();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
      await tester.pump();
      expect(backend.tryConnectGates, hasLength(2));

      await disposeConnect(tester);
      backend.infoOverride = _GatedBackend.info;
      backend.tryConnectGates.last.complete(true);
      await tester.pump();
      await tester.pump();

      // The credential-less probe has no session to reconcile, so disposal
      // drops the whole hand-off: nothing is saved and nothing is reported.
      expect(tester.takeException(), isNull);
      expect(connectedCalls, 0);
      expect(backend.savedUrls, isEmpty);
      expect(backend.savedCredentials, isEmpty);
      expect(backend.setTokens, isEmpty);
      expect(apiClient.token, isNull);
    });

    testWidgets('a settled login reconciles the client but fires no callback '
        'after disposal', (tester) async {
      await reachConnectedCard(tester);
      await startLogin(tester);

      await disposeConnect(tester);
      backend.tryConnectGates.last.complete(true);
      await tester.pump();
      await tester.pump();

      // The widget is gone, so onConnected never fires — but the service
      // already committed the session, so the client is reconciled to it and
      // the session is persisted instead of being silently dropped.
      expect(tester.takeException(), isNull);
      expect(connectedCalls, 0);
      expect(backend.setTokens, isEmpty);
      expect(apiClient.baseUrl, url);
      expect(apiClient.token, 'connected-token');
      expect(backend.savedCredentials, [('admin', 'secret')]);
      expect(backend.savedUrls, [url]);
    });
  });

  /// An authenticated probe that settles after its screen was disposed must
  /// still land the session on the shared client (the service already
  /// committed it) but must never report completion for the abandoned screen.
  testWidgets('a settled passkey probe reconciles but never reports after '
      'disposal', (tester) async {
    await pumpConnect(tester);
    // No saved URL, so auto-detect runs; refuse it to reach manual entry.
    backend.autoDetectGate!.complete(null);
    await tester.pump();
    expect(find.text('Manual Entry'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Paste Passkey'));
    await tester.pump();
    await tester.enterText(
      fieldByLabel('Paste passkey here'),
      makePasskey(host: '192.168.1.10'),
    );
    final apply = find.widgetWithText(OutlinedButton, 'Apply Passkey');
    await tester.ensureVisible(apply);
    await tester.pump();
    await tester.tap(apply);
    await tester.pump();
    expect(backend.tryConnectGates, hasLength(1));

    await disposeConnect(tester);
    backend.infoOverride = _GatedBackend.info;
    backend.tokenOverride = 'connected-token';
    backend.tryConnectGates.single.complete(true);
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(connectedCalls, 0);
    expect(apiClient.baseUrl, 'http://192.168.1.10:4464');
    expect(apiClient.token, 'connected-token');
    expect(backend.savedCredentials, [('admin', 'pw')]);
    expect(backend.savedUrls, ['http://192.168.1.10:4464']);
  });
}
