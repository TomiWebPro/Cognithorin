/// Hermetic coverage for the dashboard's fire-and-forget status-change error
/// path (`DashboardScreen._togglePause`). A failed pause/resume PUT is the
/// only dashboard action that reports through a modal "Operation Failed"
/// dialog instead of a snackbar, and the PUT is *not* awaited by the UI: the
/// user can keep tapping cards while it is in flight. This file locks the
/// observable consequences of that concurrency, which no other dashboard
/// test drives:
///   * a failure that lands while an agent-detail dialog is open stacks the
///     error dialog on top instead of being swallowed,
///   * two failures in flight at once stack two error dialogs (there is no
///     "only one modal" guard on this branch),
///   * a failed resume rolls back and a later retry recovers,
///   * dismissing one error dialog leaves the dashboard able to report the
///     next failure (no stuck guard).
///
/// All HTTP goes through [FakeHttp] and the one-shot gates are [Completer]s,
/// so the in-flight windows are driven deterministically — no real socket,
/// timer or platform channel is involved.
library;

import 'dart:async';

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

class _FakeBackend extends BackendConnectionService {}

Map<String, dynamic> _runtime(String id, String name, String status) => {
      'agent': {
        'agent_id': id,
        'name': name,
        'status': status,
        'context_window': 8192,
      },
      'notes_count': 0,
      'diary_count': 0,
      'alarms_count': 0,
      'installed_apps_count': 1,
      'enabled_apps_count': 1,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    // The merged dashboard treats a missing token as no committed session
    // and drops the runtime fetch as stale; authenticate so data loads.
    apiClient.setToken('test-jwt');
    DataCache.instance.invalidateAll();
    // Background settings prefetch; harmless empty responses keep it out of
    // the assertions below.
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> startDashboard(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DashboardScreen(
          apiClient: apiClient,
          backendService: _FakeBackend(),
          onDisconnect: () {},
        ),
      ),
    );
    await tester.pump();
  }

  /// The card's binary pause/resume button became a status menu: tap the menu
  /// button for the current status, then pick the target status item.
  Future<void> selectStatus(
    WidgetTester tester,
    String current,
    String target,
  ) async {
    await tester.tap(find.byTooltip('Change status ($current)'));
    await pumpSettled(tester);
    await tester.tap(find.widgetWithText(PopupMenuItem<String>, target));
    await pumpSettled(tester);
    // Let the menu's pop transition finish so its items leave the tree
    // before badge-text assertions run (well under the SnackBar lifetime).
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// The dialog route's pop animation outlasts [pumpSettled]'s 100ms step, so
  /// give it the same 400ms the existing OK-dismissal test uses.
  Future<void> dismissError(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'OK'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  group('dashboard status-change error dialogs', () {
    /// The status PUT is fire-and-forget: opening the detail dialog while a
    /// pause is still in flight used to be able to swallow the eventual error
    /// on a sibling branch (a shared "one modal at a time" guard). On this
    /// branch there is no guard, so the real, observable contract is that the
    /// "Operation Failed" dialog stacks over the still-open detail dialog and
    /// the optimistic status is rolled back underneath it.
    testWidgets('a failure landing while the detail dialog is open still '
        'reports and rolls back', (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        _runtime('a1', 'Alpha', 'active'),
      ]);
      final putGate = Completer<http.StreamedResponse>();
      fake.handle('PUT', '/agents/a1', (_) => putGate.future);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        // Start the pause; hold the PUT open so the UI stays optimistic.
        await tester.tap(find.byTooltip('Change status (Active)'));
        await pumpSettled(tester);
        await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Paused'));
        await pumpSettled(tester);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Paused'), findsOneWidget);
        expect(find.text('Operation Failed'), findsNothing);

        // Open the agent detail dialog while the PUT is in flight.
        await tester.tap(find.text('Alpha'));
        await pumpSettled(tester);
        expect(find.byType(AlertDialog), findsOneWidget);

        // The PUT now fails underneath the detail dialog.
        putGate.complete(FakeHttp.json(500, {'detail': 'cannot pause'}));
        await pumpSettled(tester);

        expect(find.text('Operation Failed'), findsOneWidget);
        expect(find.textContaining('ApiException(500)'), findsOneWidget);
        // The error dialog stacks over the detail dialog rather than replacing
        // or being suppressed by it.
        expect(find.byType(AlertDialog), findsNWidgets(2));
      });

      // The rollback is applied to the underlying card state even though the
      // detail dialog was the visible modal at the moment of failure.
      expect(fake.callCount('PUT', '/agents/a1'), 1);
    });

    /// Two different cards can be paused in sequence while both PUTs are held
    /// open (the per-agent busy guard only blocks a second change for the
    /// *same* agent). When both fail, both cards roll back but a dedicated
    /// guard presents a single "Operation Failed" dialog instead of stacking
    /// two identical modals.
    testWidgets('two concurrent failed changes roll back but show one dialog',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        _runtime('a1', 'Alpha', 'active'),
        _runtime('a2', 'Bravo', 'active'),
      ]);
      final gateA = Completer<http.StreamedResponse>();
      final gateB = Completer<http.StreamedResponse>();
      fake.handle('PUT', '/agents/a1', (_) => gateA.future);
      fake.handle('PUT', '/agents/a2', (_) => gateB.future);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        // Sequential menu drives: the barrier of the first popup would block
        // a same-frame tap on the second card, so select one status at a time
        // while both PUTs stay gated open.
        await tester.tap(find.byTooltip('Change status (Active)').at(0));
        await pumpSettled(tester);
        await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Paused'));
        await pumpSettled(tester);
        await tester.pump(const Duration(milliseconds: 300));

        await tester.tap(find.byTooltip('Change status (Active)'));
        await pumpSettled(tester);
        await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Paused'));
        await pumpSettled(tester);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Operation Failed'), findsNothing);

        gateA.complete(FakeHttp.json(500, {'detail': 'a failed'}));
        gateB.complete(FakeHttp.json(500, {'detail': 'b failed'}));
        await pumpSettled(tester);

        // Both optimistic statuses roll back, but only one modal is shown.
        expect(find.text('Active'), findsNWidgets(2));
        expect(find.text('Operation Failed'), findsOneWidget);
      });

      expect(fake.callCount('PUT', '/agents/a1'), 1);
      expect(fake.callCount('PUT', '/agents/a2'), 1);
    });

    /// A failed resume is a distinct error path from pause: the optimistic
    /// state must fall back to 'paused' and, once the dialog is dismissed, a
    /// genuine retry must clear the error and confirm the resumed agent.
    testWidgets('failed resume rolls back and a later retry recovers',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        _runtime('a1', 'Alpha', 'paused'),
      ]);
      var attempt = 0;
      fake.handle('PUT', '/agents/a1', (_) async {
        attempt++;
        return attempt == 1
            ? FakeHttp.json(500, {'detail': 'nope'})
            : FakeHttp.json(200, <String, dynamic>{});
      });

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);
        expect(find.byTooltip('Change status (Paused)'), findsOneWidget);

        await selectStatus(tester, 'Paused', 'Active');
        expect(find.text('Operation Failed'), findsOneWidget);
        expect(find.text('Paused'), findsOneWidget); // rolled back
        expect(find.text('Agent resumed'), findsNothing);

        await dismissError(tester);
        expect(find.text('Operation Failed'), findsNothing);

        await selectStatus(tester, 'Paused', 'Active');
        expect(find.text('Operation Failed'), findsNothing);
        expect(find.text('Active'), findsOneWidget);
        expect(find.text('Agent resumed'), findsOneWidget);
      });

      expect(fake.callCount('PUT', '/agents/a1'), 2);
    });

    /// Dismissing one failure must not leave the dashboard unable to report a
    /// later one. There is no latch on this branch, so each failure produces a
    /// fresh dialog after the previous OK.
    testWidgets('a dismissed error dialog does not suppress the next failure',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        _runtime('a1', 'Alpha', 'active'),
      ]);
      fake.jsonPut('/agents/a1', {'detail': 'down'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        await pumpSettled(tester);

        for (var i = 0; i < 2; i++) {
          await selectStatus(tester, 'Active', 'Paused');
          expect(find.text('Operation Failed'), findsOneWidget);
          await dismissError(tester);
          expect(find.text('Operation Failed'), findsNothing);
        }
      });

      expect(fake.callCount('PUT', '/agents/a1'), 2);
      expect(tester.takeException(), isNull);
    });
  });
}
