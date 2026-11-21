import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/provider_form_screen.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// The provider-save flow is covered in isolation by
/// `provider_form_screen_test.dart` (the form writes once and pops its record)
/// and by `settings_screen_test.dart` (the coordinator folds the record). This
/// suite drives the *real* wiring between the two: `SettingsScreen._openProviderForm`
/// takes the record the form already persisted and folds it into its list and
/// cache — exactly once.
///
/// (An earlier revision locked a double-write bug — "Saving a provider writes
/// it twice" — where the coordinator persisted the record a second time. The
/// merged fix made the form the single save point; these tests lock the
/// single-write contract that replaced it.)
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

  Map<String, dynamic> providerJson(String name, {int? id}) => {
        'id': ?id,
        'name': name,
        'base_url': 'https://api.acme.test',
        'endpoint_path': '/v1/chat',
        'is_active': true,
        // A real GET /providers row always carries a body template (creation
        // requires one); the edit form seeds from it and rejects an empty one.
        'body_template': '{"model": "\${model}"}',
      };

  /// Enough frames/elapsed time for the 200 ms sidebar animation, the
  /// TabBarView page animation and the shimmer's recurring frames. Matches the
  /// helper in settings_screen_test.dart (pumpAndSettle never settles while a
  /// shimmer is visible).
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  /// Registers the three list endpoints the shell loads on init, with the
  /// given provider list, and the two write endpoints used by the form and the
  /// coordinator alike.
  void seedRoutes(List<Map<String, dynamic>> providers) {
    fake.jsonGet('/providers', providers);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);
    fake.jsonPost('/providers', providerJson('Acme'));
    fake.jsonPut('/providers/Acme', providerJson('Acme', id: 3));
  }

  Future<void> openProviders(WidgetTester tester) async {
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
    await tester.tap(find.text('Providers'));
    await settle(tester);
  }

  Finder field(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );

  /// The form's Scrollable, scoped so the shell's sidebar/list behind the
  /// pushed route is never picked.
  Finder formScrollable() => find
      .descendant(
        of: find.byType(ProviderFormScreen),
        matching: find.byType(Scrollable),
      )
      .first;

  Future<void> fill(WidgetTester tester, String label, String value) async {
    final finder = field(label);
    await tester.scrollUntilVisible(finder, 1000, scrollable: formScrollable());
    await tester.pump();
    await tester.enterText(finder, value);
    await tester.pump();
  }

  Future<void> tapSave(WidgetTester tester, String label) async {
    // The form is a lazy ListView; the save button is its last child and is
    // not built until scrolled into view. Scroll-until-visible materialises
    // it (scoped to the form: the "Add Provider" label also exists on the
    // ProvidersTab button still mounted behind the pushed route).
    final finder = find.descendant(
      of: find.byType(ProviderFormScreen),
      matching: find.widgetWithText(FilledButton, label),
    );
    await tester.scrollUntilVisible(finder, 1000, scrollable: formScrollable());
    await tester.pump();
    await tester.tap(finder);
    // Let the form's write + pop and the coordinator's follow-up write settle.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
  }

  group('provider save through the full SettingsScreen', () {
    testWidgets('adding writes the provider once from the form', (tester) async {
      seedRoutes(<Map<String, dynamic>>[]);

      await withFakeHttp(fake, () async {
        await openProviders(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Add Provider'));
        await settle(tester);

        await fill(tester, 'Name *', 'Acme');
        await fill(tester, 'Base URL *', 'https://api.acme.test');
        await tapSave(tester, 'Add Provider');
      });

      // The form persists the record; _openProviderForm folds the returned
      // record into its list without a second write.
      expect(fake.callCount('POST', '/providers'), 1);
      expect(find.text('Acme'), findsWidgets);
      expect(find.text('Acme saved'), findsOneWidget);
    });

    testWidgets('editing writes the provider once from the form', (tester) async {
      seedRoutes(<Map<String, dynamic>>[
        providerJson('Acme', id: 3),
      ]);

      await withFakeHttp(fake, () async {
        await openProviders(tester);
        await tester.tap(find.byType(PopupMenuButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit'));
        await settle(tester);

        await tapSave(tester, 'Save Changes');
      });

      expect(fake.callCount('PUT', '/providers/Acme'), 1);
      expect(find.text('Acme saved'), findsOneWidget);
    });

    testWidgets('a rejected form write keeps the form open and shows the '
        'error', (tester) async {
      seedRoutes(<Map<String, dynamic>>[]);
      fake.jsonPost('/providers', {'detail': 'duplicate name'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await openProviders(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Add Provider'));
        await settle(tester);

        await fill(tester, 'Name *', 'Acme');
        await fill(tester, 'Base URL *', 'https://api.acme.test');
        await tapSave(tester, 'Add Provider');
        await tester.pump(const Duration(milliseconds: 300));
      });

      // The single write is rejected, so the form stays open with the error
      // and no row is added.
      expect(fake.callCount('POST', '/providers'), 1);
      expect(find.text('Add Provider'), findsWidgets); // title + save button
      expect(find.text('Acme saved'), findsNothing);
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
    });
  });
}
