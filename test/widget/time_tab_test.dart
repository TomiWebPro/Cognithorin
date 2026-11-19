import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/settings/tabs/time_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// TimeTab only reads/writes `/time/config` through [ApiClient]. With no token
/// set the client sends and expects plain JSON, so the in-memory [FakeHttp]
/// keeps these tests fully hermetic (no sockets, no platform channels).
void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
  });

  Map<String, dynamic> config({
    String real = '2026-01-02T03:04:05Z',
    String agent = '2026-07-08T09:10:11Z',
    num ratio = 1,
  }) =>
      {
        'real_epoch': real,
        'agent_epoch': agent,
        'ratio': ratio,
      };

  Future<void> pumpTime(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: TimeTab(apiClient: apiClient))),
    );
    await pumpSettled(tester);
  }

  Future<void> confirmReset(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(OutlinedButton, 'Reset to Defaults'));
    await pumpSettled(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Reset'));
    await pumpSettled(tester);
  }

  group('TimeTab loading', () {
    testWidgets('renders formatted epochs and the normal ratio label',
        (tester) async {
      fake.jsonGet('/time/config', config());

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
      });

      expect(fake.callCount('GET', '/time/config'), 1);
      expect(find.text('Simulated Clock'), findsOneWidget);
      expect(find.text('2026-01-02  03:04:05 UTC'), findsOneWidget);
      expect(find.text('2026-07-08  09:10:11 UTC'), findsOneWidget);
      expect(find.text('1.0× normal'), findsOneWidget);
    });

    testWidgets('renders a faster ratio on the log-scale slider', (tester) async {
      fake.jsonGet('/time/config', config(ratio: 100));

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
      });

      expect(find.text('100.00× faster'), findsOneWidget);
    });

    testWidgets('renders a slower ratio on the log-scale slider', (tester) async {
      fake.jsonGet('/time/config', config(ratio: 0.01));

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
      });

      expect(find.text('0.01× slower'), findsOneWidget);
    });

    testWidgets('a failed load still renders the form with unset epochs',
        (tester) async {
      fake.handle(
        'GET',
        '/time/config',
        (_) async => FakeHttp.json(500, {'detail': 'down'}),
      );

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
      });

      expect(find.text('Simulated Clock'), findsOneWidget);
      expect(find.text('Not set'), findsNWidgets(2));
    });
  });

  group('TimeTab reset to defaults', () {
    testWidgets('confirming sends the default payload and reloads',
        (tester) async {
      fake.jsonGet('/time/config', config());
      fake.jsonPut('/time/config', {});

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
        await confirmReset(tester);
      });

      expect(fake.callCount('PUT', '/time/config'), 1);
      final request =
          fake.requests.firstWhere((r) => r.method == 'PUT') as http.Request;
      expect(jsonDecode(request.body) as Map<String, dynamic>, {
        'real_epoch': '1970-01-01T00:00:00+00:00',
        'agent_epoch': '1970-01-01T00:00:00+00:00',
        'ratio': 1.0,
      });
      // Initial load + silent refresh after reset.
      expect(fake.callCount('GET', '/time/config'), 2);
      expect(find.text('Time config reset to defaults'), findsOneWidget);
    });

    testWidgets('cancelling the confirmation sends no request', (tester) async {
      fake.jsonGet('/time/config', config());

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
        await tester.tap(
          find.widgetWithText(OutlinedButton, 'Reset to Defaults'),
        );
        await pumpSettled(tester);
        expect(find.text('Reset Time Config'), findsOneWidget);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
      });

      expect(fake.callCount('PUT', '/time/config'), 0);
      expect(find.text('Reset Time Config'), findsNothing);
    });

    testWidgets('a failed reset surfaces an error snackbar', (tester) async {
      fake.jsonGet('/time/config', config());
      fake.handle(
        'PUT',
        '/time/config',
        (_) async => FakeHttp.json(500, {'detail': 'boom'}),
      );

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
        await confirmReset(tester);
      });

      expect(fake.callCount('PUT', '/time/config'), 1);
      expect(find.textContaining('Failed: ApiException(500)'), findsOneWidget);
    });
  });
}
