import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/provider_form_screen.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Hermetic backend: the shell only reads connection state. No socket, timer,
/// secure storage or preference is touched.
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

Map<String, dynamic> _providerJson(
  String name, {
  int? id,
  String baseUrl = 'http://acme.local',
  Map<String, String> models = const <String, String>{},
  Map<String, bool> activeModels = const <String, bool>{},
}) =>
    {
      'id': id,
      'name': name,
      'base_url': baseUrl,
      'endpoint_path': '/v1/chat',
      'models': models,
      'active_models': activeModels,
      'auth_type': 'bearer',
      'is_active': true,
      // A real GET /providers row always carries a body template (creation
      // requires one); the edit form seeds from it and rejects an empty one.
      'body_template': '{"model": "\${model}"}',
    };

/// Locks the provider CRUD coordinator methods on the full [SettingsScreen]
/// (`_deleteProvider`, `_saveProvider`, `_manageModels`, `_openProviderForm`),
/// which had no coverage: the isolated form and the isolated ProvidersTab are
/// tested elsewhere, but the wiring between them is only observable here.
/// Every HTTP call is routed through [FakeHttp] — no network, no timers that
/// touch plugins, no secure storage.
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

  /// Flushes the fake HTTP futures and any route transitions. No persistent
  /// animation is left running once each screen's async work settles (the
  /// shimmer is only shown while the shell is loading).
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );
  }

  /// Bounded settle for the provider Test flow: the merged progress dialog's
  /// close uses the builder-captured context, so an immediately-resolving fake
  /// leaves its spinner mounted and `pumpAndSettle` would never finish.
  Future<void> settleTestFlow(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  /// The decoded JSON body of the last request matching [method]/[path].
  Map<String, dynamic> bodyFor(String method, String path) {
    final request = fake.requests.lastWhere(
      (r) => r.method == method && r.url.path == path,
    );
    return jsonDecode((request as http.Request).body) as Map<String, dynamic>;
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

  /// Seeds the three init list endpoints, pumps the shell and opens Providers.
  Future<void> openProviders(
    WidgetTester tester, {
    List<dynamic> providers = const <dynamic>[],
  }) async {
    fake.jsonGet('/providers', providers);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);
    await pumpSettings(tester);
    await tester.tap(find.text('Providers'));
    await settle(tester);
  }

  /// Opens a provider row's overflow menu and picks [label].
  Future<void> chooseMenu(WidgetTester tester, String label) async {
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await settle(tester);
    await tester.tap(find.text(label));
    await settle(tester);
  }

  Finder formField(String label) => find.byWidgetPredicate(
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

  Future<void> scrollFormIntoView(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(finder, 1000, scrollable: formScrollable());
    await tester.pump();
  }

  /// Scrolls *up* to a field above the current offset (the save button sits at
  /// the bottom of the lazy list, so reading a top field afterwards needs a
  /// negative delta).
  Future<void> scrollFormUpIntoView(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(finder, -1000, scrollable: formScrollable());
    await tester.pump();
  }

  Future<void> fillFormField(
    WidgetTester tester,
    String label,
    String value,
  ) async {
    final finder = formField(label);
    await scrollFormIntoView(tester, finder);
    await tester.enterText(finder, value);
    await tester.pump();
  }

  /// The save button is the last, lazily built child of the form's ListView.
  /// Scroll it into view (which materialises it) scoped to the form, then
  /// tap it.
  Future<void> tapFormAction(WidgetTester tester, String label) async {
    final finder = find.descendant(
      of: find.byType(ProviderFormScreen),
      matching: find.widgetWithText(FilledButton, label),
    );
    await scrollFormIntoView(tester, finder);
    await tester.tap(finder);
    await settle(tester);
  }

  group('delete provider', () {
    testWidgets('optimistically drops the row, DELETEs and confirms', (tester) async {
      fake.jsonDelete('/providers/Acme');

      await withFakeHttp(fake, () async {
        await openProviders(tester, providers: [_providerJson('Acme', id: 1)]);
        expect(find.text('Acme'), findsOneWidget);

        await chooseMenu(tester, 'Delete');
        expect(find.text('Are you sure you want to delete "Acme"?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await settle(tester);

        expect(fake.callCount('DELETE', '/providers/Acme'), 1);
        expect(find.text('Acme'), findsNothing);
        expect(find.text('Acme deleted'), findsOneWidget);
      });
    });

    testWidgets('a failed delete restores the row and surfaces an error',
        (tester) async {
      fake.jsonDelete('/providers/Acme', statusCode: 500);

      await withFakeHttp(fake, () async {
        await openProviders(tester, providers: [_providerJson('Acme', id: 1)]);
        await chooseMenu(tester, 'Delete');
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await settle(tester);

        expect(fake.callCount('DELETE', '/providers/Acme'), 1);
        // The optimistic removal is rolled back to its original index.
        expect(find.text('Acme'), findsOneWidget);
        expect(find.textContaining('ApiException(500)'), findsOneWidget);
      });
    });
  });

  group('add/edit provider through the form', () {
    testWidgets('Add Provider creates via the form exactly once', (tester) async {
      // The form is the single save point: it persists the record and pops
      // it, and SettingsScreen folds the returned record into its list
      // without a second write.
      fake.jsonPost('/providers', _providerJson('Acme', id: 9));

      await withFakeHttp(fake, () async {
        // Seed one provider so the FAB (not the empty-state button) opens the
        // form, avoiding two "Add Provider" buttons in the shared widget tree.
        await openProviders(
          tester,
          providers: [_providerJson('Existing', id: 2)],
        );
        await tester.tap(find.byType(FloatingActionButton));
        await settle(tester);
        expect(find.text('Add Provider'), findsOneWidget); // AppBar title

        await fillFormField(tester, 'Name *', 'Acme');
        await fillFormField(tester, 'Base URL *', 'http://acme.local');
        await tapFormAction(tester, 'Add Provider');

        expect(fake.callCount('POST', '/providers'), 1);
        expect(bodyFor('POST', '/providers')['name'], 'Acme');
        expect(find.text('Acme'), findsOneWidget);
        expect(find.text('Existing'), findsOneWidget);
        expect(find.text('Acme saved'), findsOneWidget);
      });
    });

    testWidgets('editing a provider PUTs via the form exactly once',
        (tester) async {
      fake.jsonPut('/providers/Acme', _providerJson('Acme', id: 1));

      await withFakeHttp(fake, () async {
        await openProviders(tester, providers: [_providerJson('Acme', id: 1)]);
        await chooseMenu(tester, 'Edit');
        expect(find.text('Edit Provider'), findsOneWidget);

        await tapFormAction(tester, 'Save Changes');

        expect(fake.callCount('PUT', '/providers/Acme'), 1);
        expect(bodyFor('PUT', '/providers/Acme')['name'], 'Acme');
        expect(find.text('Acme saved'), findsOneWidget);
      });
    });
  });

  group('form save failures', () {
    testWidgets('a failed create keeps the form open, shows an error and '
        'adds no row', (tester) async {
      fake.jsonPost('/providers', {'detail': 'name taken'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await openProviders(tester, providers: [_providerJson('Existing', id: 2)]);
        await tester.tap(find.byType(FloatingActionButton));
        await settle(tester);

        await fillFormField(tester, 'Name *', 'Acme');
        await fillFormField(tester, 'Base URL *', 'http://acme.local');
        await tapFormAction(tester, 'Add Provider');

        expect(fake.callCount('POST', '/providers'), 1);
        // The form stays open with the typed values (scroll back up to read
        // them — the save button sits at the bottom of the lazy list) and the
        // error is surfaced instead of a success.
        expect(find.text('Add Provider'), findsWidgets);
        await scrollFormUpIntoView(tester, formField('Name *'));
        expect(
          tester.widget<TextField>(formField('Name *')).controller!.text,
          'Acme',
        );
        expect(find.text('Acme saved'), findsNothing);
        expect(find.textContaining('ApiException(500)'), findsOneWidget);
      });
    });

    testWidgets('a failed update keeps the form open, shows an error and '
        'confirms no save', (tester) async {
      fake.jsonPut('/providers/Acme', {'detail': 'conflict'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await openProviders(tester, providers: [_providerJson('Acme', id: 1)]);
        await chooseMenu(tester, 'Edit');
        expect(find.text('Edit Provider'), findsOneWidget);

        await tapFormAction(tester, 'Save Changes');

        expect(fake.callCount('PUT', '/providers/Acme'), 1);
        expect(find.text('Edit Provider'), findsOneWidget);
        expect(find.text('Acme saved'), findsNothing);
        expect(find.textContaining('ApiException(500)'), findsOneWidget);
      });
    });

    testWidgets('a failed create can be retried successfully', (tester) async {
      var attempts = 0;
      fake.handle('POST', '/providers', (_) async {
        attempts++;
        // The first attempt fails; the retry succeeds.
        if (attempts == 1) {
          return FakeHttp.json(500, {'detail': 'name taken'});
        }
        return FakeHttp.json(200, _providerJson('Acme', id: 9));
      });

      await withFakeHttp(fake, () async {
        await openProviders(tester, providers: [_providerJson('Existing', id: 2)]);

        // First attempt: the form's write fails and the form stays open.
        await tester.tap(find.byType(FloatingActionButton));
        await settle(tester);
        await fillFormField(tester, 'Name *', 'Acme');
        await fillFormField(tester, 'Base URL *', 'http://acme.local');
        await tapFormAction(tester, 'Add Provider');
        expect(fake.callCount('POST', '/providers'), 1);
        // Still open with the typed value kept: scroll back up to read it.
        await scrollFormUpIntoView(tester, formField('Name *'));
        expect(
          tester.widget<TextField>(formField('Name *')).controller!.text,
          'Acme',
        );
        expect(find.textContaining('ApiException(500)'), findsOneWidget);

        // Dismiss the error snackbar so it does not cover the save button.
        // (The shell below the pushed form route is offstage, so resolve the
        // messenger from the form's own onstage Scaffold.)
        ScaffoldMessenger.of(tester.element(find.byType(Scaffold)))
            .clearSnackBars();
        await settle(tester);

        // Retry from the still-open form: the write succeeds and the row
        // now appears.
        await tapFormAction(tester, 'Add Provider');

        expect(fake.callCount('POST', '/providers'), 2);
        expect(find.text('Acme'), findsOneWidget);
        expect(find.text('Acme saved'), findsOneWidget);
        expect(find.textContaining('ApiException(500)'), findsNothing);
      });
    });
  });

  group('manage models', () {
    testWidgets('saving models PUTs the provider then reloads the list',
        (tester) async {
      const edited = <String, String>{'gpt-4o': 'GPT-4o-2'};
      fake.jsonGet(
        '/providers',
        [_providerJson('Acme', id: 1, models: const {'gpt-4o': 'GPT-4o'})],
      );
      fake.jsonPut('/providers/Acme', _providerJson('Acme', id: 1));

      await withFakeHttp(fake, () async {
        await openProviders(
          tester,
          providers: [_providerJson('Acme', id: 1, models: const {'gpt-4o': 'GPT-4o'})],
        );
        await chooseMenu(tester, 'Manage Models');
        expect(find.text('Models — Acme'), findsOneWidget);

        final modelId = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == 'Model ID',
        );
        await tester.enterText(modelId, 'GPT-4o-2');
        await tester.tap(find.widgetWithText(TextButton, 'Save'));
        await settle(tester);

        expect(fake.callCount('PUT', '/providers/Acme'), 1);
        expect(bodyFor('PUT', '/providers/Acme')['models'], edited);
        // _manageModels refreshes the coordinator list after the push result.
        expect(fake.callCount('GET', '/providers'), greaterThanOrEqualTo(2));
        expect(find.text('Models — Acme'), findsNothing);
      });
    });

    /// `_manageModels` only mutates + re-fetches when the pushed route returns
    /// a result. Backing out with null must leave the coordinator untouched:
    /// no PUT and no extra GET. The save path above only covers a non-null
    /// result, so this no-op branch had no coverage.
    testWidgets('backing out of Manage Models writes nothing and does not refetch',
        (tester) async {
      await withFakeHttp(fake, () async {
        await openProviders(
          tester,
          providers: [
            _providerJson('Acme', id: 1, models: const {'gpt-4o': 'GPT-4o'}),
          ],
        );
        expect(fake.callCount('GET', '/providers'), 1);

        await chooseMenu(tester, 'Manage Models');
        expect(find.text('Models — Acme'), findsOneWidget);

        await tester.tap(find.byType(BackButton));
        await settle(tester);

        expect(find.text('Models — Acme'), findsNothing);
        expect(fake.callCount('PUT', '/providers/Acme'), 0);
        expect(fake.callCount('GET', '/providers'), 1);
      });
    });

    /// `_updateProviderModels` rebuilds a brand-new [ProviderRecord] field by
    /// field before PUTting it. The "saving models" test above only asserts the
    /// `models` key, so dropping e.g. `api_key`, `body_template` or the response
    /// paths from that rebuild would silently wipe provider configuration on
    /// every model save and no test would fail. Lock the whole payload: every
    /// field except `models` must survive verbatim.
    testWidgets('saving models preserves every other provider field',
        (tester) async {
      final fullProvider = <String, dynamic>{
        'id': 7,
        'name': 'Acme',
        'api_key': 'sk-secret',
        'base_url': 'http://acme.local',
        'endpoint_path': '/v1/chat',
        'models': {'gpt-4o': 'GPT-4o'},
        'active_models': {'gpt-4o': true},
        'headers_template': {'X-Api-Key': 'v'},
        'auth_type': 'header',
        'auth_header_name': 'x-api-key',
        'body_template': '{"model":"\${model}"}',
        'response_content_path': 'data.content',
        'response_usage_input_path': 'data.in',
        'response_usage_output_path': 'data.out',
        'response_usage_cost_path': 'data.cost',
        'is_streaming': true,
        'is_active': true,
        'max_retries': 7,
        'timeout_seconds': 12,
        'max_concurrent': 9,
      };
      fake.jsonGet('/providers', [fullProvider]);
      fake.jsonPut('/providers/Acme', fullProvider);

      await withFakeHttp(fake, () async {
        await openProviders(tester, providers: [fullProvider]);
        await chooseMenu(tester, 'Manage Models');
        expect(find.text('Models — Acme'), findsOneWidget);

        final modelId = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == 'Model ID',
        );
        await tester.enterText(modelId, 'gpt-4o-2024-05-13');
        await tester.tap(find.widgetWithText(TextButton, 'Save'));
        await settle(tester);
      });

      expect(fake.callCount('PUT', '/providers/Acme'), 1);
      final expected = Map<String, dynamic>.from(fullProvider)
        ..['models'] = {'gpt-4o': 'gpt-4o-2024-05-13'};
      expect(bodyFor('PUT', '/providers/Acme'), expected);
    });
  });

  /// `_openProviderForm` calls `_saveProvider` only when the form pops a
  /// [ProviderRecord]. A cancel pop must not create or update anything. The
  /// existing add/edit tests only drive the successful submit path.
  group('cancelling the provider form', () {
    testWidgets('backing out of Add Provider creates nothing', (tester) async {
      await withFakeHttp(fake, () async {
        await openProviders(tester, providers: [_providerJson('Existing', id: 2)]);
        await tester.tap(find.byType(FloatingActionButton));
        await settle(tester);
        expect(find.text('Add Provider'), findsOneWidget);

        await tester.tap(find.byType(BackButton));
        await settle(tester);

        expect(find.text('Add Provider'), findsNothing);
        expect(fake.callCount('POST', '/providers'), 0);
        expect(find.text('Existing'), findsOneWidget);
        expect(find.text('Acme saved'), findsNothing);
      });
    });

    testWidgets('backing out of Edit Provider updates nothing', (tester) async {
      await withFakeHttp(fake, () async {
        await openProviders(tester, providers: [_providerJson('Acme', id: 1)]);
        await chooseMenu(tester, 'Edit');
        expect(find.text('Edit Provider'), findsOneWidget);

        await tester.tap(find.byType(BackButton));
        await settle(tester);

        expect(find.text('Edit Provider'), findsNothing);
        expect(fake.callCount('PUT', '/providers/Acme'), 0);
        expect(find.text('Acme'), findsOneWidget);
        expect(find.text('Acme saved'), findsNothing);
      });
    });
  });

  group('test provider', () {
    testWidgets('tests the provider and shows the result dialog', (tester) async {
      fake.jsonPost('/providers/Acme/test', {
        'available': true,
        'latency_ms': 42,
      });

      await withFakeHttp(fake, () async {
        await openProviders(tester, providers: [_providerJson('Acme', id: 1)]);
        await tester.tap(find.byType(PopupMenuButton<String>).first);
        await settle(tester);
        await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Test'));
        await settleTestFlow(tester);

        expect(fake.callCount('POST', '/providers/Acme/test'), 1);
        expect(find.text('Provider OK'), findsOneWidget);
        expect(find.text('Latency: 42 ms'), findsOneWidget);

        await tester.tap(find.widgetWithText(FilledButton, 'OK'));
        await settleTestFlow(tester);
        expect(find.text('Provider OK'), findsNothing);
      });
    });
  });
}
