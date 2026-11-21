import 'dart:convert';

import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Locks three onboarding connect-screen behaviours that have no assertion in
/// the existing suite:
///
///  * a URL without an explicit port inherits its scheme's default port from
///    [Uri.parse] (80 for http, 443 for https) before `_buildUrl` re-emits it;
///  * the "Backend Found" card renders all four `BackendInfo` rows, not just
///    the Version row asserted in `connect_screen_test.dart`;
///  * toggling "Paste Passkey" off hides its field/Apply button but retains the
///    controller's text when the field is shown again.
///
/// Every platform- and network-touching member of [BackendConnectionService]
/// is faked, so no HTTP, secure storage or shared preference is read.
class _FakeBackend extends BackendConnectionService {
  BackendInfo? info;
  bool connectResult = true;
  String? loginToken;

  int autoDetectCalls = 0;
  int tryConnectCalls = 0;
  int connectedCalls = 0;

  final List<(String, String?, String?)> tries = [];
  final List<String> savedUrls = [];
  final List<(String, String)> savedCredentials = [];
  final List<String?> setTokens = [];
  String? _token;

  @override
  Future<String?> autoDetect() async {
    autoDetectCalls++;
    return null; // hermetic: no real common-port probing
  }

  @override
  Future<bool> tryConnect(
    String url, {
    String? username,
    String? password,
  }) async {
    tryConnectCalls++;
    tries.add((url, username, password));
    if (connectResult) _token = 'connect-token';
    return connectResult;
  }

  @override
  Future<String?> login(String username, String password) async => loginToken;

  @override
  Future<void> saveUrl(String url) async => savedUrls.add(url);

  @override
  Future<void> saveCredentials(String username, String password) async =>
      savedCredentials.add((username, password));

  @override
  void setToken(String? token) {
    setTokens.add(token);
    _token = token;
  }

  @override
  BackendInfo? get backendInfo => info;

  @override
  String? get token => _token;

  @override
  String? get error => connectResult ? null : 'probe failed';
}

void main() {
  late _FakeBackend backend;
  late ApiClient apiClient;
  late int connectedCalls;

  setUp(() {
    backend = _FakeBackend()
      ..info = BackendInfo(
        message: 'My Node',
        status: 'healthy',
        version: '9.8.7',
        timestamp: '2026-02-03 04:05:06',
      );
    apiClient = ApiClient();
    connectedCalls = 0;
  });

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == label,
      );

  /// A Row whose two Text children pair [label] with [value]; catches a
  /// regression that swaps which BackendInfo field feeds which row.
  Finder infoRow(String label, String value) => find.byWidgetPredicate(
        (widget) =>
            widget is Row &&
            widget.children.any((c) => c is Text && c.data == label) &&
            widget.children.any((c) => c is Text && c.data == value),
      );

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

  /// Pops the pushed QrScannerScreen route with [result] before it builds —
  /// no camera/platform channel is involved.
  Future<void> simulateScan(WidgetTester tester, String result) async {
    await tester.tap(find.widgetWithText(TextButton, 'Scan with Camera'));
    final navigator = Navigator.of(tester.element(find.byType(ConnectContent)));
    navigator.pop(result);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> togglePasskey(WidgetTester tester) async {
    final button = find.widgetWithText(TextButton, 'Paste Passkey');
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await tester.pump();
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

  group('portless URLs inherit the scheme default port', () {
    testWidgets('a portless initial URL prefills port 80 and probes http://host:80',
        (tester) async {
      await pumpConnect(tester, initialUrl: 'http://cognithor.local');

      expect(backend.autoDetectCalls, 0);
      expect(
        tester.widget<TextField>(fieldByLabel('IP / Host')).controller!.text,
        'cognithor.local',
      );
      // Uri.parse('http://host').port is 80; initState writes that into the
      // Port field, so _buildUrl probes an explicit :80 rather than a bare host.
      expect(
        tester.widget<TextField>(fieldByLabel('Port')).controller!.text,
        '80',
      );
      expect(
        find.text('Could not reach http://cognithor.local'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(backend.tries, [('http://cognithor.local:80', null, null)]);
    });

    testWidgets('a portless https QR is downgraded to http on port 443',
        (tester) async {
      await pumpConnect(tester);
      expect(find.text('Manual Entry'), findsOneWidget);

      await simulateScan(tester, 'https://cognithor.local');

      // _processQrText accepts https but keeps Uri's default port (443), while
      // _buildUrl always emits http:// — so the probe targets :443 over http.
      expect(backend.tries, [('http://cognithor.local:443', null, null)]);
      expect(backend.tryConnectCalls, 1);
      expect(find.text('http://cognithor.local:443'), findsOneWidget);
      expect(find.text('https://cognithor.local'), findsNothing);
    });
  });

  group('connected card info rows', () {
    testWidgets('renders Name, Version, Status and Time from BackendInfo',
        (tester) async {
      await pumpConnect(tester, initialUrl: 'http://localhost:4464');
      await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Backend Found'), findsOneWidget);
      expect(find.text('http://localhost:4464'), findsOneWidget);

      // Distinct values plus label/value pairing catch a swapped field mapping.
      expect(infoRow('Name', 'My Node'), findsOneWidget);
      expect(infoRow('Version', '9.8.7'), findsOneWidget);
      expect(infoRow('Status', 'healthy'), findsOneWidget);
      expect(infoRow('Time', '2026-02-03 04:05:06'), findsOneWidget);
    });
  });

  group('Paste Passkey toggle', () {
    testWidgets('hides the field on a second tap and retains its text on reopen',
        (tester) async {
      await pumpConnect(tester, initialUrl: 'http://unreachable.invalid:1');

      final field = fieldByLabel('Paste passkey here');
      final apply = find.widgetWithText(OutlinedButton, 'Apply Passkey');
      expect(field, findsNothing);
      expect(apply, findsNothing);

      await togglePasskey(tester);
      expect(field, findsOneWidget);
      expect(apply, findsOneWidget);

      final typed = makePasskey(
        host: '10.9.8.7',
        port: 4464,
        username: 'retained',
        password: 'pw',
      );
      await tester.enterText(field, typed);

      await togglePasskey(tester);
      expect(field, findsNothing);
      expect(apply, findsNothing);

      await togglePasskey(tester);
      expect(field, findsOneWidget);
      expect(apply, findsOneWidget);
      expect(
        tester.widget<TextField>(field).controller!.text,
        typed,
      );

      // Applying after the hide/show round-trip uses the retained controller
      // text, not a freshly-built empty one, and still completes onboarding.
      final applyButton = find.widgetWithText(OutlinedButton, 'Apply Passkey');
      await tester.ensureVisible(applyButton);
      await tester.pump();
      await tester.tap(applyButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(backend.tries, [('http://10.9.8.7:4464', 'retained', 'pw')]);
      expect(backend.savedUrls, ['http://10.9.8.7:4464']);
      expect(find.text('Passkey loaded'), findsOneWidget);
      expect(connectedCalls, 1);
    });
  });
}
