/// Locks the visible LAN-cleartext development opt-in for #360. The transport
/// guard exists at the `ApiClient` tier, but the real onboarding/connection
/// flow posts `/token` from `BackendConnectionService` with a candidate base URL
/// that may differ from the committed client. This file proves that flow (and
/// its silent recovery path) refuses plaintext credentials to non-loopback
/// cleartext targets until the user explicitly opts in, and that the onboarding
/// control is shown only where the opt-in can legitimately apply.
///
/// All HTTP is hermetic ([FakeHttp]) and storage is in-memory; no socket or
/// platform channel is used.
library;

import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';
import '../helpers/notify_gate.dart';

class _TestBackendService extends BackendConnectionService {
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
  Future<void> clearCredentials() async {
    store.clear();
  }
}

const _rootBody = <String, dynamic>{
  'message': 'Cognithor backend',
  'status': 'ok',
  'version': '2.0.0',
  'timestamp': '2026-11-26T00:00:00Z',
};

void main() {
  group('BackendConnectionService credential transport policy', () {
    late FakeHttp fake;
    late _TestBackendService service;

    setUp(() {
      fake = FakeHttp();
      service = _TestBackendService();
      fake.jsonGet('', _rootBody);
      fake.jsonPost('/token', {'access_token': 'jwt'});
      fake.jsonGet('/users/me', {'username': 'admin'});
    });

    Future<bool> connect(String url) => withFakeHttp(
          fake,
          () => service.tryConnect(
            url,
            username: 'admin',
            password: 's3cret',
          ),
        );

    test('a public cleartext target is refused before any credential POST',
        () async {
      service.setAllowLocalNetworkCleartextCredentials(false);

      expect(await connect('http://backend.test:4464'), isFalse);
      expect(fake.callCount('POST', '/token'), 0);
      expect(service.error, contains('Refusing to send credentials'));
      expect(service.token, isNull);
    });

    test('a cleartext LAN target needs the explicit opt-in', () async {
      service.setAllowLocalNetworkCleartextCredentials(false);
      expect(await connect('http://192.168.1.10:4464'), isFalse);
      expect(fake.callCount('POST', '/token'), 0);

      service.setAllowLocalNetworkCleartextCredentials(true);
      expect(await connect('http://192.168.1.10:4464'), isTrue);
      expect(fake.callCount('POST', '/token'), 1);
      expect(service.token, 'jwt');
    });

    test('the opt-in can never unlock a public cleartext host', () async {
      service.setAllowLocalNetworkCleartextCredentials(true);
      expect(await connect('http://8.8.8.8:8000'), isFalse);
      expect(fake.callCount('POST', '/token'), 0);
    });

    test('loopback and HTTPS keep working with the policy enforcement off',
        () async {
      service.setAllowLocalNetworkCleartextCredentials(false);
      expect(await connect('http://localhost:4464'), isTrue);
      expect(await connect('https://api.example.com'), isTrue);
      expect(fake.callCount('POST', '/token'), 2);
    });

    test('direct callers that never configured the policy keep their contract',
        () async {
      // No setAllowLocalNetworkCleartextCredentials() call: the connection
      // layer is driven programmatically (unit tests, non-UI callers), so the
      // historical behaviour is preserved rather than silently changed.
      expect(await connect('http://backend.test:4464'), isTrue);
      expect(fake.callCount('POST', '/token'), 1);
    });

    test('silent recovery never sends stored credentials over public HTTP',
        () async {
      await service.saveCredentials('admin', 's3cret');
      fake.jsonGet('', _rootBody);
      // The committed URL (and therefore the recovery target) is the public
      // cleartext host; the root probe carries no credentials and still works.
      await withFakeHttp(
          fake, () => service.tryConnect('http://backend.test:4464'));
      // Attach the client after setToken so onUnauthorized sees _token == null
      // and proceeds with the recovery (the same setup the unit suite uses).
      final api = ApiClient();
      api.setBaseUrl('http://backend.test:4464');
      api.setToken('old-jwt');
      service.setApiClient(api);
      service.setAllowLocalNetworkCleartextCredentials(false);

      final done = waitForNotifier(
        service,
        () => service.status == ConnectionStatus.disconnected,
      );
      withFakeHttp(fake, () => api.onUnauthorized!.call('', null));
      await done;

      expect(service.status, ConnectionStatus.disconnected);
      expect(fake.callCount('POST', '/token'), 0);
      expect(api.token, 'old-jwt');
    });
  });

  group('onboarding visible LAN-cleartext opt-in', () {
    late ApiClient apiClient;
    late BackendConnectionService backend;

    setUp(() {
      apiClient = ApiClient();
      backend = BackendConnectionService();
    });

    Future<void> pumpConnect(WidgetTester tester, String initialUrl) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ConnectContent(
              backendService: backend,
              apiClient: apiClient,
              onConnected: () {},
              initialUrl: initialUrl,
              autoReconnect: false,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    const controlLabel = 'Allow unencrypted connection to this local backend';

    testWidgets('the opt-in is shown for a cleartext LAN target and sets the '
        'transport flag', (tester) async {
      await pumpConnect(tester, 'http://192.168.1.10:4464');

      expect(find.text(controlLabel), findsOneWidget);
      expect(apiClient.allowLocalNetworkCleartextCredentials, isFalse);

      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();

      expect(apiClient.allowLocalNetworkCleartextCredentials, isTrue);
    });

    testWidgets('the opt-in is hidden for loopback and public targets',
        (tester) async {
      await pumpConnect(tester, 'http://localhost:8000');
      expect(find.text(controlLabel), findsNothing);

      await pumpConnect(tester, 'http://backend.test:8000');
      expect(find.text(controlLabel), findsNothing);

      // A public DNS name that merely begins with an IPv6 ULA/link-local hex
      // prefix is still public. It must not be shown the "local backend"
      // cleartext opt-in (which would authorize a plaintext password to it).
      await pumpConnect(tester, 'http://fccdn.example.com:4464');
      expect(find.text(controlLabel), findsNothing);
    });
  });

  /// The checkbox setting a flag is not enough on its own: the visible Login
  /// button is where a password is actually entered, and the transport guard
  /// must still refuse that POST for a non-loopback cleartext host. These tests
  /// drive the real flow end to end (real `BackendConnectionService`, hermetic
  /// [FakeHttp]): Test Connection reveals the card, then Login either refuses
  /// before any `/token` POST (public, or LAN without the opt-in) or succeeds
  /// only after the user ticks the visible control. The checkbox tests above
  /// only assert the flag; these assert what actually goes on the wire.
  group('visible Login path enforces the chosen credential policy', () {
    late FakeHttp fake;
    late ApiClient apiClient;
    late BackendConnectionService backend;
    late int connectedCalls;

    setUp(() {
      fake = FakeHttp();
      apiClient = ApiClient();
      backend = BackendConnectionService();
      connectedCalls = 0;
      // The root probe carries no credentials and is allowed on any scheme;
      // only POST /token is guarded.
      fake.jsonGet('', _rootBody);
      fake.jsonPost('/token', {'access_token': 'jwt'});
      fake.jsonGet('/users/me', {'username': 'admin'});
    });

    Finder fieldByLabel(String label) => find.byWidgetPredicate(
          (widget) => widget is TextField && widget.decoration?.labelText == label,
        );

    Future<void> pumpConnect(WidgetTester tester, String url) async {
      await withFakeHttp(fake, () async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ConnectContent(
                backendService: backend,
                apiClient: apiClient,
                onConnected: () => connectedCalls++,
                initialUrl: url,
                autoReconnect: false,
              ),
            ),
          ),
        );
        await pumpSettled(tester);
      });
    }

    /// Reach the "Backend Found" card the way a user does: "Test Connection"
    /// with an empty password is a credential-less root probe.
    Future<void> reachCard(WidgetTester tester) async {
      await withFakeHttp(fake, () async {
        await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
        await pumpSettled(tester);
      });
      expect(find.text('Backend Found'), findsOneWidget);
      expect(fake.callCount('POST', '/token'), 0);
    }

    Future<void> tapLogin(WidgetTester tester) async {
      await withFakeHttp(fake, () async {
        await tester.enterText(fieldByLabel('Username'), 'admin');
        await tester.enterText(fieldByLabel('Password'), 's3cret');
        await tester.tap(find.widgetWithText(FilledButton, 'Login'));
        await pumpSettled(tester);
      });
    }

    testWidgets('the Login button refuses a public cleartext backend before '
        'any credential POST', (tester) async {
      backend.setAllowLocalNetworkCleartextCredentials(false);
      await pumpConnect(tester, 'http://backend.test:4464');
      await reachCard(tester);
      // A public host has no legitimate opt-in control to tick.
      expect(find.byType(CheckboxListTile), findsNothing);

      await tapLogin(tester);

      expect(fake.callCount('POST', '/token'), 0);
      expect(backend.token, isNull);
      expect(connectedCalls, 0);
      expect(backend.error, contains('Refusing to send credentials'));
    });

    testWidgets('a public cleartext Login is refused even when onboarding '
        'never pre-configured the transport policy', (tester) async {
      // The connection layer deliberately keeps an unconfigured policy
      // permissive for programmatic callers. The real onboarding flow must
      // therefore *actively* configure it for every non-loopback cleartext
      // target, otherwise a password typed on this screen goes to an arbitrary
      // public host with no opt-in at all (#360). Drive that exact path: no
      // setAllowLocalNetworkCleartextCredentials() call in setup.
      await pumpConnect(tester, 'http://backend.test:4464');
      await reachCard(tester);

      // Probing a public target already locked both credential enforcement
      // points to "refuse" — there is no visible opt-in to tick for it.
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(apiClient.allowLocalNetworkCleartextCredentials, isFalse);

      await tapLogin(tester);

      expect(fake.callCount('POST', '/token'), 0,
          reason: 'A public cleartext Login must never send a password');
      expect(backend.token, isNull);
      expect(connectedCalls, 0);
      expect(backend.error, contains('Refusing to send credentials'));
    });

    testWidgets('the visible opt-in is what unlocks a local-network Login',
        (tester) async {
      backend.setAllowLocalNetworkCleartextCredentials(false);
      await pumpConnect(tester, 'http://192.168.1.10:4464');
      await reachCard(tester);

      expect(find.byType(CheckboxListTile), findsOneWidget);
      expect(apiClient.allowLocalNetworkCleartextCredentials, isFalse);

      await tapLogin(tester);
      expect(fake.callCount('POST', '/token'), 0);
      expect(backend.token, isNull);

      // Tick the visible control: it must govern both credential-enforcement
      // points before the next Login POST sends the password. It sits at the
      // bottom of the card, below the viewport, so scroll it into view first.
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      expect(apiClient.allowLocalNetworkCleartextCredentials, isTrue);

      await tapLogin(tester);
      expect(fake.callCount('POST', '/token'), 1);
      expect(backend.token, 'jwt');
      expect(connectedCalls, 1);
    });

    testWidgets('the opt-in is scoped to one LAN target and never carries to '
        'a different backend', (tester) async {
      backend.setAllowLocalNetworkCleartextCredentials(false);
      await pumpConnect(tester, 'http://192.168.1.10:4464');
      await reachCard(tester);

      // Give cleartext credentials to backend A via the visible control.
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      expect(apiClient.allowLocalNetworkCleartextCredentials, isTrue);

      // Retarget to a *different* LAN backend through the editable fields.
      await tester.tap(find.widgetWithText(TextButton, 'Choose Different'));
      await tester.pump();
      await tester.enterText(fieldByLabel('IP / Host'), '192.168.1.11');
      await tester.enterText(fieldByLabel('Port'), '4464');
      await withFakeHttp(fake, () async {
        await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
        await pumpSettled(tester);
      });
      expect(find.text('Backend Found'), findsOneWidget);

      // Consent for backend A must not unlock backend B: the checkbox is shown
      // unchecked and both credential-enforcement points are reset to refuse.
      expect(apiClient.allowLocalNetworkCleartextCredentials, isFalse);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );

      // The Login button therefore refuses before posting a password to B.
      await tapLogin(tester);
      expect(fake.callCount('POST', '/token'), 0);
      expect(backend.token, isNull);

      // A fresh, visible decision for B is what unlocks its Login POST.
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      expect(apiClient.allowLocalNetworkCleartextCredentials, isTrue);
      await tapLogin(tester);
      expect(fake.callCount('POST', '/token'), 1);
      expect(backend.token, 'jwt');
    });
  });
}
