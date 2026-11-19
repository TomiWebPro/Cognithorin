import 'package:cognithor_frontend/onboarding_screens/home_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Hermetic backend: overrides the getters [HomeContent] reads and turns off
/// the monitoring timer so navigating into Settings starts no background work.
class FakeBackend extends BackendConnectionService {
  BackendInfo? info;
  String? url;

  @override
  BackendInfo? get backendInfo => info;

  @override
  String? get currentUrl => url;

  // Keep Settings' ConnectionTab from fetching a passkey on entry.
  @override
  bool get isConnected => false;

  @override
  void startMonitoring() {}

  @override
  void stopMonitoring() {}
}

void main() {
  late FakeBackend backend;
  late ApiClient apiClient;
  late FakeHttp fake;
  late int disconnects;

  final info = BackendInfo(
    message: 'Cognithor',
    status: 'ok',
    version: '1.2.3',
    timestamp: '2026-01-01T00:00:00Z',
  );

  setUp(() {
    backend = FakeBackend()
      ..info = info
      ..url = 'http://192.168.1.10:4464';
    apiClient = ApiClient();
    fake = FakeHttp();
    disconnects = 0;
    DataCache.instance.invalidateAll();
    // Harmless responses for the loads SettingsScreen kicks off on entry.
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
    fake.jsonGet('/onboarding/passkey', <String, dynamic>{});
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeContent(
            backendService: backend,
            apiClient: apiClient,
            onDisconnect: () => disconnects++,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  group('HomeContent rendering', () {
    testWidgets('shows connected state, current URL and backend info rows',
        (tester) async {
      await pumpHome(tester);

      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('http://192.168.1.10:4464'), findsOneWidget);
      expect(find.text('Name'), findsOneWidget);
      expect(find.text('Cognithor'), findsOneWidget);
      expect(find.text('Version'), findsOneWidget);
      expect(find.text('1.2.3'), findsOneWidget);
      expect(find.text('Status'), findsOneWidget);
      expect(find.text('ok'), findsOneWidget);
      expect(find.text('Server Time'), findsOneWidget);
      expect(find.text('2026-01-01T00:00:00Z'), findsOneWidget);
    });

    testWidgets('omits the info rows when the backend reports no info',
        (tester) async {
      backend.info = null;
      await pumpHome(tester);

      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('http://192.168.1.10:4464'), findsOneWidget);
      expect(find.text('Server Time'), findsNothing);
      expect(find.text('Version'), findsNothing);
    });

    testWidgets('renders without crashing when the URL is unset',
        (tester) async {
      backend.url = null;
      backend.info = null;
      await pumpHome(tester);

      expect(find.text('Connected'), findsOneWidget);
      expect(find.byTooltip('Settings'), findsOneWidget);
      expect(find.byTooltip('Disconnect'), findsOneWidget);
    });
  });

  group('Disconnect confirmation', () {
    testWidgets('Cancel dismisses the dialog without disconnecting',
        (tester) async {
      await pumpHome(tester);

      await tester.tap(find.byTooltip('Disconnect'));
      await tester.pump();
      expect(
        find.text('Are you sure you want to disconnect from the backend?'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pump();

      expect(
        find.text('Are you sure you want to disconnect from the backend?'),
        findsNothing,
      );
      expect(disconnects, 0);
    });

    testWidgets('confirming calls onDisconnect exactly once', (tester) async {
      await pumpHome(tester);

      await tester.tap(find.byTooltip('Disconnect'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Disconnect'));
      await tester.pump();

      expect(disconnects, 1);
      expect(
        find.text('Are you sure you want to disconnect from the backend?'),
        findsNothing,
      );
    });
  });

  group('Settings navigation', () {
    testWidgets('the Settings icon opens the Settings screen', (tester) async {
      await withFakeHttp(fake, () async {
        await pumpHome(tester);
        await tester.tap(find.byTooltip('Settings'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(SettingsScreen), findsOneWidget);
      });
    });
  });
}
