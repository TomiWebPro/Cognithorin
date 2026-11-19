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
/// and by `settings_screen_test.dart` (the coordinator writes once). No test
/// drove the *real* wiring between the two: `SettingsScreen._openProviderForm`
/// takes the record the form already persisted and hands it to
/// `_saveProvider`, which persists it a second time.
///
/// UX-REVIEW.md ("Saving a provider writes it twice", high severity) documents
/// the bug. These tests lock the observable contract as a tripwire: one
/// "Add Provider" tap issues two POSTs to /providers, and one "Save Changes"
/// tap issues two PUTs to /providers/{name}. Once the app saves in exactly one
/// place, change the write-count expectations from `2` to `1` (the second-write
/// failure case will then need a different setup, since no second write occurs).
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

  Future<void> fill(WidgetTester tester, String label, String value) async {
    final finder = field(label);
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.enterText(finder, value);
    await tester.pump();
  }

  Future<void> tapSave(WidgetTester tester, String label) async {
    // The form is a lazy ListView; the save button is its last child and is
    // not built until scrolled into view (the add case gets there via the
    // field fills, the edit case needs an explicit jump).
    final scrollable = tester.widget<Scrollable>(
      find
          .descendant(
            of: find.byType(ProviderFormScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    scrollable.controller?.jumpTo(scrollable.controller!.position.maxScrollExtent);
    await tester.pump();

    // Scope to the form: the "Add Provider" label also exists on the
    // ProvidersTab button still mounted behind the pushed route.
    final finder = find.descendant(
      of: find.byType(ProviderFormScreen),
      matching: find.widgetWithText(FilledButton, label),
    );
    await tester.ensureVisible(finder);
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
    testWidgets('adding writes the provider twice: form POST + coordinator '
        'POST', (tester) async {
      seedRoutes(<Map<String, dynamic>>[]);

      await withFakeHttp(fake, () async {
        await openProviders(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Add Provider'));
        await settle(tester);

        await fill(tester, 'Name *', 'Acme');
        await fill(tester, 'Base URL *', 'https://api.acme.test');
        await tapSave(tester, 'Add Provider');
      });

      // The form persists the record, then _openProviderForm passes the same
      // record to _saveProvider, which persists it again.
      expect(fake.callCount('POST', '/providers'), 2,
          reason: 'expected one POST from the form and one from the coordinator');
      expect(find.text('Acme'), findsWidgets);
    });

    testWidgets('editing writes the provider twice: form PUT + coordinator '
        'PUT', (tester) async {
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

      expect(fake.callCount('PUT', '/providers/Acme'), 2,
          reason: 'expected one PUT from the form and one from the coordinator');
    });

    testWidgets('a rejected second write shows a spurious error after the '
        'form already succeeded', (tester) async {
      seedRoutes(<Map<String, dynamic>>[]);
      var postCount = 0;
      fake.handle('POST', '/providers', (request) async {
        postCount++;
        if (postCount == 2) {
          return FakeHttp.json(500, {'detail': 'duplicate name'});
        }
        return FakeHttp.json(200, providerJson('Acme'));
      });

      await withFakeHttp(fake, () async {
        await openProviders(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Add Provider'));
        await settle(tester);

        await fill(tester, 'Name *', 'Acme');
        await fill(tester, 'Base URL *', 'https://api.acme.test');
        await tapSave(tester, 'Add Provider');
        await tester.pump(const Duration(milliseconds: 300));
      });

      expect(postCount, 2);
      // The form's first POST succeeded and popped; the coordinator's second
      // POST is rejected, so the user is left with an error snackbar for a
      // save the form already treated as done.
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
    });
  });
}
