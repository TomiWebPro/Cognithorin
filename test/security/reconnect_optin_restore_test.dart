/// Locks the visible-opt-in half of #360 across a restart. Startup restore
/// reads the URL-scoped cleartext decision from SharedPreferences before any
/// screen opens, and [BackendConnectionService] applies it to both credential
/// paths. The connect screen is the *visible* home of that decision: when it
/// reconnects to a saved LAN backend it must show the box already ticked and
/// must not overwrite the persisted consent with "refuse" on its first probe.
///
/// A prior gap seeded the screen's opt-in target only from taps made in this
/// session, so after a restart `_syncCredentialTransport` saw a null target,
/// refused the stored credentials and erased the recorded approval — an
/// approved backend could no longer reconnect. These tests fail closed on a
/// stale/different target so the fix never widens consent.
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

const _lanUrl = 'http://192.168.1.10:4464';
const _otherLanUrl = 'http://192.168.1.11:4464';

void main() {
  /// Boot like the app host does: hydrate the saved URL and its recorded
  /// decision from SharedPreferences, then seed the stored credentials.
  Future<({FakeHttp fake, ApiClient api, _PersistedService service})> boot(
    String savedUrl, {
    required String? optedInTarget,
  }) async {
    final prefs = <String, Object>{'backend_url': savedUrl};
    if (optedInTarget != null) {
      prefs['lan_cleartext_optin_target'] = optedInTarget;
    }
    SharedPreferences.setMockInitialValues(prefs);
    final fake = FakeHttp()
      ..jsonGet('', _rootBody)
      ..jsonPost('/token', {'access_token': 'restore-jwt'})
      ..jsonGet('/users/me', {'username': 'admin'});
    final api = ApiClient();
    final service = _PersistedService()..setApiClient(api);
    await service.loadSavedUrl();
    await service.saveCredentials('admin', 'pw');
    return (fake: fake, api: api, service: service);
  }

  Future<void> showReconnectScreen(
    WidgetTester tester,
    FakeHttp fake, {
    required ApiClient api,
    required BackendConnectionService service,
    required String initialUrl,
    required bool autoReconnect,
  }) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ConnectContent(
            backendService: service,
            apiClient: api,
            onConnected: () {},
            initialUrl: initialUrl,
            autoReconnect: autoReconnect,
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
    });
  }

  testWidgets('the saved LAN opt-in is shown ticked after a restart',
      (tester) async {
    final b = await boot(_lanUrl, optedInTarget: _lanUrl);
    expect(b.api.allowLocalNetworkCleartextCredentials, isTrue);

    // No probe needed: this asserts the visible control's restored state.
    await showReconnectScreen(tester, b.fake,
        api: b.api,
        service: b.service,
        initialUrl: _lanUrl,
        autoReconnect: false);

    final box = tester.widget<CheckboxListTile>(find.byType(CheckboxListTile));
    expect(box.value, isTrue,
        reason: 'Consent recorded for this exact URL must remain visible after '
            'a restart, not only in the service flag.');
  });

  testWidgets('a reconnect to an approved LAN backend keeps consent and signs '
      'in', (tester) async {
    final b = await boot(_lanUrl, optedInTarget: _lanUrl);

    await showReconnectScreen(tester, b.fake,
        api: b.api,
        service: b.service,
        initialUrl: _lanUrl,
        autoReconnect: true);

    expect(b.fake.callCount('POST', '/token'), 1);
    expect(b.service.token, 'restore-jwt');
    expect(b.service.status, ConnectionStatus.connected);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('lan_cleartext_optin_target'), _lanUrl,
        reason: 'A reconnect probe must re-persist the same approval, never '
            'erase it.');
  });

  testWidgets('a stale approval for a different LAN URL never carries over',
      (tester) async {
    final b = await boot(_lanUrl, optedInTarget: _otherLanUrl);

    await showReconnectScreen(tester, b.fake,
        api: b.api,
        service: b.service,
        initialUrl: _lanUrl,
        autoReconnect: true);

    // The URL-scoped decision does not match, so credentials are refused before
    // any password is encoded — the fix must not broaden consent to a new host.
    expect(b.fake.callCount('POST', '/token'), 0);
    expect(b.service.token, isNull);
    expect(b.service.error, contains('Refusing to send credentials'));
  });
}
