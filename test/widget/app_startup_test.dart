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

    testWidgets('a reachable saved URL without credentials lands on the '
        'found card, not the dashboard', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'backend_url': 'http://backend.test:4464',
      });
      fake.jsonGet('', rootBody);
      registerDashboardRoutes();

      await pumpApp(tester);

      // A reachable backend is not enough for the dashboard: without a token
      // the home gate keeps the connect screen, and the successful anonymous
      // probe leaves the "Backend Found" card with its explicit Login.
      expect(find.byType(ConnectContent), findsOneWidget);
      expect(find.byType(DashboardScreen), findsNothing);
      expect(find.text('Backend Found'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Login'), findsOneWidget);
      expect(fake.wasCalled('GET', ''), isTrue);
      final probe = fake.requests.firstWhere((r) => r.url.path == '');
      expect(probe.url.host, 'backend.test');
      expect(probe.url.port, 4464);
      expect(fake.callCount('POST', '/token'), 0);
      expect(fake.callCount('GET', '/agents/runtime'), 0);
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
      expect(
        find.text(
          'Could not reach the saved backend. Check the address or scan a passkey.',
        ),
        findsOneWidget,
      );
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

  /// The restore path with saved credentials had only its happy branch locked.
  /// These two cases cover the real failure modes users hit when a password
  /// changes or the authenticated channel is unavailable: `_init` must fall
  /// back to prefilled onboarding and must NOT authed-prefetch the dashboard.
  /// Both still go through [FakeHttp], and the platform stores stay mocked.
  group('MyApp startup restore with invalid saved credentials', () {
    testWidgets('a rejected token login falls back to prefilled onboarding',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'backend_url': 'http://backend.test:4464',
      });
      secureStore['secure_username'] = 'admin';
      secureStore['secure_password'] = 'stale-pw';
      secureStore['secure_token'] = 'old-jwt';
      // The root probe succeeds, but the stored password is rejected.
      fake.jsonGet('', rootBody);
      fake.jsonPost('/token', <String, dynamic>{'detail': 'bad credentials'},
          statusCode: 401);

      await pumpApp(tester);

      expect(find.byType(ConnectContent), findsOneWidget);
      expect(find.byType(DashboardScreen), findsNothing);
      // tryConnect failed at /token, so it never probed /users/me and no
      // dashboard prefetch was kicked off. The stored credentials survive
      // the failed restore for a later retry (the JWT itself is never
      // persisted, so there is no token entry to clear).
      expect(fake.callCount('POST', '/token'), 1);
      expect(fake.callCount('GET', '/users/me'), 0);
      expect(fake.callCount('GET', '/agents/runtime'), 0);
      expect(secureStore['secure_username'], 'admin');
      expect(secureStore['secure_password'], 'stale-pw');
      // A legacy token entry from an older build is neither read nor cleared:
      // the JWT is in-memory only now, so `secure_token` is a dead key.
      expect(secureStore['secure_token'], 'old-jwt');
      // Onboarding is prefilled with the saved address and explains the
      // rejected credentials with the recovery steps.
      expect(tester.widget<TextField>(hostField()).controller!.text,
          'backend.test');
      expect(tester.widget<TextField>(portField()).controller!.text, '4464');
      expect(
        find.text(
          'Could not sign in with the saved credentials. Check the address, then tap Test Connection, then tap Login to sign in again.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('an unavailable authenticated channel falls back even though '
        'a fresh token was saved', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'backend_url': 'http://backend.test:4464',
      });
      secureStore['secure_username'] = 'admin';
      secureStore['secure_password'] = 'pw';
      fake.jsonGet('', rootBody);
      // The token login succeeds and persists a token, but the follow-up
      // authenticated probe fails, so tryConnect still reports failure.
      fake.jsonPost('/token', <String, dynamic>{'access_token': 'fresh-jwt'});
      fake.jsonGet('/users/me', <String, dynamic>{'detail': 'no'},
          statusCode: 500);

      await pumpApp(tester);

      expect(find.byType(ConnectContent), findsOneWidget);
      expect(find.byType(DashboardScreen), findsNothing);
      // The token login minted a JWT but the channel check refused it, so
      // tryConnect failed: nothing is applied and the JWT is not persisted
      // anywhere (in-memory only).
      expect(secureStore['secure_token'], isNull);
      expect(fake.callCount('GET', '/users/me'), 1);
      expect(fake.callCount('GET', '/agents/runtime'), 0);
      expect(
        find.text(
          'Could not sign in with the saved credentials. Check the address, then tap Test Connection, then tap Login to sign in again.',
        ),
        findsOneWidget,
      );
    });
  });

  /// A partially-completed logout or an interrupted storage migration can
  /// leave only one half of the credential pair on disk. `MyApp._init` treats
  /// that state as *anonymous*: it probes the saved URL with no credentials
  /// and must never fire a token login with an incomplete pair. This is a
  /// critical launch-flow branch that had no coverage at the app root — the
  /// existing startup tests only seed a complete pair or nothing at all.
  group('MyApp startup with partial saved credentials', () {
    testWidgets('a saved username without a password restores anonymously '
        'and never attempts a token login', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'backend_url': 'http://backend.test:4464',
      });
      secureStore['secure_username'] = 'admin';
      fake.jsonGet('', rootBody);
      registerDashboardRoutes();

      await pumpApp(tester);

      // Anonymous restore never opens the dashboard: the successful probe
      // leaves the found card with its explicit Login instead.
      expect(find.byType(ConnectContent), findsOneWidget);
      expect(find.byType(DashboardScreen), findsNothing);
      expect(find.text('Backend Found'), findsOneWidget);
      // The incomplete pair is ignored: no login and no authenticated probe.
      expect(fake.callCount('POST', '/token'), 0);
      expect(fake.callCount('GET', '/users/me'), 0);
      expect(fake.callCount('GET', '/agents/runtime'), 0);
      // The stray username is left in storage, not silently cleared.
      expect(secureStore['secure_username'], 'admin');
      expect(secureStore.containsKey('secure_password'), isFalse);
    });

    testWidgets('a saved password without a username restores anonymously '
        'and never attempts a token login', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'backend_url': 'http://backend.test:4464',
      });
      secureStore['secure_password'] = 'pw';
      fake.jsonGet('', rootBody);
      registerDashboardRoutes();

      await pumpApp(tester);

      // Mirror of the username-only case: still no token login for a partial
      // pair, so a stored password alone leaves the found card up.
      expect(find.byType(ConnectContent), findsOneWidget);
      expect(find.byType(DashboardScreen), findsNothing);
      expect(find.text('Backend Found'), findsOneWidget);
      expect(fake.callCount('POST', '/token'), 0);
      expect(fake.callCount('GET', '/users/me'), 0);
      expect(fake.callCount('GET', '/agents/runtime'), 0);
      expect(secureStore['secure_password'], 'pw');
      expect(secureStore.containsKey('secure_username'), isFalse);
    });

    testWidgets('a partial pair with an unreachable backend falls back to '
        'prefilled onboarding without a login attempt', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'backend_url': 'http://192.168.1.50:9000',
      });
      secureStore['secure_username'] = 'admin';
      fake.jsonGet('', <String, dynamic>{'detail': 'down'}, statusCode: 503);

      await pumpApp(tester);

      expect(find.byType(ConnectContent), findsOneWidget);
      expect(find.byType(DashboardScreen), findsNothing);
      // Anonymous restore never reaches /token, even when a half-pair exists.
      expect(fake.callCount('POST', '/token'), 0);
      expect(fake.callCount('GET', '/users/me'), 0);
      expect(
        tester.widget<TextField>(hostField()).controller!.text,
        '192.168.1.50',
      );
      expect(tester.widget<TextField>(portField()).controller!.text, '9000');
      expect(
        find.text(
          'Could not reach the saved backend. Check the address or scan a passkey.',
        ),
        findsOneWidget,
      );
      // The incomplete pair survives the failed restore for a later retry.
      expect(secureStore['secure_username'], 'admin');
    });
  });
}
