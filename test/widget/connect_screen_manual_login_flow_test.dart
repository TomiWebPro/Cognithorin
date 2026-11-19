import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Minimal hermetic backend fake for the *manual* onboarding path: the user
/// types a host/port, probes it with [FakeBackendService.tryConnect], then logs
/// in from the "Backend Found" card. No HTTP, secure storage or shared
/// preferences is touched — every platform-facing member is overridden.
class FakeBackendService extends BackendConnectionService {
  bool tryConnectResult = true;
  String? loginToken;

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

  static final _info = BackendInfo(
    message: 'Cognithor',
    status: 'ok',
    version: '1.2.3',
    timestamp: '2026-01-01T00:00:00Z',
  );

  @override
  Future<String?> autoDetect() async {
    // ConnectContent must not auto-detect when an initial URL is supplied.
    throw StateError('autoDetect must not be called on the manual path');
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
      backendInfoOverride = _info;
      tokenOverride = 'connected-token';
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

  String? tokenOverride;

  @override
  String? get error => errorOverride;

  String? errorOverride;
}

void main() {
  late FakeBackendService backend;
  late ApiClient apiClient;
  late String initialBaseUrl;
  const url = 'http://192.168.1.10:4464';

  setUp(() {
    backend = FakeBackendService();
    apiClient = ApiClient();
    initialBaseUrl = apiClient.baseUrl;
  });

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == label,
      );

  /// Pumps the manual-entry form with a saved (unreachable) URL so host/port
  /// are prefilled and auto-detect is skipped. The password field starts empty.
  Future<void> pumpManualEntry(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectContent(
            backendService: backend,
            apiClient: apiClient,
            onConnected: () => backend.connectedCalls++,
            initialUrl: url,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// Taps "Test Connection" and lets the fake probe settle.
  Future<void> probe(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// Types a password into the "Backend Found" card and taps Login.
  Future<void> login(WidgetTester tester, String password) async {
    await tester.enterText(fieldByLabel('Password'), password);
    await tester.tap(find.widgetWithText(FilledButton, 'Login'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  group('manual Test Connection -> Login hand-off', () {
    testWidgets('a credential-less probe shows the found card but persists '
        'nothing and never reports connected', (tester) async {
      await pumpManualEntry(tester);
      expect(find.text('Manual Entry'), findsOneWidget);

      await probe(tester);

      // With the password blank, _testConnection builds `creds == null`: the
      // probe is unauthenticated and only the in-memory detected URL is set.
      expect(backend.tryConnectCalls, 1);
      expect(backend.lastTryUrl, url);
      expect(backend.lastTryUsername, isNull);
      expect(backend.lastTryPassword, isNull);
      expect(find.text('Backend Found'), findsOneWidget);
      expect(find.text(url), findsOneWidget);

      // None of the four persistence side-effects of the credentials branch
      // may fire on a probe-only success.
      expect(backend.savedUrls, isEmpty);
      expect(backend.savedCredentials, isEmpty);
      expect(backend.setTokens, isEmpty);
      expect(apiClient.token, isNull);
      // The parent (MyApp._onConnected) owns baseUrl; ConnectContent leaves it
      // untouched on the credential-less branch.
      expect(apiClient.baseUrl, initialBaseUrl);
      expect(backend.connectedCalls, 0);
      expect(backend.loginCalls, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Login after a credential-less probe persists the token and '
        'the probed URL and completes onboarding', (tester) async {
      backend.loginToken = 'jwt-123';
      await pumpManualEntry(tester);
      await probe(tester);
      expect(find.text('Backend Found'), findsOneWidget);
      expect(backend.savedUrls, isEmpty);

      await login(tester, 'secret');

      // Login uses the detected URL from the earlier probe (not the initial
      // route argument) and the default "admin" username.
      expect(backend.loginCalls, 1);
      expect(backend.lastLoginUsername, 'admin');
      expect(backend.lastLoginPassword, 'secret');
      expect(backend.setTokens, ['jwt-123']);
      expect(backend.savedCredentials, [('admin', 'secret')]);
      expect(backend.savedUrls, [url]);
      expect(apiClient.token, 'jwt-123');
      expect(backend.connectedCalls, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a failed Login after a credential-less probe leaves no '
        'partial persistence and keeps the found card', (tester) async {
      backend.loginToken = null;
      await pumpManualEntry(tester);
      await probe(tester);
      expect(find.text('Backend Found'), findsOneWidget);

      await login(tester, 'wrong');

      // The probe succeeded but authentication did not: nothing is saved and
      // the user stays on the card with the Login button available to retry.
      expect(backend.loginCalls, 1);
      expect(backend.setTokens, isEmpty);
      expect(backend.savedCredentials, isEmpty);
      expect(backend.savedUrls, isEmpty);
      expect(apiClient.token, isNull);
      expect(backend.connectedCalls, 0);
      expect(find.text('Backend Found'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Login'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
