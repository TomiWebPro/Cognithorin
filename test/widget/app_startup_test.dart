/// Hermetic coverage for the app-root state machine in `lib/main.dart`.
///
/// `widget_test.dart` only proves `MyApp` can be mounted; these tests lock the
/// behaviour users actually see on launch:
///   * cold start with nothing saved -> onboarding,
///   * a saved-but-reachable backend -> straight to the dashboard,
///   * a saved-but-unreachable backend -> onboarding with the URL prefilled,
///   * saved credentials -> the restored token authenticates prefetch traffic.
///
/// The two platform stores `MyApp` reaches for are faked in-process:
/// SharedPreferences via `setMockInitialValues`, flutter_secure_storage via a
/// mocked method channel. All HTTP goes through [FakeHttp], so no socket or
/// plugin channel is touched.
library;

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/main.dart';
import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  final Map<String, String> secureStore = <String, String>{};

  const rootBody = <String, dynamic>{
    'message': 'Cognithor backend',
    'status': 'ok',
    'version': '2.0.0',
    'timestamp': '2026-11-19T00:00:00Z',
  };

  /// Register the endpoints the dashboard / preloader hit so a restored
  /// session renders an empty dashboard instead of relying on 404 fallbacks.
  void registerDashboardRoutes() {
    fake.jsonGet('/agents/runtime', <dynamic>[]);
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);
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

  Finder hostField() => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'IP / Host',
      );

  Finder portField() => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'Port',
      );

  group('MyApp startup routing', () {
    testWidgets('cold start with no saved URL lands on onboarding',
        (tester) async {
      await withFakeHttp(fake, () async {
        await tester.pumpWidget(const MyApp());
        // Before _init finishes the root still shows the loading indicator.
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.byType(ConnectContent), findsNothing);
        expect(find.byType(DashboardScreen), findsNothing);
        await pumpSettled(tester);
      });

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(ConnectContent), findsOneWidget);
      expect(find.byType(DashboardScreen), findsNothing);
    });

    testWidgets('a reachable saved URL restores straight to the dashboard',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'backend_url': 'http://backend.test:4464',
      });
      fake.jsonGet('', rootBody);
      registerDashboardRoutes();

      await pumpApp(tester);

      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(ConnectContent), findsNothing);
      expect(fake.wasCalled('GET', ''), isTrue);
      final probe = fake.requests.firstWhere((r) => r.url.path == '');
      expect(probe.url.host, 'backend.test');
      expect(probe.url.port, 4464);
    });

    testWidgets('an unreachable saved URL falls back to prefilled onboarding',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'backend_url': 'http://192.168.1.50:9000',
      });
      fake.jsonGet('', <String, dynamic>{'detail': 'down'}, statusCode: 503);

      await pumpApp(tester);

      expect(find.byType(ConnectContent), findsOneWidget);
      expect(find.byType(DashboardScreen), findsNothing);
      expect(
        tester.widget<TextField>(hostField()).controller!.text,
        '192.168.1.50',
      );
      expect(tester.widget<TextField>(portField()).controller!.text, '9000');
    });

    testWidgets('saved credentials authenticate prefetch after restore',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'backend_url': 'http://backend.test:4464',
      });
      secureStore['secure_username'] = 'admin';
      secureStore['secure_password'] = 'pw';
      fake.jsonGet('', rootBody);
      fake.jsonPost('/token', <String, dynamic>{'access_token': 'restored-jwt'});
      fake.jsonGet('/users/me', <String, dynamic>{'username': 'admin'});
      registerDashboardRoutes();

      await pumpApp(tester);

      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(fake.callCount('POST', '/token'), 1);
      // _init applies backendService.token to its ApiClient before prefetch,
      // so the dashboard's runtime request carries the restored bearer token.
      final runtime = fake.requests.firstWhere(
        (r) => r.url.path == '/agents/runtime',
      );
      expect(runtime.headers['Authorization'], 'Bearer restored-jwt');
    });
  });
}
