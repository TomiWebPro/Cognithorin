import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/settings/tabs/connection_tab.dart';
import 'package:cognithor_frontend/settings/tabs/providers_tab.dart';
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

/// Locks the Settings shell's width breakpoint (UX-REVIEW pass 4): below 600dp
/// the fixed 200px sidebar must give way to a labelled navigation drawer, while
/// roomy widths keep the permanent sidebar. Both must drive the same tabs.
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
  /// toggles between 200 (expanded) and 56 (collapsed). The compact shell must
  /// not build it at all.
  Finder sidebarContainer() => find.byWidgetPredicate(
        (w) => w is AnimatedContainer &&
            (w.constraints?.maxWidth == 200 || w.constraints?.maxWidth == 56),
      );

  testWidgets('a phone-width shell drops the fixed sidebar for a drawer',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    emptyLists();

    await withFakeHttp(fake, () async {
      await pumpSettings(tester);

      expect(sidebarContainer(), findsNothing,
          reason: 'a 200px sidebar must not squeeze the phone-width tab body');
      expect(find.byIcon(Icons.menu), findsOneWidget,
          reason: 'Scaffold should expose the drawer hamburger');
      expect(find.byType(NavigationDrawer), findsNothing,
          reason: 'the drawer starts closed');

      // The active tab owns the whole viewport instead of 390 - 200 = 190dp.
      expect(tester.getSize(find.byType(TabBarView)).width, 390);

      await tester.tap(find.byIcon(Icons.menu));
      await settle(tester);

      expect(find.byType(NavigationDrawer), findsOneWidget);
      for (final label in _labels) {
        expect(
          find.widgetWithText(NavigationDrawerDestination, label),
          findsOneWidget,
          reason: 'missing drawer destination $label',
        );
      }
      expect(
        tester.widget<NavigationDrawer>(find.byType(NavigationDrawer)).selectedIndex,
        0,
        reason: 'Connection is selected on entry in both shells',
      );
    });
  });

  testWidgets('a drawer destination switches tabs and closes the drawer',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    emptyLists();

    await withFakeHttp(fake, () async {
      await pumpSettings(tester);
      expect(find.byType(ConnectionTab), findsOneWidget);

      await tester.tap(find.byIcon(Icons.menu));
      await settle(tester);
      await tester.tap(
          find.widgetWithText(NavigationDrawerDestination, 'Providers'));
      await settle(tester);

      expect(find.byType(ProvidersTab), findsOneWidget);
      expect(find.byType(ConnectionTab), findsNothing);
      expect(find.byType(NavigationDrawer), findsNothing,
          reason: 'choosing a destination must dismiss the modal drawer');
      expect(sidebarContainer(), findsNothing);
      // The same TabController backs both shells, so the selection is visible
      // in the drawer if it is reopened.
      await tester.tap(find.byIcon(Icons.menu));
      await settle(tester);
      expect(
        tester.widget<NavigationDrawer>(find.byType(NavigationDrawer)).selectedIndex,
        1,
      );
    });
  });

  for (final width in [320.0, 390.0, 1000.0]) {
    testWidgets('the header leads back to the previous screen at $width',
        (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      emptyLists();

      await withFakeHttp(fake, () async {
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SettingsScreen(
                      apiClient: apiClient,
                      backendService: backend,
                      onDisconnect: () {},
                    ),
                  ),
                ),
                child: const Text('Open settings'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open settings'));
        await settle(tester);
        expect(find.byType(SettingsScreen), findsOneWidget);

        // The drawer still opens, and closing it stays on this screen.
        if (width < 600) {
          await tester.tap(find.byType(DrawerButton));
          await settle(tester);
          await tester.tap(
              find.widgetWithText(NavigationDrawerDestination, 'Providers'));
          await settle(tester);
          expect(find.byType(ProvidersTab), findsOneWidget);
        }

        await tester.tap(find.byType(BackButton));
        await settle(tester);
        await settle(tester);
        expect(find.byType(SettingsScreen), findsNothing);
        expect(find.text('Open settings'), findsOneWidget);
      });
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a roomy shell keeps the sidebar and needs no hamburger',
      (tester) async {
    // Flutter's default test surface is 800x600 — above the breakpoint.
    emptyLists();

    await withFakeHttp(fake, () async {
      await pumpSettings(tester);

      expect(sidebarContainer(), findsOneWidget);
      expect(tester.getSize(sidebarContainer()).width.round(), 200);
      expect(find.byIcon(Icons.menu), findsNothing);
      expect(find.byType(NavigationDrawer), findsNothing);

      // Sidebar navigation is unchanged by the responsive work.
      await tester.tap(find.text('Security'));
      await settle(tester);
      expect(find.byType(SecurityTab), findsOneWidget);
    });
  });
}
