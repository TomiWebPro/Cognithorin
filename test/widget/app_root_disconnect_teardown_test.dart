/// Hermetic tripwires for the client-side teardown performed by
/// `MyApp._onDisconnect`.
///
/// The existing app-root tests only assert that the secure credentials are
/// wiped and the UI falls back to "Disconnected"; they never inspect the two
/// live objects MyApp owns — its [ApiClient] and [BackendConnectionService].
/// This file drives a real onboarding login through to an authenticated
/// dashboard (so there IS a token, an AES derived key and a non-default base
/// URL to clear), then disconnects through the real Settings UI and locks the
/// full teardown:
///   * ApiClient base URL reset to the localhost default,
///   * ApiClient token *and* derived key cleared,
///   * BackendConnectionService currentUrl / backendInfo / token cleared and
///     status dropped to disconnected.
///
/// The derived-key assertion is the important one: it is only ever cleared via
/// `ApiClient.setToken(null)` (which re-derives the key), so it catches a future
/// teardown that clears the token string but forgets the encryption key.
///
/// Login installs a derived key, so the authenticated list endpoints are served
/// encrypted (matching what a real backend sends). All HTTP goes through
/// [FakeHttp] and both platform stores are faked in-process; no socket, plugin
/// channel or 5-second health timer survives.
library;

import 'dart:convert';

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/main.dart';
import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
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

  /// After login the ApiClient derives an AES key from 'app-jwt'; list reads
  /// then require encrypted envelopes, or `getList` throws and the widgets that
  /// prefetch them land in an error state.
  void registerAuthenticatedDataRoutes() {
    final key = EncryptionService.deriveKey('app-jwt');
    Map<String, String> enc(Object value) =>
        EncryptionService.encrypt(jsonEncode(value), key);
    fake.jsonGet('/agents/runtime', enc(<dynamic>[]));
    fake.jsonGet('/providers', enc(<dynamic>[]));
    fake.jsonGet('/agents', enc(<dynamic>[]));
    fake.jsonGet('/apps/all', enc(<dynamic>[]));
    fake.jsonGet('/onboarding/passkey', <String, dynamic>{'passkey': null});
  }

  /// Boots a fresh MyApp, walks the real onboarding Test Connection -> Login
  /// hand-off, and returns the mounted [DashboardScreen]. Its `apiClient` and
  /// `backendService` are the exact instances MyApp created and will tear down.
  Future<DashboardScreen> loginToDashboard(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'backend_url': 'http://backend.test:4464',
    });
    // An initially down root probe keeps us on onboarding, prefilled with the
    // saved URL, avoiding autoDetect's concurrent multi-URL probes.
    fake.jsonGet('', <String, dynamic>{'detail': 'down'}, statusCode: 503);

    await pumpApp(tester);
    expect(find.byType(ConnectContent), findsOneWidget);

    fake.jsonGet('', rootBody);
    fake.jsonPost('/token', <String, dynamic>{'access_token': 'app-jwt'});
    // tryConnect verifies the authenticated channel after minting the token.
    fake.jsonGet('/users/me', <String, dynamic>{'username': 'admin'});
    registerAuthenticatedDataRoutes();

    // No credentials on the probe: detect the backend but leave the Login
    // button for the card's explicit sign-in.
    await tapWithFake(
      tester,
      find.widgetWithText(OutlinedButton, 'Test Connection'),
    );
    await tester.enterText(fieldByLabel('Username'), 'admin');
    await tester.enterText(fieldByLabel('Password'), 'pw');
    await tapWithFake(tester, find.widgetWithText(FilledButton, 'Login'));

    expect(find.byType(DashboardScreen), findsOneWidget);
    return tester.widget<DashboardScreen>(find.byType(DashboardScreen));
  }

  Future<void> disconnectFromSettings(WidgetTester tester) async {
    await tapWithFake(tester, find.byTooltip('Settings'));
    await tapWithFake(
      tester,
      find.widgetWithText(OutlinedButton, 'Disconnect'),
    );
    await tapWithFake(
      tester,
      find.widgetWithText(FilledButton, 'Disconnect'),
    );
  }

  testWidgets('disconnect resets the ApiClient URL, token and derived key', (
    tester,
  ) async {
    final dashboard = await loginToDashboard(tester);
    final api = dashboard.apiClient;

    // Precondition: a real login installed a token + AES key and pointed the
    // client at the discovered backend, not the localhost default.
    expect(api.baseUrl, 'http://backend.test:4464');
    expect(api.token, 'app-jwt');
    expect(api.derivedKey, isNotNull);

    await disconnectFromSettings(tester);

    // MyApp._onDisconnect resets the URL and clears the token; setToken(null)
    // also drops the derived key. Both are observable on the same client the
    // dashboard was built with.
    expect(api.baseUrl, 'http://localhost:4464');
    expect(api.token, isNull);
    expect(api.derivedKey, isNull);
    expect(find.byType(ConnectContent), findsOneWidget);
  });

  testWidgets('disconnect clears the BackendConnectionService session state', (
    tester,
  ) async {
    final dashboard = await loginToDashboard(tester);
    final backend = dashboard.backendService;

    expect(backend.status, ConnectionStatus.connected);
    expect(backend.currentUrl, 'http://backend.test:4464');
    expect(backend.backendInfo, isNotNull);
    expect(backend.token, 'app-jwt');
    // The JWT itself is never written to secure storage (in-memory only and
    // re-minted via POST /token on restore); only the credentials persist.
    expect(secureStore['secure_token'], isNull);
    expect(secureStore['secure_username'], 'admin');
    expect(secureStore['secure_password'], 'pw');

    await disconnectFromSettings(tester);

    // BackendConnectionService.disconnect() runs first inside _onDisconnect:
    // it wipes the in-memory session and secure credentials, then sets the
    // status to disconnected (which is what rebuilds MyApp to onboarding).
    expect(backend.status, ConnectionStatus.disconnected);
    expect(backend.currentUrl, isNull);
    expect(backend.backendInfo, isNull);
    expect(backend.token, isNull);
    expect(secureStore['secure_username'], isNull);
    expect(secureStore['secure_password'], isNull);
    expect(find.byType(DashboardScreen), findsNothing);
    expect(find.byType(ConnectContent), findsOneWidget);
  });
}
