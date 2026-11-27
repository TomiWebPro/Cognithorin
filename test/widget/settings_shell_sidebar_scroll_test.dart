import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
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

/// Locks the short-viewport sidebar behaviour (UX-REVIEW #524): the ten
/// destinations can overflow a short viewport, so the sidebar must expose a
/// scrollbar and scroll a swipe-selected (below-the-fold) tab into view.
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

  /// The wide shell's only AnimatedContainer is the sidebar (200dp expanded).
  Finder sidebar() => find.byWidgetPredicate(
        (w) => w is AnimatedContainer && w.constraints?.maxWidth == 200,
      );

  testWidgets('a short-viewport sidebar scrolls a swipe-selected item into view',
      (tester) async {
    // Landscape phone / split screen: shorter than the ~465dp ten items need.
    await tester.binding.setSurfaceSize(const Size(800, 260));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);

    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            apiClient: apiClient,
            backendService: backend,
            onDisconnect: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      expect(sidebar(), findsOneWidget);

      final scrollViewFinder = find.descendant(
          of: sidebar(), matching: find.byType(SingleChildScrollView));
      expect(scrollViewFinder, findsOneWidget);
      final scrollController =
          tester.widget<SingleChildScrollView>(scrollViewFinder).controller!;
      expect(
        scrollController.offset,
        0,
        reason: 'precondition: the sidebar starts at the top',
      );
      expect(
        find.descendant(of: sidebar(), matching: find.byType(Scrollbar)),
        findsOneWidget,
        reason: 'the overflow must be discoverable with a scrollbar',
      );

      // 'Security' is the last destination; on a 260dp viewport it sits below
      // the fold, so the selected row would otherwise be invisible.
      final securityFinder =
          find.descendant(of: sidebar(), matching: find.text('Security'));
      expect(securityFinder, findsOneWidget);
      final viewport = tester.getRect(scrollViewFinder);
      expect(
        tester.getRect(securityFinder).top,
        greaterThanOrEqualTo(viewport.bottom),
        reason: 'precondition: the last destination is below the fold',
      );

      // Drive the same TabController a TabBarView swipe updates. This is the
      // path that previously recoloured an off-screen row with no feedback.
      final controller =
          tester.widget<TabBarView>(find.byType(TabBarView)).controller!;
      controller.index = 9;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      expect(controller.index, 9);
      expect(
        scrollController.offset,
        greaterThan(0.0),
        reason: 'the sidebar must scroll to reveal the selected destination',
      );
      final revealed = tester.getRect(securityFinder);
      expect(
        revealed.top < viewport.bottom && revealed.bottom > viewport.top,
        isTrue,
        reason: 'the selected row must lie within the visible sidebar viewport',
      );
    });
  });
}
