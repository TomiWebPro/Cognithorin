/// Regression coverage for the Add-Agent dialog's model pickers: a long
/// `provider::model` ref must stay inside the field at narrow widths / large
/// text scaling. With the default `isExpanded: false` the closed dropdown laid
/// its selected item out at intrinsic width inside an unconstrained Row, so a
/// long ref threw `A RenderFlex overflowed ... on the right` and its name was
/// clipped/unreadable — the user could not confirm which model they were about
/// to link. Hermetic [FakeHttp] widget tests; no socket, plugin or timer.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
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

void main() {
  // A deliberately unbreakable model id: no spaces or '/', so it cannot soft
  // wrap and its intrinsic width far exceeds a 320dp phone's dialog field.
  const longModel =
      'an-extremely-long-model-identifier-that-never-wraps-anywhere-0123456789';
  final longRef = 'Acme::$longModel';

  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    apiClient.setToken('test-jwt');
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

  testWidgets(
      'Add-Agent model dropdowns keep a long ref inside the field on a '
      'narrow screen', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    fake.jsonGet('/providers', <dynamic>[
      <String, dynamic>{
        'id': 1,
        'name': 'Acme',
        'base_url': 'http://acme.local',
        'models': <String, dynamic>{longModel: longModel},
        'active_models': <String, dynamic>{},
      },
    ]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);

    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MediaQuery(
          // Exercise the large-text end of text scaling as well as the narrow
          // viewport; a bounded field must clip/ellipsise rather than overflow.
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: MaterialApp(
            home: SettingsScreen(
              apiClient: apiClient,
              backendService: _FakeBackend(),
              onDisconnect: () {},
              initialTabIndex: SettingsScreen.agentsTabIndex,
            ),
          ),
        ),
      );
      await settle(tester);

      await tester.tap(find.text('Add Agent'));
      await settle(tester);

      final dropdowns = find.byType(DropdownButtonFormField<String>);
      expect(dropdowns, findsNWidgets(2),
          reason: 'the Add-Agent dialog exposes Primary + Backup model pickers');

      // Select the long ref in both pickers. The menu item is the only
      // DropdownMenuItem with that text, so it is unambiguous even after the
      // first picker's closed field starts showing the same ref.
      for (final index in [0, 1]) {
        await tester.ensureVisible(dropdowns.at(index));
        await settle(tester);
        await tester.tap(dropdowns.at(index));
        await settle(tester);
        await tester.tap(
            find.widgetWithText(DropdownMenuItem<String>, longRef).last);
        await settle(tester);
      }

      expect(tester.takeException(), isNull,
          reason: 'a long model ref must not overflow the Add-Agent dialog');
      // Both closed fields show the chosen ref without throwing.
      expect(find.text(longRef), findsNWidgets(2));
    });
  });
}
