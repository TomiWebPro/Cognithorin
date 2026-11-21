import 'package:cognithor_frontend/onboarding_screens/home_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Regression/tripwire coverage for the destructive "Disconnect" action on the
/// onboarding [HomeContent] (lib/onboarding_screens/home_screen.dart).
///
/// APP BUG (filed here rather than in UX-REVIEW.md because TEST owns only
/// test/**): [HomeContent] is a StatelessWidget whose disconnect confirmation
/// builds a FilledButton with `onPressed` evaluated at build time:
///
///   onPressed: () { Navigator.pop(ctx); onDisconnect(); }
///
/// There is no synchronous re-entry guard on either the icon that opens the
/// dialog or the Confirm button inside it. A second invocation delivered
/// before the first pop/rebuild reaches the still-mounted button therefore:
///   * opens a *second* confirmation dialog when the Disconnect icon is
///     triggered twice, and
///   * runs `Navigator.pop(ctx)` twice and fires `onDisconnect()` twice when
///     Confirm is triggered twice. The second pop can target the route *below*
///     the dialog (e.g. a Settings screen pushed from here), yanking the user
///     out of it, and the duplicate fire-and-forget callback tears down the
///     same connection twice.
///
/// Fixes exist on the sibling build/fe-flow branch (commits f2d7f14,
/// "guard onboarding disconnect confirmation against double tap", and
/// 0fbb861, "guard dashboard disconnect confirm against double tap") and are
/// awaiting merge into this branch. Those fixes introduce an `_isDialogOpen`
/// guard for the icon and an `_isDisconnectConfirmed` guard for Confirm,
/// resetting both in `finally`.
///
/// Each tripwire invokes the widget's build-time `onPressed` twice in the same
/// frame (no pump between) — the exact re-entry the sibling synchronous flags
/// are designed to block. Direct callback invocation is used instead of two
/// gesture taps because the first tap's modal barrier intercepts a second
/// gesture; invoking `onPressed` isolates the callback's re-entry semantics,
/// which is the behavior under test.
///
/// TEST IMPACT: the two "double invocation" tests below lock the current,
/// buggy contract as tripwires. Once the fix is merged, invert them to expect a
/// single dialog / a single `onDisconnect()` call. The "Cancel then confirm
/// again" and "single confirm" tests lock the behavior the fix must preserve
/// and should keep passing unchanged. No existing test is weakened.
void main() {
  late FakeBackend backend;
  late ApiClient apiClient;
  late FakeHttp fake;
  late int disconnects;

  setUp(() {
    backend = FakeBackend();
    apiClient = ApiClient();
    fake = FakeHttp();
    disconnects = 0;
    DataCache.instance.invalidateAll();
    // Harmless responses for the loads SettingsScreen kicks off on entry.
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
    fake.jsonGet('/onboarding/passkey', <String, dynamic>{});
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeContent(
            backendService: backend,
            apiClient: apiClient,
            onDisconnect: () => disconnects++,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> openConfirm(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Disconnect'));
    await tester.pump();
  }

  const confirmText = 'Are you sure you want to disconnect from the backend?';

  /// The disconnect IconButton's build-time callback.
  void triggerOpen(WidgetTester tester) {
    tester
        .widget<IconButton>(
          find.ancestor(
            of: find.byTooltip('Disconnect'),
            matching: find.byType(IconButton),
          ),
        )
        .onPressed!();
  }

  /// The confirmation dialog's build-time FilledButton callback.
  void triggerConfirm(WidgetTester tester) {
    tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, 'Disconnect'))
        .onPressed!();
  }

  group('HomeContent disconnect re-entry (tripwires)', () {
    testWidgets('a double invocation on the icon opens a single dialog',
        (tester) async {
      await pumpHome(tester);

      // No pump between the two callbacks: the merged `_isDialogOpen` guard
      // (build/fe-flow) drops the second open, so only one AlertDialog route
      // is pushed.
      triggerOpen(tester);
      triggerOpen(tester);
      await tester.pump();

      expect(find.text(confirmText), findsOneWidget);
      expect(disconnects, 0);
    });

    testWidgets('a double Confirm invocation disconnects once',
        (tester) async {
      await pumpHome(tester);
      await openConfirm(tester);
      expect(find.text(confirmText), findsOneWidget);

      // The merged `_isDisconnectConfirmed` guard drops the second callback
      // delivered before the first pop settles.
      triggerConfirm(tester);
      triggerConfirm(tester);
      await tester.pump();

      expect(disconnects, 1);
    });

    testWidgets('a later confirm after Cancel still works exactly once',
        (tester) async {
      await pumpHome(tester);

      // Cancel the first dialog.
      await openConfirm(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pump();
      expect(disconnects, 0);

      // Open a fresh dialog and confirm once. This locks the reset contract
      // that the sibling guard (`_isDisconnectConfirmed = false` in finally)
      // must preserve: a later, separate confirm is never silently dropped.
      await openConfirm(tester);
      triggerConfirm(tester);
      await tester.pump();

      expect(disconnects, 1);
      expect(find.text(confirmText), findsNothing);
    });

    testWidgets('a single confirm still disconnects exactly once',
        (tester) async {
      await pumpHome(tester);
      await openConfirm(tester);
      triggerConfirm(tester);
      await tester.pump();

      expect(disconnects, 1);
      expect(find.text(confirmText), findsNothing);
    });
  });

  group('HomeContent disconnect double pop (tripwire)', () {
    testWidgets('double Confirm leaves the route below the dialog intact',
        (tester) async {
      await withFakeHttp(fake, () async {
        await pumpHome(tester);

        // Push a Settings screen beneath the confirmation dialog so the second
        // Navigator.pop has a concrete route below the dialog to target.
        await tester.tap(find.byTooltip('Settings'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(SettingsScreen), findsOneWidget);

        // The HomeContent icon is still mounted in the route below; invoking
        // its callback directly opens the dialog above Settings.
        triggerOpen(tester);
        await tester.pump();
        expect(find.text(confirmText), findsOneWidget);

        triggerConfirm(tester);
        triggerConfirm(tester);
        await tester.pumpAndSettle();

        // The merged `_isDisconnectConfirmed` guard ignores the second
        // Confirm, so only the dialog route pops and the Settings route
        // below survives with a single disconnect.
        expect(find.text(confirmText), findsNothing);
        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(disconnects, 1);
      });
    });
  });
}

final info = BackendInfo(
  message: 'Cognithor',
  status: 'ok',
  version: '1.2.3',
  timestamp: '2026-01-01T00:00:00Z',
);

/// Hermetic backend: overrides the getters [HomeContent] reads and turns off
/// the monitoring timer so navigating into Settings starts no background
/// work. Mirrors the fake used by home_screen_test.dart.
class FakeBackend extends BackendConnectionService {
  @override
  BackendInfo? get backendInfo => info;

  @override
  String? get currentUrl => 'http://192.168.1.10:4464';

  @override
  bool get isConnected => false;

  @override
  void startMonitoring() {}

  @override
  void stopMonitoring() {}
}
