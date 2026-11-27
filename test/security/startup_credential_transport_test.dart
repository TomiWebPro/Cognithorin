/// Locks the startup-restore half of #360. The visible LAN-cleartext opt-in is
/// given on the connect screen, but startup restore in the app host re-posts the
/// *stored* credentials to the saved URL before any screen is shown. That path
/// must therefore honour the same URL-scoped decision: cleartext credentials to
/// a local-network backend only when consent for that exact URL was persisted,
/// and never to a public cleartext host.
///
/// All HTTP is hermetic ([FakeHttp]) and storage is in-memory; no socket or
/// platform channel is used.
library;

import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_http.dart';

class _PersistedService extends BackendConnectionService {
  final Map<String, String> store = {};

  @override
  Future<void> saveCredentials(String username, String password) async {
    store['username'] = username;
    store['password'] = password;
  }

  @override
  Future<(String?, String?)> loadCredentials() async =>
      (store['username'], store['password']);

  @override
  Future<void> clearCredentials() async => store.clear();
}

const _rootBody = <String, dynamic>{
  'message': 'Cognithor backend',
  'status': 'ok',
  'version': '2.0.0',
  'timestamp': '2026-11-26T00:00:00Z',
};

void main() {
  const lanUrl = 'http://192.168.1.10:4464';
  const otherLanUrl = 'http://192.168.1.11:4464';
  const publicUrl = 'http://8.8.8.8:8000';
  const loopbackUrl = 'http://localhost:4464';

  late FakeHttp fake;
  late ApiClient api;
  late _PersistedService service;

  /// Boot like the app host does: attach the client, hydrate the saved URL from
  /// SharedPreferences, then restore with stored credentials.
  Future<void> boot(String savedUrl, {String? optedInTarget}) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'backend_url': savedUrl,
      // A real app always records a decision during onboarding; '' means the
      // visible opt-in was never ticked for any URL.
      'lan_cleartext_optin_target': optedInTarget ?? '',
    });
    fake = FakeHttp();
    fake.jsonGet('', _rootBody);
    fake.jsonPost('/token', {'access_token': 'restore-jwt'});
    fake.jsonGet('/users/me', {'username': 'admin'});
    api = ApiClient();
    service = _PersistedService();
    service.setApiClient(api);
    await service.loadSavedUrl();
    await service.saveCredentials('admin', 'pw');
  }

  Future<bool> restore(String savedUrl) => withFakeHttp(
        fake,
        () => service.tryConnect(
          savedUrl,
          username: 'admin',
          password: 'pw',
        ),
      );

  test('a saved LAN backend restores cleartext credentials only when consent '
      'was persisted for that exact URL', () async {
    await boot(lanUrl, optedInTarget: lanUrl);

    expect(api.allowLocalNetworkCleartextCredentials, isTrue);
    expect(await restore(lanUrl), isTrue);
    expect(fake.callCount('POST', '/token'), 1);
    expect(service.token, 'restore-jwt');
  });

  test('a saved LAN backend with no persisted opt-in refuses before any '
      'credential POST', () async {
    await boot(lanUrl);

    expect(api.allowLocalNetworkCleartextCredentials, isFalse);
    expect(await restore(lanUrl), isFalse);
    expect(fake.callCount('POST', '/token'), 0);
    expect(service.error, contains('Refusing to send credentials'));
    expect(service.token, isNull);
  });

  test('a persisted opt-in never authorizes a public cleartext saved URL',
      () async {
    await boot(publicUrl, optedInTarget: publicUrl);

    expect(await restore(publicUrl), isFalse);
    expect(fake.callCount('POST', '/token'), 0);
  });

  test('consent persisted for a different LAN target does not carry over',
      () async {
    await boot(lanUrl, optedInTarget: otherLanUrl);

    expect(await restore(lanUrl), isFalse);
    expect(fake.callCount('POST', '/token'), 0);
  });

  test('a loopback saved URL still restores without persisted consent',
      () async {
    await boot(loopbackUrl);

    expect(await restore(loopbackUrl), isTrue);
    expect(fake.callCount('POST', '/token'), 1);
  });

  test('revoking the visible opt-in clears persisted consent across a restart',
      () async {
    await boot(lanUrl, optedInTarget: lanUrl);
    // The user unticks the control for this exact target.
    await service.saveCleartextOptInTarget(null);

    service = _PersistedService();
    service.setApiClient(ApiClient());
    await service.loadSavedUrl();
    await service.saveCredentials('admin', 'pw');
    fake = FakeHttp();
    fake.jsonGet('', _rootBody);
    fake.jsonPost('/token', {'access_token': 'restore-jwt'});
    fake.jsonGet('/users/me', {'username': 'admin'});

    expect(await restore(lanUrl), isFalse);
    expect(fake.callCount('POST', '/token'), 0);
    expect(service.error, contains('Refusing to send credentials'));
  });

  group('legacy restore with no recorded transport decision', () {
    /// Boot like the app host does for an install upgraded from a version
    /// before the visible opt-in key existed: a saved URL and stored
    /// credentials, but no `lan_cleartext_optin_target` entry at all. The
    /// sibling `boot()` helper always writes that key (defaulting to ''), so it
    /// cannot exercise this state.
    Future<void> bootWithoutDecisionKey(String savedUrl) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'backend_url': savedUrl,
      });
      fake = FakeHttp();
      fake.jsonGet('', _rootBody);
      fake.jsonPost('/token', {'access_token': 'restore-jwt'});
      fake.jsonGet('/users/me', {'username': 'admin'});
      api = ApiClient();
      service = _PersistedService();
      service.setApiClient(api);
      await service.loadSavedUrl();
      await service.saveCredentials('admin', 'pw');
    }

    test('a saved cleartext LAN backend fails closed without recorded consent',
        () async {
      await bootWithoutDecisionKey(lanUrl);

      // No visible opt-in was ever given for this (or any) URL, so the
      // transport policy must be configured to "refuse" before startup
      // re-posts the stored password to a non-loopback cleartext host.
      expect(api.allowLocalNetworkCleartextCredentials, isFalse);
      expect(await restore(lanUrl), isFalse);
      expect(fake.callCount('POST', '/token'), 0);
      expect(service.error, contains('Refusing to send credentials'));
      expect(service.token, isNull);
    });

    test('a saved public cleartext backend fails closed without a decision key',
        () async {
      await bootWithoutDecisionKey(publicUrl);

      // No visible opt-in can ever authorize a public cleartext host, and an
      // upgraded install has no recorded decision key at all. Startup restore
      // must configure the policy to "refuse" rather than fall through to the
      // permissive programmatic default and silently post the stored password
      // over plaintext HTTP to a public host (#360).
      expect(api.allowLocalNetworkCleartextCredentials, isFalse);
      expect(await restore(publicUrl), isFalse);
      expect(fake.callCount('POST', '/token'), 0);
      expect(service.error, contains('Refusing to send credentials'));
      expect(service.token, isNull);
    });

    test('a saved loopback backend still restores without a decision key',
        () async {
      await bootWithoutDecisionKey(loopbackUrl);

      // Loopback credentials are always eligible; the missing key must not
      // turn a normal local-dev restore into a failure.
      expect(await restore(loopbackUrl), isTrue);
      expect(fake.callCount('POST', '/token'), 1);
      expect(service.token, 'restore-jwt');
    });
  });

  testWidgets('ticking the visible opt-in persists consent for that exact URL',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final apiClient = ApiClient();
    final backend = BackendConnectionService();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectContent(
            backendService: backend,
            apiClient: apiClient,
            onConnected: () {},
            initialUrl: lanUrl,
            autoReconnect: false,
          ),
        ),
      ),
    );
    await tester.pump();

    const controlLabel = 'Allow unencrypted connection to this local backend';
    expect(find.text(controlLabel), findsOneWidget);
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.pump();
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    // Let the fire-and-forget SharedPreferences write settle.
    await tester.pump(const Duration(milliseconds: 10));

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('lan_cleartext_optin_target'), lanUrl);

    // Unticking revokes it, so a later startup restore fails closed.
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    expect(
      await SharedPreferences.getInstance()
          .then((p) => p.getString('lan_cleartext_optin_target')),
      isEmpty,
    );
  });
}
