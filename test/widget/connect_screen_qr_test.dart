import 'dart:convert';

import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The onboarding QR paths (camera result handling) had zero coverage. These
/// tests simulate the QrScannerScreen route returning a scan result by popping
/// that route *before it builds* — so no camera/platform channel is involved —
/// and assert the resulting connect behavior through a hand fake.
class _FakeBackend extends BackendConnectionService {
  bool connectResult = true;
  String? tokenToReturn = 'qr-token';
  String? loginTokenToReturn = 'login-jwt';

  final List<(String, String?, String?)> tries = [];
  final List<String> savedUrls = [];
  final List<(String, String)> savedCredentials = [];
  final List<String?> setTokens = [];

  String? _token;

  @override
  Future<String?> autoDetect() async => null; // hermetic: no port probes

  @override
  Future<bool> tryConnect(
    String url, {
    String? username,
    String? password,
  }) async {
    tries.add((url, username, password));
    if (connectResult) _token = tokenToReturn;
    return connectResult;
  }

  @override
  Future<String?> login(String username, String password) async =>
      loginTokenToReturn;

  @override
  BackendInfo? get backendInfo => BackendInfo(
        message: 'Cognithor',
        status: 'ok',
        version: '1.0',
        timestamp: 'now',
      );

  @override
  String? get token => _token;

  @override
  String? get error => connectResult ? null : 'connect failed';

  @override
  void setToken(String? value) {
    setTokens.add(value);
    _token = value;
  }

  @override
  Future<void> saveUrl(String url) async => savedUrls.add(url);

  @override
  Future<void> saveCredentials(String username, String password) async =>
      savedCredentials.add((username, password));
}

void main() {
  late _FakeBackend backend;
  late ApiClient apiClient;
  late int connectedCalls;

  setUp(() {
    backend = _FakeBackend();
    apiClient = ApiClient();
    connectedCalls = 0;
  });

  Future<void> pumpConnect(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectContent(
            backendService: backend,
            apiClient: apiClient,
            onConnected: () => connectedCalls++,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// Taps "Scan with Camera", then pops the pushed QrScannerScreen route with
  /// [result] before the route builds — no camera plugin is ever touched.
  Future<void> simulateScan(WidgetTester tester, String? result) async {
    await tester.tap(find.widgetWithText(TextButton, 'Scan with Camera'));
    final navigator = Navigator.of(tester.element(find.byType(ConnectContent)));
    navigator.pop(result);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  String passkey({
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

  testWidgets('a scanned URL detects the backend, then login completes it',
      (tester) async {
    await pumpConnect(tester);

    await simulateScan(tester, 'http://192.168.5.7:9001');

    // A URL QR carries only an address: it connects to detect the backend but
    // (with no credentials) stops at the "Backend Found" card. The user must
    // still log in before onboarding completes.
    const url = 'http://192.168.5.7:9001';
    expect(backend.tries, [(url, null, null)]);
    expect(find.text('Backend Found'), findsOneWidget);
    expect(backend.savedUrls, isEmpty);
    expect(backend.savedCredentials, isEmpty);
    expect(connectedCalls, 0);

    final password = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == 'Password',
    );
    await tester.enterText(password, 'pw');
    await tester.tap(find.widgetWithText(FilledButton, 'Login'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(backend.savedUrls, [url]);
    expect(backend.savedCredentials, [('admin', 'pw')]);
    expect(backend.setTokens, ['login-jwt']);
    expect(apiClient.token, 'login-jwt');
    expect(connectedCalls, 1);
  });

  testWidgets('a scanned https URL is probed over http and drives the found '
      'card', (tester) async {
    await pumpConnect(tester);

    await simulateScan(tester, 'https://10.0.0.5:8443');

    // _processQrText accepts an https:// QR, but _buildUrl always emits http://.
    // The probe and the "Backend Found" card therefore both carry the
    // downgraded URL; the scanned https string is never used as-is.
    expect(backend.tries, [('http://10.0.0.5:8443', null, null)]);
    expect(find.text('Backend Found'), findsOneWidget);
    expect(find.text('http://10.0.0.5:8443'), findsOneWidget);
    expect(find.text('https://10.0.0.5:8443'), findsNothing);
    expect(connectedCalls, 0);
  });

  testWidgets('a scanned passkey connects with its embedded credentials',
      (tester) async {
    await pumpConnect(tester);

    await simulateScan(
      tester,
      passkey(
        host: '10.0.0.2',
        port: 4464,
        username: 'scanner',
        password: 'pw',
      ),
    );

    expect(backend.tries, [
      ('http://10.0.0.2:4464', 'scanner', 'pw'),
    ]);
    expect(backend.savedUrls, ['http://10.0.0.2:4464']);
    expect(backend.savedCredentials, [('scanner', 'pw')]);
    expect(connectedCalls, 1);
    expect(find.text('Passkey loaded'), findsOneWidget);
  });

  testWidgets('an unrecognised scan shows an error and never connects',
      (tester) async {
    await pumpConnect(tester);

    await simulateScan(tester, 'not a url or passkey');

    expect(
      find.text('Scanned QR does not contain a valid URL or passkey'),
      findsOneWidget,
    );
    expect(backend.tries, isEmpty);
    expect(backend.savedUrls, isEmpty);
    expect(connectedCalls, 0);
  });

  testWidgets('cancelling the scanner does nothing', (tester) async {
    await pumpConnect(tester);

    await simulateScan(tester, null);

    expect(backend.tries, isEmpty);
    expect(backend.savedUrls, isEmpty);
    expect(connectedCalls, 0);
    expect(find.text('Manual Entry'), findsOneWidget);
  });
}
