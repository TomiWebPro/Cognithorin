import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Locks the Settings sidebar's expand/collapse state machine.
///
/// `test/widget/settings_screen_test.dart` already pins the *collapse*
/// direction (turns 0.0 -> 0.5, width 200 -> 56) and deliberately never
/// drives the reverse direction: expanding flips `_SidebarItem` to its label
/// `Row` immediately while the 200 ms width animation is still at ~56 px, so
/// intermediate frames throw a `RenderFlex overflowed` error (see the
/// "Sidebar expansion overflows its label rows mid-animation" entry in
/// UX-REVIEW.md). This file closes that coverage hole with a tripwire: the
/// toggle state and label visibility are asserted as stable behaviour, while
/// the overflow is captured and asserted to happen *today* so that a fix is
/// detectable. All cases are pure widget tests with an in-memory HTTP fake and
/// a no-op backend fake - no socket, timer, storage or preference is touched.

/// Hermetic backend: the shell only reads connection state and toggles
/// monitoring, none of which this batch exercises.
class FakeBackend extends BackendConnectionService {
  @override
  bool get isConnected => false;

  @override
  BackendInfo? get backendInfo => null;

  @override
  String? get currentUrl => null;

  @override
  String? get error => null;

  @override
  void startMonitoring() {}

  @override
  void stopMonitoring() {}

  @override
  Future<String?> autoDetect() async => null;
}

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late FakeBackend backend;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    backend = FakeBackend();
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  /// The three list endpoints the shell loads on init. Empty lists make the
  /// tabs appear immediately so the sidebar is the only animated element.
  void emptyLists() {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);
  }

  /// Pumps enough frames for the 200 ms sidebar animation and the tab page
  /// animation to finish.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  Future<void> pumpSettings(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          apiClient: apiClient,
          backendService: backend,
          onDisconnect: () {},
        ),
      ),
    );
    await settle(tester);
  }

  /// The sidebar's AnimatedContainer is the only one whose width toggles
  /// between 200 (expanded) and 56 (collapsed).
  Finder sidebarContainer() => find.byWidgetPredicate(
        (w) => w is AnimatedContainer &&
            (w.constraints?.maxWidth == 200 || w.constraints?.maxWidth == 56),
      );

  /// Collapses the initially-expanded sidebar via its chevron, settling the
  /// animation. The collapse direction is known-clean.
  Future<void> collapse(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.chevron_left));
    await settle(tester);
  }

  /// Runs [action] with all `FlutterError`s routed to a local collector,
  /// returning them afterwards. The binding's handler is restored in `finally`
  /// so a captured overflow can never fail or leak into another test. This
  /// mirrors the collector in `agent_card_status_drift_test.dart`.
  Future<List<FlutterErrorDetails>> captureLayoutErrors(
    Future<void> Function() action,
  ) async {
    final collected = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = collected.add;
    try {
      await action();
    } finally {
      FlutterError.onError = previous;
    }
    return collected;
  }

  bool isOverflow(FlutterErrorDetails details) =>
      details.exceptionAsString().contains('overflowed by');

  Finder sidebarLabel(String label) => find.descendant(
        of: sidebarContainer(),
        matching: find.text(label),
      );

  group('Settings sidebar expand/collapse', () {
    testWidgets('collapsing hides destination labels but keeps the icons',
        (tester) async {
      emptyLists();
      await pumpSettings(tester);

      // Expanded on entry: labels are visible alongside their icons.
      expect(sidebarLabel('Providers'), findsOneWidget);
      expect(sidebarLabel('Security'), findsOneWidget);

      await collapse(tester);

      expect(
        tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).turns,
        0.5,
      );
      expect(tester.getSize(sidebarContainer()).width.round(), 56);
      // The collapsed branch renders only the centered icon, so no label text
      // remains anywhere inside the sidebar.
      for (final label in const [
        'Connection',
        'Providers',
        'Models',
        'Agents',
        'Apps',
        'Notes',
        'Diary',
        'Alarms',
        'Time',
        'Security',
      ]) {
        expect(sidebarLabel(label), findsNothing, reason: 'label $label');
      }
      // The icon-only branch still renders every destination's Icon.
      expect(
        find.descendant(
          of: sidebarContainer(),
          matching: find.byIcon(Icons.cloud),
        ),
        findsOneWidget,
      );
    });

    /// Tripwire: expanding flips the label `Row` on before the width animation
    /// has grown past ~56 px, so the unconstrained label overflows on the
    /// intermediate frames. The stable state after the animation (turns 0.0,
    /// width 200, labels visible) is asserted alongside it. A fix that defers
    /// the labels until they fit must invert the overflow assertion to `isEmpty`.
    testWidgets('expanding flips state and shows labels but overflows '
        'mid-animation (tripwire)', (tester) async {
      emptyLists();
      await pumpSettings(tester);
      await collapse(tester);

      final errors = await captureLayoutErrors(() async {
        await tester.tap(find.byIcon(Icons.chevron_left));
        // First frame: _sidebarExpanded is already true (label Row mounted)
        // while the width is still ~56 px. Then step through the rest of the
        // 200 ms animation so every narrow intermediate frame is laid out.
        await tester.pump();
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
      });

      expect(
        tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).turns,
        0.0,
      );
      expect(tester.getSize(sidebarContainer()).width.round(), 200);
      expect(sidebarLabel('Providers'), findsOneWidget);
      expect(sidebarLabel('Security'), findsOneWidget);

      expect(errors.where(isOverflow), isNotEmpty,
          reason: 'The label Row is mounted before the width animation grows, '
              'so it overflows on intermediate frames today; once the labels '
              'are gated on the animation progress, invert this to isEmpty.');
    });

    testWidgets('a second collapse returns to the icon-only state without '
        'overflow', (tester) async {
      emptyLists();
      await pumpSettings(tester);
      await collapse(tester);

      // Expand while capturing the known-good overflow so it cannot fail the
      // test, then drive the clean collapse direction under the collector and
      // assert *that* transition produces no overflow.
      await captureLayoutErrors(() async {
        await tester.tap(find.byIcon(Icons.chevron_left));
        await settle(tester);
      });

      final collapseErrors = await captureLayoutErrors(() async {
        await tester.tap(find.byIcon(Icons.chevron_left));
        await settle(tester);
      });

      expect(collapseErrors.where(isOverflow), isEmpty);
      expect(
        tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).turns,
        0.5,
      );
      expect(tester.getSize(sidebarContainer()).width.round(), 56);
      expect(sidebarLabel('Providers'), findsNothing);
    });
  });
}
