import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/settings/tabs/agents_tab.dart';
import 'package:cognithor_frontend/settings/tabs/connection_tab.dart';
import 'package:cognithor_frontend/settings/tabs/models_tab.dart';
import 'package:cognithor_frontend/settings/tabs/providers_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// The shell only reads connection state from the backend; no socket, timer,
/// storage or preference is touched by these pure widget tests.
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

const _labels = <String>[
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
];

/// Regression coverage for UX-REVIEW #38/#67/#77: on the roomy (>= 600dp)
/// shell the permanent sidebar used to expose unnamed, ~40dp-tall tap targets
/// whose selected state was conveyed by colour alone, and a 44px collapse
/// toggle with no accessible name. Every interactive destination and the
/// toggle must now be a single labelled Semantics node with a >= 48dp target.
void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late _FakeBackend backend;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    backend = _FakeBackend();
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  void emptyLists() {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);
  }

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

  /// The wide shell's only AnimatedContainer is the sidebar, whose width
  /// toggles between 200 (expanded) and 56 (collapsed).
  Finder sidebar() => find.byWidgetPredicate(
        (w) => w is AnimatedContainer &&
            (w.constraints?.maxWidth == 200 || w.constraints?.maxWidth == 56),
      );

  /// Finds the explicit Semantics node a destination/toggle now exposes.
  /// Scoped to the sidebar so an identically-named label in the active tab's
  /// body cannot satisfy the assertion by accident.
  Finder sidebarNode(String label) => find.descendant(
        of: sidebar(),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics &&
              w.properties.button == true &&
              w.properties.label == label,
        ),
      );

  /// The key-handling `Focus` wrapper (UX-REVIEW #303). It must NOT itself be
  /// a tab stop: the destination's InkWell owns the one focusable node so
  /// Flutter paints the focus highlight (InkResponse.handleFocusUpdate).
  Finder tabKeyWrapper(String label) => find.byWidgetPredicate(
        (w) => w is Focus && w.debugLabel == 'Settings tab $label',
      );

  /// The single focusable control for a destination. Its `focusNode` is the
  /// node keyboard traversal lands on and the node that paints the ring.
  Finder tabInkwell(String label) => find.descendant(
        of: sidebarNode(label),
        matching: find.byType(InkWell),
      );

  testWidgets('sidebar destinations are labelled, announce selection and '
      'meet the 48dp minimum', (tester) async {
    emptyLists();

    await withFakeHttp(fake, () async {
      await pumpSettings(tester);
      expect(sidebar(), findsOneWidget);

      for (final label in _labels) {
        final node = sidebarNode(label);
        expect(node, findsOneWidget, reason: 'no labelled node for $label');

        final semantics = tester.widget<Semantics>(node);
        expect(semantics.properties.selected, label == 'Connection',
            reason: 'only the active destination may be announced selected');
        expect(tester.getSize(node).height, greaterThanOrEqualTo(48),
            reason: '$label must be a >= 48dp tap target');
      }
    });
  });

  testWidgets('collapse toggle is labelled, has a tooltip and a 48dp target',
      (tester) async {
    emptyLists();

    await withFakeHttp(fake, () async {
      await pumpSettings(tester);

      final toggle = sidebarNode('Collapse sidebar');
      expect(toggle, findsOneWidget);
      expect(tester.getSize(toggle).height, greaterThanOrEqualTo(48));
      expect(
        find.descendant(
          of: sidebar(),
          matching: find.byTooltip('Collapse sidebar'),
        ),
        findsOneWidget,
        reason: 'sighted users need a tooltip on the icon-only affordance',
      );

      await tester.tap(toggle);
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();

      // Collapsed items keep their accessible name and target even though the
      // visible text is gone — #38's "collapsed nav icons have no label".
      expect(sidebarNode('Expand sidebar'), findsOneWidget);
      for (final label in _labels) {
        expect(sidebarNode(label), findsOneWidget,
            reason: 'collapsed $label lost its semantic label');
        expect(tester.getSize(sidebarNode(label)).height,
            greaterThanOrEqualTo(48));
      }
    });
  });

  testWidgets('tapping a labelled sidebar node still navigates',
      (tester) async {
    emptyLists();

    await withFakeHttp(fake, () async {
      await pumpSettings(tester);
      expect(find.byType(ConnectionTab), findsOneWidget);

      await tester.tap(sidebarNode('Providers'));
      await settle(tester);

      expect(find.byType(ProvidersTab), findsOneWidget);
      expect(find.byType(ConnectionTab), findsNothing);
      expect(
        tester.widget<Semantics>(sidebarNode('Providers')).properties.selected,
        isTrue,
        reason: 'the newly active destination must be announced as selected',
      );
    });
  });

  /// Regression coverage for UX-REVIEW #303: the wide sidebar destinations
  /// were `Semantics(button: true)` + `InkWell` nodes that a keyboard user
  /// could neither Tab to nor activate, so on desktop/web the ten primary
  /// Settings tabs were pointer-only. Every destination must now own a
  /// focusable node, and Enter/Space/select on that focused node must switch
  /// tab just like a pointer tap (the compact drawer's destinations are
  /// already focusable, so this brings the two shells to parity).
  ///
  /// Crucially there must be exactly ONE focus stop per destination: the
  /// original #303 fix wrapped a focusable `InkWell` in a second focusable
  /// `Focus`, producing two Tab stops of which the first painted no focus ring
  /// (WCAG 2.4.7). The InkWell must own the single node (so Flutter paints the
  /// highlight) and the outer key-handling wrapper must not request focus.
  testWidgets('each sidebar destination has one visible focus stop that '
      'activates on Enter/Space/select', (tester) async {
    emptyLists();

    await withFakeHttp(fake, () async {
      await pumpSettings(tester);
      expect(find.byType(ConnectionTab), findsOneWidget);

      for (final label in _labels) {
        // Single focus stop: the InkWell owns the node; the wrapper does not.
        final wrapper = tabKeyWrapper(label);
        expect(wrapper, findsOneWidget, reason: 'missing key wrapper for $label');
        expect(tester.widget<Focus>(wrapper).canRequestFocus, isFalse,
            reason: '$label key wrapper must not be a second tab stop');

        final inkwell = tabInkwell(label);
        expect(inkwell, findsOneWidget, reason: 'no focusable control for $label');
        expect(tester.widget<InkWell>(inkwell).focusNode, isNotNull,
            reason: '$label InkWell must own the visible focus node');
        expect(tester.widget<InkWell>(inkwell).canRequestFocus, isTrue,
            reason: '$label must accept keyboard focus');
      }

      // Enter activates the focused destination.
      final providersNode =
          tester.widget<InkWell>(tabInkwell('Providers')).focusNode!;
      providersNode.requestFocus();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, providersNode);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(find.byType(ProvidersTab), findsOneWidget,
          reason: 'Enter on a focused destination must switch tab');

      // Space activates the next destination too (switch away from Providers
      // so the assertion proves the second activation, not the first).
      final modelsNode =
          tester.widget<InkWell>(tabInkwell('Models')).focusNode!;
      modelsNode.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await settle(tester);
      expect(find.byType(ModelsTab), findsOneWidget,
          reason: 'Space on a focused destination must switch tab');
      expect(
        tester.widget<Semantics>(sidebarNode('Models')).properties.selected,
        isTrue,
        reason: 'the keyboard-selected destination must be announced selected',
      );

      // The TV/switch-access "select" key activates a focused destination via
      // the (non-focusable) key wrapper, without adding a second tab stop.
      final agentsNode =
          tester.widget<InkWell>(tabInkwell('Agents')).focusNode!;
      agentsNode.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(tester);
      expect(find.byType(AgentsTab), findsOneWidget,
          reason: 'select on a focused destination must switch tab');
    });
  });
}
