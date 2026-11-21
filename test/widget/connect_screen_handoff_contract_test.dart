import 'dart:convert';
import 'dart:typed_data';

import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Locks the hand-off contract between [ConnectContent], the backend service
/// and the shared [ApiClient] — three precise behaviours the existing
/// connect-screen suite exercises but never asserts:
///
///  * a successful **manual Login** persists the token/credentials/URL and
///    installs the token on the client, but deliberately leaves `baseUrl`
///    alone — the parent (`MyApp._onConnected`) owns baseUrl. A regression that
///    "helpfully" calls `setBaseUrl` from `_login` would silently duplicate
///    that responsibility, so lock the layering boundary here.
///  * the credentialed **passkey probe** fully configures the shared client
///    (baseUrl *and* token, with the token sourced from the service) *before*
///    `onConnected` fires, in a fixed order. Any consumer inspecting the client
///    inside the callback must see a ready client.
///  * the probe's credential guard requires **both** username and password: a
///    passkey carrying a password but no username probes unauthenticated and
///    shows the found card without persisting anything or handing off.
///
/// Every platform- and network-touching member is faked/hand-rolled, so no
/// HTTP, secure storage, shared preferences or channel is used.
class _HandoffBackend extends BackendConnectionService {
  _HandoffBackend(this.events);

  /// Shared append-only log with [_LoggingApiClient] and the `onConnected`
  /// callback so the exact side-effect order can be asserted.
  final List<String> events;

  bool connectSucceeds = true;
  String? loginToken;

  final List<(String, String?, String?)> tries = [];
  final List<String> savedUrls = [];
  final List<(String, String)> savedCredentials = [];
  final List<String?> setTokens = [];
  int loginCalls = 0;

  String? _token;
  String? errorOverride;

  static final _info = BackendInfo(
    message: 'Cognithor',
    status: 'ok',
    version: '1.2.3',
    timestamp: '2026-01-01T00:00:00Z',
  );

  @override
  Future<String?> autoDetect() async =>
      throw StateError('autoDetect must not run when initialUrl is supplied');

  @override
  Future<bool> tryConnect(
    String url, {
    String? username,
    String? password,
  }) async {
    tries.add((url, username, password));
    if (connectSucceeds) {
      _token = 'connect-token';
      errorOverride = null;
    } else {
      _token = null;
      errorOverride = 'probe failed';
    }
    return connectSucceeds;
  }

  @override
  Future<String?> login(String username, String password) async {
    loginCalls++;
    return loginToken;
  }

  @override
  Future<void> saveUrl(String url) async {
    events.add('backend.saveUrl');
    savedUrls.add(url);
  }

  @override
  Future<void> saveCredentials(String username, String password) async {
    events.add('backend.saveCredentials');
    savedCredentials.add((username, password));
  }

  @override
  void setToken(String? token) {
    events.add('backend.setToken');
    setTokens.add(token);
    _token = token;
  }

  @override
  BackendInfo? get backendInfo => connectSucceeds ? _info : null;

  @override
  String? get token => _token;

  @override
  String? get error => errorOverride;
}

/// Records when the app actually reconfigures the shared client, so the
/// callback-time snapshot and ordering can be observed.
class _LoggingApiClient extends ApiClient {
  _LoggingApiClient(this.events);

  final List<String> events;

  @override
  void setBaseUrl(String url) {
    events.add('api.setBaseUrl');
    super.setBaseUrl(url);
  }

  @override
  void setToken(String? token) {
    events.add('api.setToken');
    super.setToken(token);
  }
}

void main() {
  late _HandoffBackend backend;
  late List<String> events;
  late ApiClient apiClient;
  late String initialBaseUrl;
  late int connectedCalls;

  setUp(() {
    events = <String>[];
    backend = _HandoffBackend(events);
    apiClient = ApiClient();
    initialBaseUrl = apiClient.baseUrl;
    connectedCalls = 0;
  });

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == label,
      );

  Future<void> pumpConnect(
    WidgetTester tester, {
    required VoidCallback onConnected,
    ApiClient? client,
    String initialUrl = 'http://unreachable.invalid:1',
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectContent(
            backendService: backend,
            apiClient: client ?? apiClient,
            onConnected: onConnected,
            initialUrl: initialUrl,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> applyPasskey(WidgetTester tester, Map<String, dynamic> json) async {
    final encoded = base64.encode(utf8.encode(jsonEncode(json)));
    await tester.tap(find.widgetWithText(TextButton, 'Paste Passkey'));
    await tester.pump();
    await tester.enterText(fieldByLabel('Paste passkey here'), encoded);
    final applyButton = find.widgetWithText(OutlinedButton, 'Apply Passkey');
    await tester.ensureVisible(applyButton);
    await tester.pump();
    await tester.tap(applyButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  group('manual Login hand-off', () {
    testWidgets('Login installs the token but leaves baseUrl for the parent',
        (tester) async {
      backend.loginToken = 'jwt-123';
      const url = 'http://192.168.5.7:9001';
      await pumpConnect(
        tester,
        onConnected: () => connectedCalls++,
        initialUrl: url,
      );

      // A credential-less probe discovers the backend without persisting.
      await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Backend Found'), findsOneWidget);
      expect(apiClient.baseUrl, initialBaseUrl);

      await tester.enterText(fieldByLabel('Password'), 'secret');
      await tester.tap(find.widgetWithText(FilledButton, 'Login'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // The service records the session and the shared client gets the token
      // (and its derived key) — but baseUrl is *not* touched by ConnectContent.
      expect(backend.loginCalls, 1);
      expect(backend.setTokens, ['jwt-123']);
      expect(backend.savedCredentials, [('admin', 'secret')]);
      expect(backend.savedUrls, [url]);
      expect(apiClient.token, 'jwt-123');
      expect(apiClient.derivedKey, EncryptionService.deriveKey('jwt-123'));
      expect(apiClient.baseUrl, initialBaseUrl);
      expect(apiClient.baseUrl, isNot(url));
      expect(connectedCalls, 1);
      expect(tester.takeException(), isNull);
    });
  });

  group('credentialed passkey probe hand-off', () {
    testWidgets('the shared client is ready before onConnected, in order',
        (tester) async {
      final loggingApi = _LoggingApiClient(events);
      const url = 'http://10.9.8.7:4464';

      String? snapshotBaseUrl;
      String? snapshotToken;
      Uint8List? snapshotKey;

      await pumpConnect(
        tester,
        client: loggingApi,
        onConnected: () {
          events.add('onConnected');
          connectedCalls++;
          snapshotBaseUrl = loggingApi.baseUrl;
          snapshotToken = loggingApi.token;
          snapshotKey = loggingApi.derivedKey;
        },
      );

      await applyPasskey(tester, {
        'host': '10.9.8.7',
        'port': 4464,
        'username': 'admin',
        'password': 'pw',
      });

      expect(backend.tries, [
        (url, 'admin', 'pw'),
      ]);
      expect(find.text('Backend Found'), findsOneWidget);

      // The credentialed probe persists the session, then fully configures the
      // client, then hands off — never the other way around.
      expect(events, [
        'backend.saveUrl',
        'backend.saveCredentials',
        'api.setBaseUrl',
        'api.setToken',
        'onConnected',
      ]);
      expect(backend.savedUrls, [url]);
      expect(backend.savedCredentials, [('admin', 'pw')]);
      expect(connectedCalls, 1);

      // Inside the callback the client already carries the probed URL and the
      // token from the service (not the credentials), with its AES key derived.
      expect(snapshotBaseUrl, url);
      expect(snapshotToken, backend.token);
      expect(snapshotToken, 'connect-token');
      expect(snapshotKey, EncryptionService.deriveKey('connect-token'));
      expect(loggingApi.baseUrl, url);
      expect(loggingApi.token, 'connect-token');
      expect(tester.takeException(), isNull);
    });
  });

  group('probe credential guard', () {
    testWidgets('a passkey with a blank username probes unauthenticated and '
        'hands off nothing', (tester) async {
      await pumpConnect(
        tester,
        onConnected: () => connectedCalls++,
      );

      await applyPasskey(tester, {
        'host': '10.2.3.4',
        'port': 4464,
        'username': '',
        'password': 'pw',
      });

      // Both fields are required for `creds`; with the username empty the
      // probe goes out with (null, null) even though a password was supplied.
      expect(backend.tries, [
        ('http://10.2.3.4:4464', null, null),
      ]);
      expect(find.text('Backend Found'), findsOneWidget);
      expect(find.text('Passkey loaded'), findsOneWidget);

      // An unauthenticated success only sets the in-memory detected URL: no
      // session is persisted, the client is untouched and onboarding is not
      // completed. The user must still log in from the found card.
      expect(backend.savedUrls, isEmpty);
      expect(backend.savedCredentials, isEmpty);
      expect(backend.setTokens, isEmpty);
      expect(apiClient.baseUrl, initialBaseUrl);
      expect(apiClient.token, isNull);
      expect(apiClient.derivedKey, isNull);
      expect(connectedCalls, 0);
      expect(find.widgetWithText(FilledButton, 'Login'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
