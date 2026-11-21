import 'dart:async';
import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/settings_service.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/settings/tabs/connection_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Hermetic backend fake for the live/reconnect paths of [ConnectionTab].
///
/// Every platform- or network-touching member is overridden: monitoring is a
/// counter, connection state is injected directly, and `notifyListeners()`
/// (inherited from [ChangeNotifier]) drives the widget's service listener
/// without a socket, secure storage or shared preferences.
class LiveConnectionBackend extends BackendConnectionService {
  bool connected = false;
  BackendInfo? info;
  String? url;
  String? err;
  String? tokenValue;

  int monitorStarts = 0;
  int monitorStops = 0;
  int tryConnectCalls = 0;
  String? lastTryUrl;
  final List<String> savedUrls = [];

  /// Credentials the reconnect screen's automatic probe picks up, modelling
  /// the login saved to secure storage on the original sign-in.
  String? savedUsername;
  String? savedPassword;

  /// Gates the next tryConnect when set, so a test can leave the reconnect
  /// route while its automatic probe is still in flight.
  Completer<void>? tryConnectGate;

  /// Flip to false to drive the rejected-reconnect path. `url` is left
  /// untouched here so these tests isolate ConnectionTab's `onConnected`
  /// callback contract (what a *committed* reconnect reconfigures). The real
  /// service's candidate-URL mutation on failure is locked separately in
  /// `test/unit/backend_service_rejected_reconnect_url_test.dart`.
  bool connectOk = true;
  String? rejectMessage = 'Connection failed';

  @override
  bool get isConnected => connected;

  @override
  BackendInfo? get backendInfo => info;

  @override
  String? get currentUrl => url;

  @override
  String? get error => err;

  @override
  String? get token => tokenValue;

  @override
  void startMonitoring() => monitorStarts++;

  @override
  void stopMonitoring() => monitorStops++;

  @override
  Future<void> saveUrl(String url) async => savedUrls.add(url);

  @override
  void setToken(String? token) => tokenValue = token;

  @override
  Future<String?> autoDetect() async => null;

  @override
  Future<(String?, String?)> loadCredentials() async =>
      (savedUsername, savedPassword);

  @override
  Future<void> saveCredentials(String username, String password) async {}

  @override
  Future<bool> tryConnect(
    String url, {
    String? username,
    String? password,
  }) async {
    tryConnectCalls++;
    lastTryUrl = url;
    final gate = tryConnectGate;
    if (gate != null) await gate.future;
    if (!connectOk) {
      err = rejectMessage;
      return false;
    }
    info = kInfo;
    tokenValue ??= 'connected-token';
    err = null;
    return true;
  }

  static BackendInfo get kInfo => BackendInfo(
        message: 'Cognithor',
        status: 'ok',
        version: '1.2.3',
        timestamp: '2026-01-01T00:00:00Z',
      );
}

/// Records ApiClient mutations made by the reconnect screen and by
/// ConnectionTab's `onConnected` callback, while keeping real client behavior.
class RecordingApiClient extends ApiClient {
  final List<String?> setTokens = [];
  final List<String> setBaseUrls = [];

  @override
  void setToken(String? token) {
    setTokens.add(token);
    super.setToken(token);
  }

  @override
  void setBaseUrl(String url) {
    setBaseUrls.add(url);
    super.setBaseUrl(url);
  }
}

void main() {
  late FakeHttp fake;
  late RecordingApiClient apiClient;
  late LiveConnectionBackend backend;
  late int disconnects;

  setUp(() {
    fake = FakeHttp();
    apiClient = RecordingApiClient();
    backend = LiveConnectionBackend();
    disconnects = 0;
  });

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.labelText == label,
      );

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

  String passkey() =>
      makePasskey(host: '10.0.0.2', port: 4464, username: 'admin', password: 's3cret');

  Future<void> tapApplyPasskey(WidgetTester tester) async {
    final finder = find.widgetWithText(OutlinedButton, 'Apply Passkey');
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
  }

  /// Captures writes to the platform clipboard channel for the duration of the
  /// test. Returning null for every method keeps other platform calls benign.
  List<MethodCall> mockClipboard(WidgetTester tester) {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    return calls;
  }

  Future<void> pumpConnection(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectionTab(
            apiClient: apiClient,
            backendService: backend,
            settingsService: SettingsService(apiClient),
            onDisconnect: () => disconnects++,
            onOpenSecurity: () {},
          ),
        ),
      ),
    );
    await pumpSettled(tester);
  }

  Future<void> connectWithPasskey(WidgetTester tester) async {
    backend.connected = true;
    backend.url = 'http://10.0.0.2:4464';
    backend.info = LiveConnectionBackend.kInfo;
    fake.jsonGet('/onboarding/passkey', {'passkey': passkey()});
    await withFakeHttp(fake, () async {
      await pumpConnection(tester);
    });
  }

  group('ConnectionTab live service state', () {
    testWidgets('notifying connected fetches the passkey again and refreshes it',
        (tester) async {
      backend.connected = true;
      backend.url = 'http://10.0.0.2:4464';
      backend.info = LiveConnectionBackend.kInfo;
      fake.jsonGet('/onboarding/passkey', {
        'passkey': makePasskey(
          host: '10.0.0.2',
          port: 4464,
          username: 'admin',
          password: 's3cret',
        ),
      });
      await withFakeHttp(fake, () async {
        await pumpConnection(tester);
      });
      expect(fake.callCount('GET', '/onboarding/passkey'), 1);
      expect(find.text('admin'), findsOneWidget);

      // The backend pushes a new passkey (e.g. after rotation) without the
      // widget being rebuilt from scratch.
      fake.jsonGet('/onboarding/passkey', {
        'passkey': makePasskey(
          host: '10.0.0.2',
          port: 4464,
          username: 'rotated-user',
          password: 'rotated-pw',
        ),
      });
      await withFakeHttp(fake, () async {
        backend.notifyListeners();
        await pumpSettled(tester);
      });

      expect(fake.callCount('GET', '/onboarding/passkey'), 2);
      expect(find.text('rotated-user'), findsOneWidget);
      expect(find.text('admin'), findsNothing);
    });

    testWidgets('notifying disconnected clears the passkey and connection card',
        (tester) async {
      await connectWithPasskey(tester);
      expect(find.text('admin'), findsOneWidget);

      backend.connected = false;
      backend.notifyListeners();
      await pumpSettled(tester);

      expect(find.text('Disconnected'), findsOneWidget);
      expect(find.text('Connection Info'), findsNothing);
      expect(find.text('admin'), findsNothing);
      expect(find.text('Copy Passkey'), findsNothing);
    });
  });

  group('ConnectionTab reconnect', () {
    testWidgets('a completed reconnect copies URL/token, saves and restarts '
        'monitoring', (tester) async {
      backend.url = 'http://10.0.0.2:4464';
      backend.info = LiveConnectionBackend.kInfo;
      backend.tokenValue = 'tok-reconnect';
      // The saved login lets the reconnect screen's automatic probe finish
      // the authenticated hand-off with no manual steps.
      backend.savedUsername = 'admin';
      backend.savedPassword = 's3cret';

      await pumpConnection(tester);
      expect(backend.monitorStarts, 1);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Reconnect'));
      await tester.pumpAndSettle();

      expect(backend.tryConnectCalls, 1);
      expect(backend.lastTryUrl, 'http://10.0.0.2:4464');
      // Both the ConnectContent and ConnectionTab's onConnected callback
      // apply the winning URL/token exactly once each.
      expect(apiClient.setBaseUrls, [
        'http://10.0.0.2:4464',
        'http://10.0.0.2:4464',
      ]);
      expect(apiClient.setTokens, ['tok-reconnect', 'tok-reconnect']);
      expect(backend.savedUrls, [
        'http://10.0.0.2:4464',
        'http://10.0.0.2:4464',
      ]);
      expect(backend.monitorStarts, 2);

      // The reconnect route was popped; we are back on ConnectionTab.
      expect(find.text('Manual Entry'), findsNothing);
      expect(find.text('Disconnected'), findsOneWidget);
    });

    testWidgets('cancelling reconnect leaves connection state untouched',
        (tester) async {
      backend.url = 'http://10.0.0.2:4464';
      await pumpConnection(tester);

      // Hold the automatic probe open so the route can be left mid-attempt.
      final gate = Completer<void>();
      backend.tryConnectGate = gate;
      await tester.tap(find.widgetWithText(OutlinedButton, 'Reconnect'));
      await pumpSettled(tester);
      await tester.tap(find.byType(BackButton));
      await pumpAndSettleSafe(tester);
      gate.complete();
      await pumpSettled(tester);

      // The probe started (opening Reconnect always probes) but its success
      // landed after the route was gone, so nothing was committed.
      expect(backend.tryConnectCalls, 1);
      expect(backend.monitorStarts, 1);
      expect(backend.savedUrls, isEmpty);
      expect(apiClient.setBaseUrls, isEmpty);
      expect(apiClient.setTokens, isEmpty);
      expect(find.text('Disconnected'), findsOneWidget);
    });
  });

  /// A reconnect that the backend rejects is a real, reachable state: the
  /// candidate is refused and no new session is committed. The success/cancel
  /// cases above never drive it, so a regression in the
  /// failure branch could silently reconfigure the ApiClient (or pop the
  /// route) on a connection that never happened. These tests lock the
  /// observable contract at the ConnectionTab boundary: the backend's error is
  /// surfaced, nothing is committed, and the same screen can retry into a
  /// successful reconnect.
  group('ConnectionTab rejected reconnect and retry', () {
    Future<void> startRejectedReconnect(WidgetTester tester) async {
      backend.url = 'http://10.0.0.2:4464';
      backend.info = LiveConnectionBackend.kInfo;
      backend.tokenValue = 'tok-existing';
      backend.connectOk = false;
      backend.rejectMessage = 'backend refused the candidate';
      // The saved login makes the automatic probe authenticated, like a real
      // reconnect; the backend still refuses it.
      backend.savedUsername = 'admin';
      backend.savedPassword = 's3cret';

      await pumpConnection(tester);
      expect(backend.monitorStarts, 1);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Reconnect'));
      await tester.pumpAndSettle();
      // The refused automatic probe leaves the manual form up with the
      // backend's error; a passkey is the retry path from here.
      expect(backend.tryConnectCalls, 1);
      expect(find.text('Manual Entry'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Paste Passkey'));
      await tester.pumpAndSettle();
      await tester.enterText(fieldByLabel('Paste passkey here'), passkey());
      await tapApplyPasskey(tester);
      await pumpSettled(tester);
    }

    testWidgets('a rejected reconnect surfaces the backend error and commits '
        'no URL, token, save or monitoring change', (tester) async {
      await startRejectedReconnect(tester);

      // The automatic probe plus the passkey retry both reached the backend.
      expect(backend.tryConnectCalls, 2);
      expect(backend.lastTryUrl, 'http://10.0.0.2:4464');
      expect(find.text('backend refused the candidate'), findsOneWidget);

      // onConnected never fires: the live client and service keep the old
      // session's URL/token, nothing is persisted, monitoring is not restarted
      // and the reconnect screen stays open for another attempt.
      expect(apiClient.setBaseUrls, isEmpty);
      expect(apiClient.setTokens, isEmpty);
      expect(backend.savedUrls, isEmpty);
      expect(backend.monitorStarts, 1);
      expect(backend.tokenValue, 'tok-existing');
      expect(backend.url, 'http://10.0.0.2:4464');
      expect(find.text('Manual Entry'), findsOneWidget);
    });

    testWidgets('a rejected reconnect with no backend message shows the '
        '"Connection failed" fallback', (tester) async {
      backend.url = 'http://10.0.0.2:4464';
      backend.connectOk = false;
      backend.rejectMessage = null;

      await pumpConnection(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Reconnect'));
      await tester.pumpAndSettle();
      // The unauthenticated automatic probe fails with no message, so the
      // generic fallback is shown on the manual form.
      expect(find.text('Connection failed'), findsOneWidget);
      expect(find.text('Manual Entry'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Paste Passkey'));
      await tester.pumpAndSettle();
      await tester.enterText(fieldByLabel('Paste passkey here'), passkey());
      await tapApplyPasskey(tester);
      await pumpSettled(tester);

      expect(backend.tryConnectCalls, 2);
      expect(find.text('Connection failed'), findsOneWidget);
      expect(backend.savedUrls, isEmpty);
      expect(apiClient.setBaseUrls, isEmpty);
      expect(apiClient.setTokens, isEmpty);
    });

    testWidgets('a retry from the same reconnect screen completes once the '
        'backend accepts the candidate', (tester) async {
      await startRejectedReconnect(tester);
      expect(find.text('backend refused the candidate'), findsOneWidget);

      // The rejected passkey stays retained, so re-applying it re-issues the
      // same authenticated attempt without re-entering anything. Flipping the
      // fake models the backend coming back up.
      backend.connectOk = true;
      await tester.enterText(fieldByLabel('Paste passkey here'), passkey());
      await tapApplyPasskey(tester);
      await pumpSettled(tester);

      expect(backend.tryConnectCalls, 3);
      expect(backend.lastTryUrl, 'http://10.0.0.2:4464');
      // Both the ConnectContent and ConnectionTab's onConnected callback apply
      // the winning URL/token exactly once each, and monitoring restarts.
      expect(apiClient.setBaseUrls, [
        'http://10.0.0.2:4464',
        'http://10.0.0.2:4464',
      ]);
      // The existing token is retained across a reconnect to the same
      // backend; tryConnect does not mint a new one when one is present.
      expect(apiClient.setTokens, ['tok-existing', 'tok-existing']);
      expect(backend.savedUrls, [
        'http://10.0.0.2:4464',
        'http://10.0.0.2:4464',
      ]);
      expect(backend.monitorStarts, 2);

      // The reconnect route was popped on success; the error banner is gone.
      expect(find.text('Manual Entry'), findsNothing);
      expect(find.text('backend refused the candidate'), findsNothing);
      expect(find.text('Disconnected'), findsOneWidget);
    });
  });

  group('ConnectionTab clipboard', () {
    testWidgets('Copy writes the password and confirms via snackbar',
        (tester) async {
      await connectWithPasskey(tester);
      final clipboardCalls = mockClipboard(tester);

      final copy = find.widgetWithText(TextButton, 'Copy');
      await tester.ensureVisible(copy);
      await tester.pump();
      await tester.tap(copy);
      await tester.pumpAndSettle();

      expect(find.text('Password copied to clipboard'), findsOneWidget);
      expect(
        clipboardCalls
            .where((c) => c.method == 'Clipboard.setData')
            .map((c) => c.arguments['text']),
        contains('s3cret'),
      );
    });

    testWidgets('Copy Passkey writes the passkey and confirms via snackbar',
        (tester) async {
      await connectWithPasskey(tester);
      final clipboardCalls = mockClipboard(tester);

      final copy = find.widgetWithText(TextButton, 'Copy Passkey');
      await tester.ensureVisible(copy);
      await tester.pump();
      await tester.tap(copy);
      await tester.pumpAndSettle();

      expect(find.text('Passkey copied to clipboard'), findsOneWidget);
      expect(
        clipboardCalls
            .where((c) => c.method == 'Clipboard.setData')
            .map((c) => c.arguments['text']),
        contains(passkey()),
      );
    });
  });
}

/// Pump a few frames without getting stuck on repeating decorations: the
/// connection tab has none, but this keeps the helper consistent with the rest
/// of the suite and avoids depending on snackbar timer semantics.
Future<void> pumpAndSettleSafe(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump();
}
