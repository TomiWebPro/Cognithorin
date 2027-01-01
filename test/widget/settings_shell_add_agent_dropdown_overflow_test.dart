/// Regression coverage for the Add-Agent dialog's model pickers: a long
/// `provider::model` ref must stay inside the field at narrow widths / large
/// text scaling, both there and in the list it is chosen from. Hermetic [FakeHttp] widget tests; no socket, plugin or timer.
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
      'Add-Agent model fields keep a long ref inside the field on a '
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

      // Each field opens the list of models, where the long one is picked.
      for (final label in ['Primary Model', 'Backup Model']) {
        final field = find.widgetWithText(InputDecorator, label);
        expect(field, findsOneWidget);
        await tester.ensureVisible(field);
        await settle(tester);
        await tester.tap(field);
        await settle(tester);
        await tester.tap(find.widgetWithText(ListTile, longModel));
        await settle(tester);
      }

      expect(tester.takeException(), isNull,
          reason: 'a long model ref must not overflow the Add-Agent dialog');
      // Both closed fields show the chosen ref without throwing.
      expect(find.text('Acme — $longModel'), findsNWidgets(2));
    });
  });
}
