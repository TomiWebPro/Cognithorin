/// Companion to `app_entry_point_test.dart`: locks the *restore* branch of the
/// production `main()` entry point. `app_startup_test.dart` proves `MyApp`
/// restores a saved backend when pumped directly; this drives `main()` itself
/// so a regression that wired a fresh/dummy client at the entry point (ignoring
/// the saved URL) would be caught. Kept in its own test file because `runApp`
/// attaches to the binding root and its animating widgets do not tear down as
/// cleanly as `pumpWidget` roots when several `main()` calls share one isolate.
///
/// The home gate requires an authenticated session (`_wasConnected` plus a
/// non-null ApiClient token) before showing the dashboard, so the saved
/// backend is restored with stored credentials: the root probe, `POST /token`
/// and the `/users/me` verification must all succeed for the dashboard to open.
/// A credential-less restore intentionally stays on the connect screen (covered
/// by `app_startup_test.dart`).
///
/// Hermetic: platform stores are faked in-process, HTTP is served by [FakeHttp].
library;

import 'package:cognithor_frontend/main.dart' as app;
import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_http.dart';

void main() {
  testWidgets('main() restores a saved reachable backend into the dashboard',
      (tester) async {
    final fake = FakeHttp();
    final secureStore = <String, String>{};
    SharedPreferences.setMockInitialValues(<String, Object>{
      'backend_url': 'http://backend.test:4464',
    });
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
          default:
            return null;
        }
      },
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        null,
      );
    });
    fake.jsonGet('', <String, dynamic>{
      'message': 'Cognithor backend',
      'status': 'ok',
      'version': '2.0.0',
      'timestamp': '2026-11-19T00:00:00Z',
    });
    // Stored credentials: the restore signs in through POST /token and the
    // /users/me verification probe before the dashboard gate opens.
    secureStore['secure_username'] = 'admin';
    secureStore['secure_password'] = 'pw';
    fake.jsonPost('/token', <String, dynamic>{'access_token': 'restored-jwt'});
    fake.jsonGet('/users/me', <String, dynamic>{'username': 'admin'});
    // Register the preloader/dashboard routes so the restored session settles.
    fake.jsonGet('/agents/runtime', <dynamic>[]);
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);

    await withFakeHttp(fake, () async {
      app.main();
      await tester.pump();
      await pumpSettled(tester);
    });

    expect(find.byType(app.MyApp), findsOneWidget);
    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.byType(ConnectContent), findsNothing);
    // The restore authenticated with the stored credentials.
    expect(fake.callCount('POST', '/token'), 1);

    // The probe went to the restored host, proving the entry point used the
    // saved URL rather than the default base URL baked into the ApiClient.
    final probe = fake.requests.firstWhere((r) => r.url.path == '');
    expect(probe.url.host, 'backend.test');
    expect(probe.url.port, 4464);
  });
}
