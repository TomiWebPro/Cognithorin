/// Coverage for the production entry point itself. `app_startup_test.dart`
/// pumps `MyApp` directly and `app_theme_test.dart` inspects its `MaterialApp`,
/// but nothing drives `main()` — so a change that made `main()` boot a different
/// root widget (or skip `runApp` entirely) would sail through the whole suite.
/// This test calls the real top-level `main()` and locks that the production
/// root it installs is `MyApp`, configured with the app's Material shell, and
/// that it takes the documented cold-start route to onboarding.
///
/// Hermetic: the platform stores `MyApp` reaches for are faked in-process and
/// every HTTP call is served by [FakeHttp] inside the zone `main()` runs in.
/// No sockets or real plugins are touched.
library;

import 'package:cognithor_frontend/main.dart' as app;
import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_http.dart';

void main() {
  testWidgets('main() boots MyApp as the runApp root and lands on onboarding',
      (tester) async {
    final fake = FakeHttp();
    final secureStore = <String, String>{};
    SharedPreferences.setMockInitialValues(<String, Object>{});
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

    // Call the real entry point, then flush the frame runApp scheduled. The
    // whole async body (including MyApp._init) stays in the fake-HTTP zone.
    await withFakeHttp(fake, () async {
      app.main();
      await tester.pump();
      await pumpSettled(tester);
    });

    // The production root, not a widget the test mounted itself, is present.
    expect(find.byType(app.MyApp), findsOneWidget);
    final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(materialApp.title, 'Cognithor');
    expect(materialApp.debugShowCheckedModeBanner, isFalse);

    // And it took the documented cold-start route: onboarding, not dashboard.
    expect(find.byType(ConnectContent), findsOneWidget);
    expect(find.byType(DashboardScreen), findsNothing);
  });
}
