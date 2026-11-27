import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/settings/tabs/security_tab.dart';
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

/// UX-REVIEW #344/#352: the Settings shell's only implicit animations (the
/// sidebar width and its collapse chevron) and every tab switch used to ignore
/// the OS "reduce motion" setting. Motion-sensitive users got a 200ms
/// slide/spin on collapse and a ~300ms page slide on every tab change. The
/// shell must reuse the shared `AppMotion` policy: normal durations by default,
/// instant transitions when `disableAnimations` is set, without losing the
/// ability to navigate.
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

  /// Inject [reduceMotion] below MaterialApp (which otherwise rebuilds the
  /// MediaQuery from the view and discards an outer one) so the shell sees it.
  Future<void> pumpSettings(WidgetTester tester,
      {required bool reduceMotion}) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: SettingsScreen(
          apiClient: apiClient,
          backendService: backend,
          onDisconnect: () {},
        ),
      ),
    );
    await settle(tester);
  }

  /// The wide shell's sidebar is its only AnimatedContainer with a 200/56dp
  /// width, and the collapse chevron its only AnimatedRotation.
  Finder sidebarContainer() => find.byWidgetPredicate(
        (w) => w is AnimatedContainer &&
            (w.constraints?.maxWidth == 200 || w.constraints?.maxWidth == 56),
      );

  testWidgets('sidebar keeps its normal 200ms animations by default',
      (tester) async {
    emptyLists();
    await withFakeHttp(fake, () async {
      await pumpSettings(tester, reduceMotion: false);

      expect(
        tester.widget<AnimatedContainer>(sidebarContainer()).duration,
        const Duration(milliseconds: 200),
      );
      expect(
        tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).duration,
        const Duration(milliseconds: 200),
      );
    });
  });

  testWidgets('reduce motion makes the sidebar animations instant',
      (tester) async {
    emptyLists();
    await withFakeHttp(fake, () async {
      await pumpSettings(tester, reduceMotion: true);

      expect(sidebarContainer(), findsOneWidget);
      expect(
        tester.widget<AnimatedContainer>(sidebarContainer()).duration,
        Duration.zero,
        reason: 'the sidebar slide must be suppressed under reduce motion',
      );
      expect(
        tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).duration,
        Duration.zero,
        reason: 'the chevron spin must be suppressed under reduce motion',
      );

      // Collapsing still works — it just happens instantly.
      await tester.tap(find.byTooltip('Collapse sidebar'));
      await tester.pump();
      expect(
        tester.getSize(sidebarContainer()).width.round(),
        56,
        reason: 'reduce motion must not break the collapse itself',
      );
    });
  });

  testWidgets('reduce motion keeps tab shortcuts navigable', (tester) async {
    emptyLists();
    await withFakeHttp(fake, () async {
      await pumpSettings(tester, reduceMotion: true);

      // A cross-tab shortcut (_goToTab) must jump straight to its destination
      // instead of animating, but must still navigate.
      await tester.tap(find.text('Security'));
      await settle(tester);

      expect(find.byType(SecurityTab), findsOneWidget);
    });
  });
}
