/// Locks the visible side of #360's transport refusal. The guard correctly
/// refuses to put a password on a cleartext non-loopback connection, but the
/// onboarding banner used to print the raw `CleartextCredentialsBlocked`
/// exception text. That text names the internal zone (`publicNetwork`/
/// `localNetwork`) and — for a public host — tells the user to "enable the
/// explicit local-network development opt-in", a control the connect screen
/// deliberately does not render for public targets. The visible explanation
/// must instead be accurate and point to an action that actually exists on the
/// screen.
///
/// Transport diagnostics are kept intact on the service (`backend.error`); only
/// the user-facing banner is translated. All HTTP is hermetic ([FakeHttp]); no
/// socket or platform channel is used.
library;

import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

const _rootBody = <String, dynamic>{
  'message': 'Cognithor backend',
  'status': 'ok',
  'version': '2.0.0',
  'timestamp': '2026-11-26T00:00:00Z',
};

const _optInLabel = 'Allow unencrypted connection to this local backend';

void main() {
  late FakeHttp fake;
  late ApiClient api;
  late BackendConnectionService backend;

  setUp(() {
    fake = FakeHttp()
      ..jsonGet('', _rootBody)
      ..jsonPost('/token', {'access_token': 'jwt'})
      ..jsonGet('/users/me', {'username': 'admin'});
    api = ApiClient();
    backend = BackendConnectionService();
  });

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.labelText == label,
      );

  Future<void> reachCardAndLogin(WidgetTester tester, String url) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ConnectContent(
            backendService: backend,
            apiClient: api,
            onConnected: () {},
            initialUrl: url,
            autoReconnect: false,
          ),
        ),
      ));
      await pumpSettled(tester);
      // Reach the "Backend Found" card with a credential-less root probe.
      await tester.tap(find.widgetWithText(OutlinedButton, 'Test Connection'));
      await pumpSettled(tester);
      expect(find.text('Backend Found'), findsOneWidget);
      await tester.enterText(fieldByLabel('Username'), 'admin');
      await tester.enterText(fieldByLabel('Password'), 's3cret');
      await tester.tap(find.widgetWithText(FilledButton, 'Login'));
      await pumpSettled(tester);
    });
  }

  testWidgets('a refused public cleartext Login explains HTTPS without naming '
      'an opt-in that is not shown', (tester) async {
    await reachCardAndLogin(tester, 'http://backend.test:4464');

    expect(fake.callCount('POST', '/token'), 0,
        reason: 'No password may reach a public cleartext host');
    expect(backend.token, isNull);

    final banner = find.textContaining('Login failed');
    expect(banner, findsOneWidget);
    final text = tester.widget<Text>(banner).data!;
    expect(text, contains('HTTPS'), reason: 'HTTPS is the real remedy');
    expect(text, isNot(contains('CleartextCredentialsBlocked')));
    expect(text, isNot(contains('publicNetwork')));
    expect(text, isNot(contains('local-network development opt-in')),
        reason: 'No LAN opt-in control is rendered for a public host');

    // The precise transport diagnostic stays available to callers/logs.
    expect(backend.error, contains('Refusing to send credentials'));
  });

  testWidgets('a refused LAN cleartext Login points at the visible opt-in '
      'control by its exact label', (tester) async {
    await reachCardAndLogin(tester, 'http://192.168.1.10:4464');

    expect(fake.callCount('POST', '/token'), 0,
        reason: 'The LAN opt-in was not ticked');
    expect(backend.token, isNull);

    final banner = find.textContaining('Login failed');
    expect(banner, findsOneWidget);
    final text = tester.widget<Text>(banner).data!;
    expect(text, contains(_optInLabel),
        reason: 'The guidance must name the control the user can actually tap');
    expect(text, isNot(contains('CleartextCredentialsBlocked')));
    expect(text, isNot(contains('localNetwork')));

    expect(backend.error, contains('Refusing to send credentials'));
  });
}
