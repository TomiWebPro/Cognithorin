/// Hermetic coverage for the two app-root transitions in `lib/main.dart` that
/// were otherwise only reached indirectly:
///   * onboarding login -> authenticated dashboard (`MyApp._onConnected`),
///   * dashboard -> Settings -> disconnect (`MyApp._onDisconnect`).
///
/// The startup routing itself is locked by `app_startup_test.dart`; this file
/// picks up where that leaves off and drives the live UI through the actual
/// connect/login and disconnect buttons. The two platform stores MyApp reaches
/// for are faked in-process (SharedPreferences mock values + a mocked secure
/// storage method channel) and every HTTP call goes through [FakeHttp], so no
/// socket or plugin channel is touched.
library;

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/main.dart';
import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_http.dart';
import '../helpers/notify_gate.dart';

void main() {
  late FakeHttp fake;
  final Map<String, String> secureStore = <String, String>{};

  const rootBody = <String, dynamic>{
    'message': 'Cognithor backend',
    'status': 'ok',
    'version': '2.0.0',
    'timestamp': '2026-11-19T00:00:00Z',
  };

  /// Endpoints the dashboard/preloader/Settings shell hit. All of them swallow
  /// errors, so empty lists are enough to let the widgets settle.
  void registerEmptyDataRoutes() {
    fake.jsonGet('/agents/runtime', <dynamic>[]);
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);
    fake.jsonGet('/onboarding/passkey', <String, dynamic>{'passkey': null});
  }

  setUp(() {
    fake = FakeHttp();
    secureStore.clear();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataCache.instance.invalidateAll();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (MethodCall call) async {
            final args = call.arguments as Map<dynamic, dynamic>? ?? const {};
            final key = args['key'] as String?;
            switch (call.method) {
              case 'read':
                return key == null ? null : secureStore[key];
              case 'write':
                if (key != null) secureStore[key] = args['value'] as String;
                return null;
              case 'containsKey':
                return key != null && secureStore.containsKey(key);
              case 'delete':
                if (key != null) secureStore.remove(key);
                return null;
              case 'deleteAll':
                secureStore.clear();
                return null;
              case 'readAll':
                return Map<String, String>.from(secureStore);
              default:
                return null;
            }
          },
        );
  });

  tearDown(() {
    DataCache.instance.invalidateAll();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          null,
        );
  });

  Future<void> pumpApp(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(const MyApp());
      await pumpSettled(tester);
    });
  }

  /// A tap whose callback kicks off HTTP must run inside the fake zone: the
  /// `http.*` calls read the zone-scoped client at call time, so pumping the
  /// widget inside [pumpApp] alone is not enough for later interactions.
  Future<void> tapWithFake(WidgetTester tester, Finder finder) async {
    await withFakeHttp(fake, () async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await pumpSettled(tester);
    });
  }

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.labelText == label,
  );

  group('MyApp live connect/disconnect transitions', () {
    testWidgets('onboarding login lands on an authenticated dashboard', (
      tester,
    ) async {
      // A saved-but-unreachable URL drops us into onboarding prefilled with
      // that address, avoiding autoDetect's concurrent multi-URL probes.
      SharedPreferences.setMockInitialValues(<String, Object>{
        'backend_url': 'http://backend.test:4464',
      });
      fake.jsonGet('', <String, dynamic>{'detail': 'down'}, statusCode: 503);

      await pumpApp(tester);
      expect(find.byType(ConnectContent), findsOneWidget);
      expect(find.byType(DashboardScreen), findsNothing);

      // Bring the backend up and register the auth/prefetch endpoints.
      fake.jsonGet('', rootBody);
      fake.jsonPost('/token', <String, dynamic>{'access_token': 'app-jwt'});
      registerEmptyDataRoutes();

      // Test Connection with no password detects the backend but does not
      // authenticate, leaving the explicit Login button on the card.
      await tapWithFake(
        tester,
        find.widgetWithText(OutlinedButton, 'Test Connection'),
      );
      expect(find.text('Backend Found'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Login'), findsOneWidget);

      await tester.enterText(fieldByLabel('Password'), 'pw');
      await tapWithFake(tester, find.widgetWithText(FilledButton, 'Login'));

      // MyApp._onConnected published the connected state and rebuilt the root.
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(ConnectContent), findsNothing);
      expect(fake.callCount('POST', '/token'), 1);

      // The token from login is applied to MyApp's ApiClient before prefetch,
      // so the dashboard's runtime request is authenticated and host-correct.
      final runtime = fake.requests.firstWhere(
        (r) => r.url.path == '/agents/runtime',
      );
      expect(runtime.headers['Authorization'], 'Bearer app-jwt');
      expect(runtime.url.host, 'backend.test');

      // Login also persisted the credentials/token for next launch.
      expect(secureStore['secure_username'], 'admin');
      expect(secureStore['secure_password'], 'pw');
      expect(secureStore['secure_token'], 'app-jwt');
    });

    testWidgets(
      'disconnect from Settings clears stored auth and drops the session',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'backend_url': 'http://backend.test:4464',
        });
        // A previously stored token with no saved password: MyApp restores
        // without auto-login, so no derived key interferes with the fake list
        // responses, yet disconnect still has a secret to clear.
        secureStore['secure_token'] = 'stale-jwt';
        fake.jsonGet('', rootBody);
        registerEmptyDataRoutes();

        await pumpApp(tester);
        expect(find.byType(DashboardScreen), findsOneWidget);

        // Open Settings -> Connection tab (index 0).
        await tapWithFake(tester, find.byTooltip('Settings'));
        expect(
          find.widgetWithText(OutlinedButton, 'Disconnect'),
          findsOneWidget,
        );

        await tapWithFake(
          tester,
          find.widgetWithText(OutlinedButton, 'Disconnect'),
        );
        await tapWithFake(
          tester,
          find.widgetWithText(FilledButton, 'Disconnect'),
        );

        // MyApp._onDisconnect tore the session down: the stored token is wiped
        // and the connection status falls back to disconnected.
        expect(secureStore['secure_token'], isNull);
        expect(find.text('Disconnected'), findsWidgets);
      },
    );
  });

  /// `MyApp` registers an `onReconnected` callback on its
  /// [BackendConnectionService] so a silent token refresh rebuilds the app root
  /// (main.dart lines 29-31). That callback is the *only* route back from
  /// onboarding on recovery: [ConnectContent] does not listen to the service,
  /// so without the root rebuild a user whose token expired during startup
  /// would be stranded on the connect screen after a successful refresh.
  ///
  /// This test drives that wiring end-to-end. It starts with a failed startup
  /// probe (onboarding with saved credentials), fires the same 401 callback
  /// that `ApiClient` invokes on an unauthorized response, and asserts the
  /// rotated token lands the user on the dashboard with no manual re-login.
  group('MyApp silent token recovery', () {
    testWidgets('a successful refresh returns onboarding to the dashboard', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'backend_url': 'http://backend.test:4464',
      });
      secureStore['secure_username'] = 'admin';
      secureStore['secure_password'] = 'pw';
      // A failing root probe drops us into onboarding with the saved credentials
      // intact, which is exactly when a later 401 can be recovered silently.
      fake.jsonGet('', <String, dynamic>{'detail': 'down'}, statusCode: 503);

      await pumpApp(tester);
      final connect = tester.widget<ConnectContent>(find.byType(ConnectContent));
      expect(find.byType(DashboardScreen), findsNothing);
      expect(connect.apiClient.token, isNull);

      // Recovery endpoints: rotate the token, then satisfy the ApiClient's own
      // `/users/me` verification probe issued inside BackendService._tryRecover.
      fake.jsonPost('/token', <String, dynamic>{'access_token': 'rotated-jwt'});
      fake.jsonGet('/users/me', <String, dynamic>{});
      registerEmptyDataRoutes();

      final api = connect.apiClient;
      final backend = connect.backendService;
      final recovered = waitForNotifier(
        backend,
        () => backend.status == ConnectionStatus.connected,
      );

      // ApiClient fires this exact callback for any 401 response. Driving it
      // through the widget's own client exercises the production wiring without
      // a network socket or a 5-second health-check timer.
      await withFakeHttp(fake, () async {
        api.onUnauthorized!.call();
        // waitForNotifier is a hang-guard, not a timing assertion: the status
        // predicate decides when recovery has settled.
        await recovered;
        // Let the notifyListeners-triggered root rebuild and dashboard mount
        // settle (the shimmer spins forever, so pumpAndSettle is avoided).
        await pumpSettled(tester);
      });

      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(ConnectContent), findsNothing);
      // The rotated token is installed on the very client the dashboard uses.
      expect(api.token, 'rotated-jwt');
      expect(fake.callCount('POST', '/token'), 1);
      expect(fake.callCount('GET', '/users/me'), 1);
      // A fresh dashboard mount re-fetches runtimes with the new token; the
      // request must target the saved host, not ApiClient's default localhost.
      final runtime = fake.requests.firstWhere(
        (r) => r.url.path == '/agents/runtime',
      );
      expect(runtime.headers['Authorization'], 'Bearer rotated-jwt');
      expect(runtime.url.host, 'backend.test');
    });
  });
}
