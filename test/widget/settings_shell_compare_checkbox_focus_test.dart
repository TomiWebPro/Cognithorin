/// Regression coverage for a redundant keyboard Tab stop on the shared
/// label+toggle wrappers ([SettingsCheckbox] / [SettingsSwitch]).
///
/// The whole-row `InkWell` that makes the visible label tappable is itself a
/// focusable node, while `Checkbox`/`Switch` build their own
/// `FocusableActionDetector` focus node. That gave ONE logical control TWO Tab
/// stops: Enter on the row toggled it on, Tab landed on the inner box (the same
/// control), and a second Enter silently toggled it back off — a WCAG 2.4.3
/// focus-order defect, and a state change the user did not intend. It also made
/// assistive technology announce the same control twice.
///
/// The reachable case is Settings -> Agents -> Fleet Runtime Overview's
/// "Compare all periods" checkbox; both wrappers are also covered in isolation
/// so a reintroduction is caught even before either gains more call sites.
///
/// Pure widget tests over [FakeHttp]; no sockets or real backend.
library;

import 'package:cognithor_frontend/reuseable_widgets/settings_checkbox.dart';
import 'package:cognithor_frontend/reuseable_widgets/settings_switch.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _FakeBackend extends BackendConnectionService {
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

Map<String, dynamic> _agent(String id, String name) => {
      'id': 1,
      'agent_id': id,
      'name': name,
      'status': 'active',
      'context_window': 4096,
    };

/// Every focusable `Focus` node in the subtree rooted at [element].
List<FocusNode> _focusStops(Element element) {
  final stops = <FocusNode>[];
  void visit(Element e) {
    if (e is StatefulElement &&
        e.widget is Focus &&
        (e.widget as Focus).canRequestFocus) {
      stops.add((e.state as dynamic).focusNode as FocusNode);
    }
    e.visitChildElements(visit);
  }

  element.visitChildElements(visit);
  return stops;
}

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  Future<void> openFleetDialog(WidgetTester tester) async {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[_agent('a1', 'Alpha')]);
    fake.jsonGet('/apps/all', <dynamic>[]);
    fake.jsonGet('/agents/runtime', <dynamic>[]);
    fake.jsonGet('/stats/timing/by-agent', {'agents': <String, dynamic>{}});
    fake.jsonGet('/stats/tokens/by-agent', {'agents': <String, dynamic>{}});
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: SettingsScreen(
          apiClient: apiClient,
          backendService: _FakeBackend(),
          onDisconnect: () {},
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('Agents'));
    await settle(tester);
    await tester.tap(find.text('Fleet Runtime Overview'));
    await settle(tester);
  }

  testWidgets(
      'Fleet Runtime compare checkbox is a single keyboard stop and Tab '
      'does not toggle it off again', (tester) async {
    await withFakeHttp(fake, () async {
      await openFleetDialog(tester);
    });

    expect(find.byType(SettingsCheckbox), findsOneWidget);
    final element = find.byType(SettingsCheckbox).evaluate().single;
    final stops = _focusStops(element);
    expect(stops, hasLength(1),
        reason: 'one logical control must expose exactly one keyboard Tab '
            'stop, not one for the row InkWell and one for the Checkbox');

    final stop = stops.single;
    stop.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue,
        reason: 'Enter on the single stop toggles the control on');

    // Tab must move focus OFF this control, not onto its inner box a second
    // time. The dialog has other focusable widgets (the window dropdown, the
    // Close button), so focus has somewhere else to go.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, isNot(same(stop)),
        reason: 'Tab must leave the control, not land on its redundant '
            'inner focus node');

    // A second Enter after Tab must not silently undo the first change.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue,
        reason: 'the unintended second toggle must be gone');
  });

  for (final kind in <String>['checkbox', 'switch']) {
    testWidgets('$kind row is one focus stop; label tap still toggles',
        (tester) async {
      final toggles = <bool>[];
      final Widget control = kind == 'checkbox'
          ? SettingsCheckbox(
              label: 'Compare all periods',
              value: false,
              onChanged: toggles.add,
            )
          : SettingsSwitch(
              label: 'Compare all periods',
              value: false,
              onChanged: toggles.add,
            );

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: Center(child: control)),
      ));
      await tester.pump();

      final target = kind == 'checkbox'
          ? find.byType(SettingsCheckbox)
          : find.byType(SettingsSwitch);
      final stops = _focusStops(target.evaluate().single);
      expect(stops, hasLength(1),
          reason: 'the whole-row InkWell must not add a second Tab stop');

      // Keyboard activation fires exactly once through the toggle's own node.
      stops.single.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(toggles, hasLength(1));
      expect(toggles.single, isTrue);

      // Pointer activation of the large label still works and never doubles.
      toggles.clear();
      await tester.tap(find.text('Compare all periods'));
      await tester.pump();
      expect(toggles, hasLength(1),
          reason: 'a label tap must toggle exactly once');
      expect(toggles.single, isTrue);
    });
  }
}
