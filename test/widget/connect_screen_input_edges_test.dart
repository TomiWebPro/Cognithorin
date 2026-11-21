import 'dart:convert';

import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Locks the input-normalisation edges of the onboarding connect/login flow:
/// surrounding whitespace on the credential fields and on a pasted passkey.
/// Every platform-touching member of [BackendConnectionService] is faked, so no
/// HTTP, secure storage or shared preference is read. These branches are not
/// asserted by connect_screen_test.dart / connect_screen_edge_test.dart, which
/// only feed already-clean credentials and passkeys.
class FakeBackend extends BackendConnectionService {
  String? autoDetectUrl;
  String? loginToken;
  String? tokenOverride;
  String? errorOverride;
  BackendInfo? backendInfoOverride;

  int autoDetectCalls = 0;
  int tryConnectCalls = 0;
  int loginCalls = 0;
  int connectedCalls = 0;

  String? lastTryUrl;
  String? lastLoginUsername;
  String? lastLoginPassword;

  final List<String?> setTokens = [];
  final List<String> savedUrls = [];
  final List<(String, String)> savedCredentials = [];

  BackendInfo get _info => BackendInfo(
        message: 'Cognithor',
        status: 'ok',
        version: '1.2.3',
        timestamp: '2026-01-01T00:00:00Z',
      );

  @override
  Future<String?> autoDetect() async {
    autoDetectCalls++;
    if (autoDetectUrl != null) backendInfoOverride ??= _info;
    return autoDetectUrl;
  }

  // The merged init path awaits loadCredentials (secure storage) before its
  // first probe; stub it so pumps are not gated on a platform channel.
  @override
  Future<(String?, String?)> loadCredentials() async => (null, null);

  bool failTryConnect = false;

  @override
  Future<bool> tryConnect(
    String url, {
    String? username,
    String? password,
  }) async {
    tryConnectCalls++;
    lastTryUrl = url;
    if (failTryConnect) {
      errorOverride = 'probe failed';
      return false;
    }
    backendInfoOverride ??= _info;
    tokenOverride ??= 'connected-token';
    errorOverride = null;
    return true;
  }

  @override
  Future<String?> login(String username, String password) async {
    loginCalls++;
    lastLoginUsername = username;
    lastLoginPassword = password;
    return loginToken;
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
  late FakeBackend backend;
  late ApiClient apiClient;
  late int connectedCalls;

  setUp(() {
    backend = FakeBackend();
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
    String? autoDetectUrl,
  }) async {
    backend.autoDetectUrl = autoDetectUrl;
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

  Future<void> tapLogin(WidgetTester tester) async {
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Login'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Login'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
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

  Future<void> openPasskeyField(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(TextButton, 'Paste Passkey'));
    await tester.pump();
  }

  Future<void> applyPasskey(WidgetTester tester, String value) async {
    await tester.enterText(fieldByLabel('Paste passkey here'), value);
    final button = find.widgetWithText(OutlinedButton, 'Apply Passkey');
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  group('Login credential normalisation', () {
    testWidgets('username is trimmed but the password is sent byte-for-byte',
        (tester) async {
      await pumpConnect(tester, autoDetectUrl: 'http://localhost:4464');
      expect(find.text('Backend Found'), findsOneWidget);

      // Login re-probes with the entered credentials via tryConnect: the
      // username is trimmed, but the secret keeps its surrounding spaces —
      // trimming it once locked out passwords that legitimately contain them.
      await tester.enterText(fieldByLabel('Username'), '  admin  ');
      await tester.enterText(fieldByLabel('Password'), '  secret  ');
      await tapLogin(tester);

      expect(backend.loginCalls, 0);
      expect(backend.tryConnectCalls, 2);
      expect(backend.savedCredentials, [('admin', '  secret  ')]);
      expect(backend.savedUrls, ['http://localhost:4464']);
      expect(backend.setTokens, isEmpty);
      expect(apiClient.token, 'connected-token');
      expect(connectedCalls, 1);
    });

    testWidgets('a whitespace-only password is attempted verbatim, not blanked',
        (tester) async {
      await pumpConnect(tester, autoDetectUrl: 'http://localhost:4464');
      expect(find.text('Backend Found'), findsOneWidget);

      await tester.enterText(fieldByLabel('Username'), 'admin');
      await tester.enterText(fieldByLabel('Password'), '     ');
      await tapLogin(tester);

      // The password is never trimmed, so a whitespace-only secret is a
      // genuine login attempt with '     ', not a pre-flight refusal.
      expect(backend.tryConnectCalls, 2);
      expect(backend.savedCredentials, [('admin', '     ')]);
      expect(connectedCalls, 1);
    });
  });

  group('Pasted passkey edges', () {
    testWidgets('a base64 payload that is not JSON is rejected without a probe',
        (tester) async {
      // 'hello' is valid base64, so a format-only check would accept it, but
      // decode() cannot parse it as a passkey JSON object. _applyPasskey relies
      // on decode() and must surface the error instead of connecting.
      final notJson = base64.encode(utf8.encode('hello'));
      // Refuse the mount's own probe so the manual passkey form is up.
      backend.failTryConnect = true;
      await pumpConnect(tester, initialUrl: 'http://unreachable.invalid:1');
      await openPasskeyField(tester);
      await applyPasskey(tester, notJson);

      expect(find.text('Invalid passkey format'), findsOneWidget);
      // Only the mount's refused probe ran; decoding never reaches the network.
      expect(backend.tryConnectCalls, 1);
      expect(backend.loginCalls, 0);
      expect(backend.savedUrls, isEmpty);
      expect(connectedCalls, 0);
    });

    testWidgets('surrounding whitespace around a valid passkey is trimmed',
        (tester) async {
      final passkey = makePasskey(
        host: '192.168.1.10',
        port: 4464,
        username: 'admin',
        password: 'pw',
      );
      // Refuse the mount's own probe so the manual passkey form is up, then
      // let the passkey probe through.
      backend.failTryConnect = true;
      await pumpConnect(tester, initialUrl: 'http://unreachable.invalid:1');
      await openPasskeyField(tester);
      backend.failTryConnect = false;
      await applyPasskey(tester, '  $passkey  ');

      const url = 'http://192.168.1.10:4464';
      expect(backend.tryConnectCalls, 2);
      expect(backend.lastTryUrl, url);
      expect(backend.savedUrls, [url]);
      expect(backend.savedCredentials, [('admin', 'pw')]);
      expect(apiClient.baseUrl, url);
      expect(apiClient.token, 'connected-token');
      expect(connectedCalls, 1);
      expect(find.text('Passkey loaded'), findsOneWidget);
    });
  });
}
