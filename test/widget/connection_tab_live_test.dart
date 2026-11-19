import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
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
  Future<bool> tryConnect(
    String url, {
    String? username,
    String? password,
  }) async {
    tryConnectCalls++;
    lastTryUrl = url;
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
            onDisconnect: () => disconnects++,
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

      await pumpConnection(tester);
      expect(backend.monitorStarts, 1);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Reconnect'));
      await tester.pumpAndSettle();
      // Reconnect screen is manual entry (initialUrl is non-null); the
      // embedded credentials arrive via a passkey, not a password field.
      expect(find.text('Manual Entry'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Paste Passkey'));
      await tester.pumpAndSettle();
      await tester.enterText(fieldByLabel('Paste passkey here'), passkey());
      await tapApplyPasskey(tester);
      await pumpSettled(tester);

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

      await tester.tap(find.widgetWithText(OutlinedButton, 'Reconnect'));
      await pumpSettled(tester);
      await tester.tap(find.byType(BackButton));
      await pumpAndSettleSafe(tester);

      expect(backend.tryConnectCalls, 0);
      expect(backend.monitorStarts, 1);
      expect(backend.savedUrls, isEmpty);
      expect(apiClient.setBaseUrls, isEmpty);
      expect(apiClient.setTokens, isEmpty);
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
