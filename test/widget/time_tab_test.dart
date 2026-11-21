import 'dart:async';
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

      expect(find.text('100.000× faster'), findsOneWidget);
    });

    testWidgets('renders a slower ratio on the log-scale slider', (tester) async {
      fake.jsonGet('/time/config', config(ratio: 0.01));

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
      });

      expect(find.text('0.010× slower'), findsOneWidget);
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

    /// `_saveConfig` omits empty epoch fields from the PUT body and always
    /// sends `ratio`. Every other save test loads both epochs, so this branch
    /// (a backend returning no epochs) was never observed. Lock it so a future
    /// refactor cannot start PUTting empty strings the backend may reject.
    testWidgets('a save with unset epochs sends only the ratio', (tester) async {
      fake.jsonGet('/time/config', <String, dynamic>{});
      fake.jsonPut('/time/config', <String, dynamic>{});

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
        expect(find.text('Not set'), findsNWidgets(2));

        // 0.75 maps to 10^(3-2) = 10.0. No epoch text exists to be carried.
        tester.widget<Slider>(find.byType(Slider)).onChanged!(0.75);
        await pumpSettled(tester);
        expect(fake.callCount('PUT', '/time/config'), 0);

        await tester.pump(const Duration(seconds: 3));
        await pumpSettled(tester);
      });

      expect(fake.callCount('PUT', '/time/config'), 1);
      final request =
          fake.requests.firstWhere((r) => r.method == 'PUT') as http.Request;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body, {'ratio': 10.0});
      expect(body.containsKey('real_epoch'), isFalse);
      expect(body.containsKey('agent_epoch'), isFalse);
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
        expect(find.text('Reset time configuration to defaults?'), findsOneWidget);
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

    /// `_resetToDefaults` cancels the pending auto-save timer before issuing
    /// the default PUT. A slider change followed immediately by a reset must
    /// therefore produce exactly one write (the reset), never the slider's
    /// ratio a few seconds later. The timer cancellation is executed by the
    /// existing tests but its effect was never observed.
    testWidgets('resetting cancels a pending slider auto-save', (tester) async {
      fake.jsonGet('/time/config', config());
      fake.jsonPut('/time/config', <String, dynamic>{});

      await withFakeHttp(fake, () async {
        await pumpTime(tester);

        tester.widget<Slider>(find.byType(Slider)).onChanged!(0.75);
        await pumpSettled(tester);
        expect(fake.callCount('PUT', '/time/config'), 0);

        await confirmReset(tester);
        // Pump well past the original 3-second debounce window.
        await tester.pump(const Duration(seconds: 4));
        await pumpSettled(tester);
      });

      expect(fake.callCount('PUT', '/time/config'), 1);
      final request =
          fake.requests.firstWhere((r) => r.method == 'PUT') as http.Request;
      expect(jsonDecode(request.body) as Map<String, dynamic>, {
        'real_epoch': '1970-01-01T00:00:00+00:00',
        'agent_epoch': '1970-01-01T00:00:00+00:00',
        'ratio': 1.0,
      });
    });
  });

  /// The ratio slider calls onChanged -> _scheduleAutoSave, which debounces for
  /// 3 seconds before a silent PUT. This is a real CRUD path that the rest of
  /// the suite never drives, so we lock the log-scale mapping, the debounce,
  /// the silent success/failure behaviour and the in-flight "Saving..." hint.
  group('TimeTab ratio slider auto-save', () {
    Slider slider(WidgetTester tester) =>
        tester.widget<Slider>(find.byType(Slider));

    testWidgets('a slider change debounces then PUTs the log-scale ratio',
        (tester) async {
      fake.jsonGet('/time/config', config());
      fake.jsonPut('/time/config', <String, dynamic>{});

      await withFakeHttp(fake, () async {
        await pumpTime(tester);

        // Default ratio 1.0 maps to slider 0.5; 0.75 -> 10^(3-2) = 10.0.
        slider(tester).onChanged!(0.75);
        await pumpSettled(tester);
        expect(find.text('10.000× faster'), findsOneWidget);
        // The 3-second debounce has not elapsed yet: no write so far.
        expect(fake.callCount('PUT', '/time/config'), 0);

        await tester.pump(const Duration(seconds: 3));
        await pumpSettled(tester);
      });

      expect(fake.callCount('PUT', '/time/config'), 1);
      final request =
          fake.requests.firstWhere((r) => r.method == 'PUT') as http.Request;
      expect(jsonDecode(request.body) as Map<String, dynamic>, {
        'real_epoch': '2026-01-02T03:04:05Z',
        'agent_epoch': '2026-07-08T09:10:11Z',
        'ratio': 10.0,
      });
      // Auto-save is silent: no confirmation snackbar.
      expect(find.text('Time config saved'), findsNothing);
    });

    testWidgets('a value below 1.0 maps to a slowed ratio', (tester) async {
      fake.jsonGet('/time/config', config());
      fake.jsonPut('/time/config', <String, dynamic>{});

      await withFakeHttp(fake, () async {
        await pumpTime(tester);

        // 0.25 -> 10^(1-2) = 0.1.
        slider(tester).onChanged!(0.25);
        await pumpSettled(tester);
        expect(find.text('0.100× slower'), findsOneWidget);

        await tester.pump(const Duration(seconds: 3));
        await pumpSettled(tester);
      });

      final request =
          fake.requests.firstWhere((r) => r.method == 'PUT') as http.Request;
      expect((jsonDecode(request.body) as Map<String, dynamic>)['ratio'], 0.1);
    });

    testWidgets('rapid changes collapse into one save with the last ratio',
        (tester) async {
      fake.jsonGet('/time/config', config());
      fake.jsonPut('/time/config', <String, dynamic>{});

      await withFakeHttp(fake, () async {
        await pumpTime(tester);

        slider(tester).onChanged!(0.75);
        await tester.pump(const Duration(seconds: 1));
        slider(tester).onChanged!(0.25); // resets the debounce timer
        await tester.pump(const Duration(seconds: 2));
        // Only 2s since the last change: still pending.
        expect(fake.callCount('PUT', '/time/config'), 0);

        await tester.pump(const Duration(seconds: 1));
        await pumpSettled(tester);
      });

      expect(fake.callCount('PUT', '/time/config'), 1);
      final request =
          fake.requests.firstWhere((r) => r.method == 'PUT') as http.Request;
      expect((jsonDecode(request.body) as Map<String, dynamic>)['ratio'], 0.1);
    });

    testWidgets('shows the saving hint in flight and stays silent on success',
        (tester) async {
      fake.jsonGet('/time/config', config());
      final putGate = Completer<http.StreamedResponse>();
      fake.handle('PUT', '/time/config', (_) => putGate.future);

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
        slider(tester).onChanged!(0.75);
        await tester.pump(const Duration(seconds: 3));
        await tester.pump();

        // PUT is still pending: the saving hint is visible, no snackbar yet.
        expect(find.text('Saving...'), findsOneWidget);
        expect(find.text('Time config saved'), findsNothing);

        putGate.complete(FakeHttp.json(200, <String, dynamic>{}));
        await pumpSettled(tester);
      });

      expect(find.text('Saving...'), findsNothing);
      expect(find.text('Time config saved'), findsNothing);
    });

    testWidgets('a failed auto-save shows no snackbar and clears the hint',
        (tester) async {
      fake.jsonGet('/time/config', config());
      fake.jsonPut('/time/config', {'detail': 'boom'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
        slider(tester).onChanged!(0.75);
        await tester.pump(const Duration(seconds: 3));
        await pumpSettled(tester);
      });

      expect(fake.callCount('PUT', '/time/config'), 1);
      expect(find.text('Saving...'), findsNothing);
      // Silent path: unlike manual reset, no error snackbar is shown.
      expect(find.textContaining('Failed:'), findsNothing);
    });
  });

  /// The calendar/time picker behind each epoch field had no coverage. It is
  /// a real CRUD entry point: picking a value rewrites the controller with a
  /// UTC ISO string and feeds the same 3-second debounced auto-save the slider
  /// uses. The Material pickers are pure Flutter (no platform channel), so the
  /// whole flow stays hermetic under [FakeHttp].
  group('TimeTab epoch picker', () {
    /// The epoch fields are directly editable; the calendar/time picker opens
    /// from each field's suffix button (tooltip 'Pick a date and time'),
    /// scoped to the labeled field.
    Future<void> openEpoch(WidgetTester tester, String label) async {
      final field = find.ancestor(
        of: find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == label,
        ),
        matching: find.byType(TextFormField),
      );
      await tester.tap(
        find.descendant(
          of: field,
          matching: find.byTooltip('Pick a date and time'),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('picking a real epoch auto-saves the new ISO after debounce',
        (tester) async {
      fake.jsonGet('/time/config', config());
      fake.jsonPut('/time/config', <String, dynamic>{});

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
        expect(find.text('2026-01-02  03:04:05 UTC'), findsOneWidget);

        await openEpoch(tester, 'Real Epoch');
        // The date dialog opens first; accepting it opens the time dialog.
        expect(find.text('OK'), findsOneWidget);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.text('OK'), findsOneWidget);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();

        // The picker writes the controller but does not setState, so nothing
        // is written (and the label does not redraw) until the 3s debounce.
        expect(fake.callCount('PUT', '/time/config'), 0);
        await tester.pump(const Duration(seconds: 3));
        await pumpSettled(tester);
      });

      expect(fake.callCount('PUT', '/time/config'), 1);
      final request =
          fake.requests.firstWhere((r) => r.method == 'PUT') as http.Request;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      // Accepting the dialogs keeps the picked date/hour/minute and the
      // existing seconds; the rebuilt ISO gains an explicit millisecond
      // fraction. The untouched field and ratio are carried through.
      expect(body['real_epoch'], '2026-01-02T03:04:05.000Z');
      expect(body['agent_epoch'], '2026-07-08T09:10:11Z');
      expect(body['ratio'], 1.0);
    });

    /// The second picker writes the *agent* controller. Every existing picker
    /// test drives only 'Real Epoch', so the invariant that picking an agent
    /// epoch leaves the real epoch untouched in the PUT body was never locked.
    testWidgets('picking an agent epoch auto-saves only the agent field',
        (tester) async {
      fake.jsonGet('/time/config', config());
      fake.jsonPut('/time/config', <String, dynamic>{});

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
        expect(find.text('2026-07-08  09:10:11 UTC'), findsOneWidget);

        await openEpoch(tester, 'Agent Epoch');
        expect(find.text('OK'), findsOneWidget);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.text('OK'), findsOneWidget);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();

        expect(fake.callCount('PUT', '/time/config'), 0);
        await tester.pump(const Duration(seconds: 3));
        await pumpSettled(tester);
      });

      expect(fake.callCount('PUT', '/time/config'), 1);
      final request =
          fake.requests.firstWhere((r) => r.method == 'PUT') as http.Request;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      // Seconds are kept and the rebuilt ISO gains an explicit millisecond
      // fraction; the real epoch and ratio are carried.
      expect(body['agent_epoch'], '2026-07-08T09:10:11.000Z');
      expect(body['real_epoch'], '2026-01-02T03:04:05Z');
      expect(body['ratio'], 1.0);
    });

    testWidgets('cancelling the agent date picker issues no write',
        (tester) async {
      fake.jsonGet('/time/config', config());

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
        await openEpoch(tester, 'Agent Epoch');
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      });

      expect(fake.callCount('PUT', '/time/config'), 0);
      expect(find.text('2026-07-08  09:10:11 UTC'), findsOneWidget);
      expect(find.text('2026-01-02  03:04:05 UTC'), findsOneWidget);
    });

    testWidgets('cancelling the agent time picker after a date issues no write',
        (tester) async {
      fake.jsonGet('/time/config', config());

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
        await openEpoch(tester, 'Agent Epoch');
        await tester.tap(find.text('OK')); // accept the date
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel')); // abort the time picker
        await tester.pumpAndSettle();
      });

      expect(fake.callCount('PUT', '/time/config'), 0);
      expect(find.text('2026-07-08  09:10:11 UTC'), findsOneWidget);
      expect(find.text('2026-01-02  03:04:05 UTC'), findsOneWidget);
    });

    testWidgets('cancelling the date picker issues no write', (tester) async {
      fake.jsonGet('/time/config', config());

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
        await openEpoch(tester, 'Real Epoch');
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      });

      expect(fake.callCount('PUT', '/time/config'), 0);
      expect(find.text('2026-01-02  03:04:05 UTC'), findsOneWidget);
    });

    testWidgets('cancelling the time picker after a date issues no write',
        (tester) async {
      fake.jsonGet('/time/config', config());

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
        await openEpoch(tester, 'Real Epoch');
        await tester.tap(find.text('OK')); // accept the date
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel')); // abort the time picker
        await tester.pumpAndSettle();
      });

      expect(fake.callCount('PUT', '/time/config'), 0);
      expect(find.text('2026-01-02  03:04:05 UTC'), findsOneWidget);
    });

    testWidgets('a non-parseable configured epoch is shown verbatim',
        (tester) async {
      fake.jsonGet('/time/config', config(real: 'not-a-date'));

      await withFakeHttp(fake, () async {
        await pumpTime(tester);
      });

      // _formatEpoch falls back to the raw string when parsing fails; it
      // appears both in the editable field and in its formatted helper line.
      expect(find.text('not-a-date'), findsNWidgets(2));
    });
  });
}
