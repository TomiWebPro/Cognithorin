import 'dart:async';
import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/settings_service.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/settings/tabs/connection_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Hermetic fake for the [BackendConnectionService] members ConnectionTab uses.
/// Monitoring timers are no-ops and the connection state is injected directly,
/// so no socket, secure storage or shared preferences is touched.
class FakeConnectionBackend extends BackendConnectionService {
  bool connected = false;
  BackendInfo? info;
  String? url;
  String? err;
  int monitorStarts = 0;
  int monitorStops = 0;

  @override
  bool get isConnected => connected;

  @override
  BackendInfo? get backendInfo => info;

  @override
  String? get currentUrl => url;

  @override
  String? get error => err;

  @override
  void startMonitoring() => monitorStarts++;

  @override
  void stopMonitoring() => monitorStops++;

  @override
  Future<String?> autoDetect() async => null;
}

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late FakeConnectionBackend backend;
  late int disconnects;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    backend = FakeConnectionBackend();
    disconnects = 0;
  });

  BackendInfo makeInfo() => BackendInfo(
        message: 'Cognithor',
        status: 'ok',
        version: '1.2.3',
        timestamp: '2026-01-01T00:00:00Z',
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

  group('ConnectionTab status', () {
    testWidgets('disconnected shows the stored URL and the error banner',
        (tester) async {
      backend.url = 'http://192.168.1.5:4464';
      backend.err = 'Connection lost';

      await pumpConnection(tester);

      expect(find.text('Disconnected'), findsOneWidget);
      expect(find.text('Stored URL'), findsOneWidget);
      expect(find.text('http://192.168.1.5:4464'), findsOneWidget);
      expect(find.text('Connection lost'), findsOneWidget);
      expect(find.text('Connection Info'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Reconnect'), findsOneWidget);
      expect(backend.monitorStarts, 1);
    });

    testWidgets('does not stop app-scoped monitoring when disposed', (tester) async {
      await pumpConnection(tester);
      expect(backend.monitorStarts, 1);

      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));

      // MyApp/the backend service owns the health timer. Disposing a settings
      // tab must only remove its listener, never cancel monitoring for the
      // still-authenticated app.
      expect(backend.monitorStops, 0);
    });
  });

  group('ConnectionTab passkey', () {
    testWidgets('connected renders info and decodes the passkey', (tester) async {
      backend.connected = true;
      backend.url = 'http://10.0.0.2:4464';
      backend.info = makeInfo();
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
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('Cognithor'), findsOneWidget);
      expect(find.text('1.2.3'), findsOneWidget);
      expect(find.text('10.0.0.2:4464'), findsOneWidget);
      expect(find.text('admin'), findsOneWidget);
      expect(find.text('Copy Passkey'), findsOneWidget);
      expect(find.text('Could not load passkey'), findsNothing);
    });

    testWidgets('a failed passkey fetch shows the fallback message',
        (tester) async {
      backend.connected = true;
      backend.url = 'http://10.0.0.2:4464';
      backend.info = makeInfo();
      fake.handle(
        'GET',
        '/onboarding/passkey',
        (_) async => FakeHttp.json(500, {'detail': 'no'}),
      );

      await withFakeHttp(fake, () async {
        await pumpConnection(tester);
      });

      expect(find.text('Connection Info'), findsOneWidget);
      expect(find.text('Could not load passkey'), findsOneWidget);
    });

    testWidgets('a non-base64 passkey payload shows the fallback without an '
        'exception', (tester) async {
      backend.connected = true;
      backend.url = 'http://10.0.0.2:4464';
      backend.info = makeInfo();
      fake.jsonGet('/onboarding/passkey', {'passkey': '!!!not-base64!!!'});

      await withFakeHttp(fake, () async {
        await pumpConnection(tester);
      });

      // base64.decode throws inside the inner try/catch: _passkeyString is kept
      // but no decoded map exists, so the "Could not load passkey" branch shows.
      expect(fake.callCount('GET', '/onboarding/passkey'), 1);
      expect(find.text('Connection Info'), findsOneWidget);
      expect(find.text('Could not load passkey'), findsOneWidget);
      expect(find.text('Copy Passkey'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a pending passkey fetch shows a progress bar before the info',
        (tester) async {
      backend.connected = true;
      backend.url = 'http://10.0.0.2:4464';
      backend.info = makeInfo();
      final gate = Completer<void>();
      fake.handle('GET', '/onboarding/passkey', (_) async {
        await gate.future;
        return FakeHttp.json(200, {
          'passkey': makePasskey(
            host: '10.0.0.2',
            port: 4464,
            username: 'admin',
            password: 's3cret',
          ),
        });
      });

      await withFakeHttp(fake, () async {
        await pumpConnection(tester);
      });

      expect(fake.callCount('GET', '/onboarding/passkey'), 1);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('Connection Info'), findsOneWidget);
      expect(find.text('Could not load passkey'), findsNothing);
      expect(find.text('admin'), findsNothing);

      gate.complete();
      await pumpSettled(tester);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('admin'), findsOneWidget);
      expect(find.text('10.0.0.2:4464'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('ConnectionTab disconnect', () {
    testWidgets('confirming calls onDisconnect', (tester) async {
      await pumpConnection(tester);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Disconnect'));
      await pumpSettled(tester);
      expect(find.text('Clear backend connection?'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Disconnect'));
      await pumpSettled(tester);

      expect(disconnects, 1);
    });

    testWidgets('cancelling leaves the connection untouched', (tester) async {
      await pumpConnection(tester);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Disconnect'));
      await pumpSettled(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(disconnects, 0);
      expect(find.text('Clear backend connection?'), findsNothing);
    });
  });
}
