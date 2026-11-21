import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/settings/provider_form_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Hand fake for the three [ProviderService] methods the form calls directly.
/// The real service / HTTP client is never exercised, so no network zone is
/// needed and every test stays hermetic.
class FakeProviderService extends ProviderService {
  FakeProviderService() : super(ApiClient());

  final List<ProviderRecord> created = <ProviderRecord>[];
  final List<MapEntry<String, ProviderRecord>> updated =
      <MapEntry<String, ProviderRecord>>[];
  final List<String> tested = <String>[];

  Object? createError;
  Object? updateError;
  Object? testError;
  Map<String, dynamic> testResult = <String, dynamic>{
    'available': true,
    'latency_ms': 42,
  };

  @override
  Future<ProviderRecord> createProvider(ProviderRecord record) async {
    created.add(record);
    if (createError != null) throw createError!;
    return record;
  }

  @override
  Future<ProviderRecord> updateProvider(
      String name, ProviderRecord record) async {
    updated.add(MapEntry(name, record));
    if (updateError != null) throw updateError!;
    return record;
  }

  @override
  Future<Map<String, dynamic>> testProvider(String name,
      {String? model}) async {
    tested.add(name);
    if (testError != null) throw testError!;
    return Map<String, dynamic>.from(testResult);
  }
}

void main() {
  late FakeProviderService service;
  late ProviderRecord? popped;

  ProviderRecord existing({
    int? id = 7,
    String name = 'Acme',
    String baseUrl = 'https://api.acme.test',
    String? apiKey = 'sk-old',
    Map<String, String> headers = const <String, String>{},
  }) =>
      ProviderRecord(
        id: id,
        name: name,
        apiKey: apiKey,
        baseUrl: baseUrl,
        endpointPath: '/v1/chat',
        headersTemplate: headers,
        models: const <String, String>{'m1': 'Model One'},
        activeModels: const <String, bool>{'m1': true},
        authType: 'bearer',
        isActive: true,
        maxRetries: 2,
        timeoutSeconds: 45,
        maxConcurrent: 8,
        isStreaming: true,
      );

  /// Pushes the form on a real Navigator so we can observe the record it
  /// returns via `Navigator.pop(context, record)`. The merged form is long
  /// enough that a default-height surface leaves fields unbuilt (lazy
  /// slivers), and unmounted FormFields are skipped by Form.validate(); use
  /// a tall surface so every field is mounted and validation/save see the
  /// whole form.
  Future<void> pumpForm(WidgetTester tester, {ProviderRecord? provider}) async {
    await tester.binding.setSurfaceSize(const Size(800, 4000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              popped = await Navigator.of(context).push<ProviderRecord>(
                    MaterialPageRoute(
                      builder: (_) => ProviderFormScreen(
                        existing: provider,
                        providerService: service,
                      ),
                    ),
                  );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );

  Future<void> scrollIntoView(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      1000,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
  }

  Future<void> fill(WidgetTester tester, String label, String value) async {
    final finder = field(label);
    await scrollIntoView(tester, finder);
    await tester.enterText(finder, value);
    await tester.pump();
  }

  Future<void> action(WidgetTester tester, String label) async {
    final finder = find.widgetWithText(FilledButton, label);
    await scrollIntoView(tester, finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> tapTest(WidgetTester tester) async {
    final finder = find.widgetWithText(TextButton, 'Test');
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> selectAuthType(WidgetTester tester, String label) async {
    final dropdown = find.byWidgetPredicate(
      (w) =>
          w is DropdownButtonFormField<String> &&
          w.decoration.labelText == 'Auth Type',
    );
    await tester.ensureVisible(dropdown);
    await tester.pump();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  setUp(() {
    service = FakeProviderService();
    popped = null;
  });

  group('ProviderFormScreen add mode', () {
    testWidgets('empty required fields are rejected before any service call',
        (tester) async {
      await pumpForm(tester);

      await action(tester,'Add Provider');

      expect(find.text('Required'), findsNWidgets(2));
      expect(service.created, isEmpty);
      expect(popped, isNull);
      // Still on the form.
      expect(find.text('Add Provider'), findsNWidgets(2)); // title + button
    });

    testWidgets('saves a new provider from the entered fields and pops it',
        (tester) async {
      await pumpForm(tester);
      await fill(tester,'Name *', '  Acme  ');
      await fill(tester,'Base URL *', 'https://api.acme.test');
      await fill(tester,'Endpoint Path', '/v1/chat');
      await fill(tester,'API Key', '  sk-123  ');
      await fill(tester,'Max Retries', '7');
      await fill(tester,'Timeout (sec)', '90');
      await fill(tester,'Max Concurrent', '9');

      await action(tester,'Add Provider');

      expect(service.created, hasLength(1));
      final record = service.created.single;
      expect(record.id, isNull);
      expect(record.name, 'Acme'); // trimmed
      expect(record.baseUrl, 'https://api.acme.test');
      expect(record.endpointPath, '/v1/chat');
      expect(record.apiKey, 'sk-123'); // trimmed
      expect(record.authType, 'bearer');
      expect(record.maxRetries, 7);
      expect(record.timeoutSeconds, 90);
      expect(record.maxConcurrent, 9);
      expect(record.isStreaming, isFalse);
      expect(popped, isNotNull);
      expect(popped!.name, 'Acme');
    });

    testWidgets('auth-type and custom header name are captured',
        (tester) async {
      await pumpForm(tester);
      await fill(tester,'Name *', 'Acme');
      await fill(tester,'Base URL *', 'https://api.acme.test');
      await selectAuthType(tester, 'Custom Header');
      await fill(tester,'Auth Header Name', '  x-api-key  ');

      await action(tester,'Add Provider');

      expect(service.created, hasLength(1));
      expect(service.created.single.authType, 'header');
      expect(service.created.single.authHeaderName, 'x-api-key');
    });

    testWidgets('a create error surfaces a snackbar and keeps the form open',
        (tester) async {
      service.createError = Exception('Server refused');
      await pumpForm(tester);
      await fill(tester,'Name *', 'Acme');
      await fill(tester,'Base URL *', 'https://api.acme.test');

      await action(tester,'Add Provider');

      expect(find.text('Exception: Server refused'), findsOneWidget);
      expect(service.created, hasLength(1)); // attempted exactly once
      expect(popped, isNull);
    });

    /// The Test action is gated behind `if (!_isNew)`: an unsaved provider has
    /// no server record to probe yet. Every existing Test assertion drives edit
    /// mode, so the add-mode guard had no coverage — a regression that showed
    /// Test on a blank new form would be invisible.
    testWidgets('add mode has no Test action and probes nothing',
        (tester) async {
      await pumpForm(tester);

      expect(find.widgetWithText(TextButton, 'Test'), findsNothing);
      expect(service.tested, isEmpty);
    });
  });

  group('ProviderFormScreen edit mode', () {
    testWidgets('prefills the record, keeps the name read-only and updates',
        (tester) async {
      await pumpForm(tester, provider: existing());

      expect(find.text('Edit Provider'), findsOneWidget);
      expect(
        tester.widget<TextField>(field('Name *')).controller!.text,
        'Acme',
      );
      expect(
        tester.widget<TextField>(field('Name *')).readOnly,
        isTrue,
      );
      expect(
        tester.widget<TextField>(field('Base URL *')).controller!.text,
        'https://api.acme.test',
      );

      await action(tester,'Save Changes');

      expect(service.updated, hasLength(1));
      expect(service.updated.single.key, 'Acme');
      final record = service.updated.single.value;
      expect(record.id, 7); // server-owned id preserved
      expect(record.isActive, isTrue);
      expect(record.models, {'m1': 'Model One'});
      expect(record.activeModels, {'m1': true});
      expect(record.maxRetries, 2);
      expect(record.timeoutSeconds, 45);
      expect(record.maxConcurrent, 8);
      expect(record.isStreaming, isTrue);
      expect(popped!.name, 'Acme');
    });

    testWidgets('round-trips existing header templates through the save',
        (tester) async {
      await pumpForm(
        tester,
        provider: existing(headers: const <String, String>{'x-key': 'abc'}),
      );

      await action(tester,'Save Changes');

      expect(service.updated, hasLength(1));
      expect(service.updated.single.value.headersTemplate, {'x-key': 'abc'});
    });

    testWidgets('an update error surfaces a snackbar and does not pop',
        (tester) async {
      service.updateError = Exception('Conflict');
      await pumpForm(tester, provider: existing());

      await action(tester,'Save Changes');

      expect(find.text('Exception: Conflict'), findsOneWidget);
      expect(popped, isNull);
    });

    testWidgets('Test calls testProvider with the name and shows latency',
        (tester) async {
      await pumpForm(tester, provider: existing());

      await tapTest(tester);

      expect(service.tested, ['Acme']);
      expect(find.text('Connection successful'), findsOneWidget);
      expect(find.text('Latency: 42 ms'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pumpAndSettle();
      expect(find.text('Connection successful'), findsNothing);
    });

    testWidgets('an unavailable result shows the backend error',
        (tester) async {
      service.testResult = <String, dynamic>{
        'available': false,
        'error': 'unauthorized',
      };
      await pumpForm(tester, provider: existing());

      await tapTest(tester);

      expect(find.text('Connection failed'), findsOneWidget);
      expect(find.text('unauthorized'), findsOneWidget);
    });

    testWidgets('a thrown test error surfaces a snackbar', (tester) async {
      service.testError = Exception('network down');
      await pumpForm(tester, provider: existing());

      await tapTest(tester);

      expect(find.text('Exception: network down'), findsOneWidget);
    });
  });

  /// These fields change what the saved [ProviderRecord] carries, but only the
  /// Streaming switch is visible in the form. Lock both the user-driven toggle
  /// and the fact that a save must not clobber backend-configured response
  /// mapping it has no widget for.
  group('ProviderFormScreen field mappings', () {
    Future<void> toggleStreaming(WidgetTester tester) async {
      final sw = find.widgetWithText(SwitchListTile, 'Streaming');
      await scrollIntoView(tester, sw);
      await tester.tap(sw);
      await tester.pump();
    }

    testWidgets('toggling Streaming on is saved for a new provider',
        (tester) async {
      await pumpForm(tester);
      await fill(tester, 'Name *', 'Streamy');
      await fill(tester, 'Base URL *', 'https://stream.acme.test');

      expect(
        tester.widget<SwitchListTile>(
          find.widgetWithText(SwitchListTile, 'Streaming'),
        ).value,
        isFalse,
      );
      await toggleStreaming(tester);

      await action(tester, 'Add Provider');

      expect(service.created, hasLength(1));
      expect(service.created.single.isStreaming, isTrue);
    });

    testWidgets('toggling Streaming off is saved for an existing provider',
        (tester) async {
      await pumpForm(tester, provider: existing()); // isStreaming: true

      expect(
        tester.widget<SwitchListTile>(
          find.widgetWithText(SwitchListTile, 'Streaming'),
        ).value,
        isTrue,
      );
      await toggleStreaming(tester);

      await action(tester, 'Save Changes');

      expect(service.updated, hasLength(1));
      expect(service.updated.single.value.isStreaming, isFalse);
    });

    testWidgets('a save preserves advanced response-mapping fields',
        (tester) async {
      await pumpForm(
        tester,
        provider: ProviderRecord(
          id: 12,
          name: 'Acme',
          baseUrl: 'https://api.acme.test',
          endpointPath: '/v1/chat',
          apiKey: 'sk-old',
          headersTemplate: const {'x-key': 'abc'},
          models: const {'m1': 'Model One'},
          activeModels: const {'m1': true},
          authType: 'header',
          authHeaderName: 'x-api-key',
          bodyTemplate: '{"prompt": "\${model}"}',
          responseContentPath: 'data.answer',
          responseUsageInputPath: 'meta.in',
          responseUsageOutputPath: 'meta.out',
          responseUsageCostPath: 'meta.cost',
          isActive: true,
        ),
      );

      await action(tester, 'Save Changes');

      expect(service.updated, hasLength(1));
      final saved = service.updated.single.value;
      // These have no widget in the form: saving must round-trip them unchanged.
      expect(saved.bodyTemplate, '{"prompt": "\${model}"}');
      expect(saved.responseContentPath, 'data.answer');
      expect(saved.responseUsageInputPath, 'meta.in');
      expect(saved.responseUsageOutputPath, 'meta.out');
      expect(saved.responseUsageCostPath, 'meta.cost');
      // The visible fields still round-trip alongside them.
      expect(saved.headersTemplate, {'x-key': 'abc'});
      expect(saved.authHeaderName, 'x-api-key');
      expect(saved.id, 12);
    });
  });

  /// Several fields are pre-filled from [ProviderRecord] defaults but have no
  /// widget in the form (the response-mapping fields and header template), and
  /// [_ProviderFormScreenState._buildRecord] normalizes trimmed strings and
  /// numeric input on every save. Lock the exact record a save produces so a
  /// form refactor cannot silently change these backend-facing values.
  group('ProviderFormScreen defaults and normalization', () {
    testWidgets('a new provider save carries the full set of form defaults',
        (tester) async {
      await pumpForm(tester);
      await fill(tester, 'Name *', 'Acme');
      await fill(tester, 'Base URL *', 'https://api.acme.test');

      await action(tester, 'Add Provider');

      expect(service.created, hasLength(1));
      final record = service.created.single;
      expect(record.endpointPath, '/chat/completions');
      expect(record.authType, 'bearer');
      expect(record.apiKey, isNull);
      // Cleared/empty strings that must round-trip explicitly are sent as ''
      // so a reset persists instead of keeping a stale server value.
      expect(record.authHeaderName, isEmpty);
      expect(
        record.bodyTemplate,
        '{"model": "\${model}", "messages": \${messages_json}, '
        '"temperature": \${temperature}, "max_tokens": \${max_tokens}}',
      );
      expect(record.responseContentPath, 'choices.0.message.content');
      expect(record.responseUsageInputPath, 'usage.prompt_tokens');
      expect(record.responseUsageOutputPath, 'usage.completion_tokens');
      expect(record.responseUsageCostPath, isEmpty);
      expect(record.headersTemplate, isEmpty);
      expect(record.models, isEmpty);
      expect(record.activeModels, isEmpty);
      expect(record.isStreaming, isFalse);
      expect(record.isActive, isFalse);
      expect(record.maxRetries, 3);
      expect(record.timeoutSeconds, 60);
      expect(record.maxConcurrent, 5);
    });

    testWidgets('non-numeric numeric fields are rejected with validation '
        'feedback', (tester) async {
      await pumpForm(tester);
      await fill(tester, 'Name *', 'Acme');
      await fill(tester, 'Base URL *', 'https://api.acme.test');
      await fill(tester, 'Max Retries', 'not-a-number');
      await fill(tester, 'Timeout (sec)', '');
      await fill(tester, 'Max Concurrent', '12abc');

      await action(tester, 'Add Provider');

      // The merged form validates instead of the old `int.tryParse(...) ??`
      // silent fallback: no save is issued and every bad field is flagged.
      expect(service.created, isEmpty);
      expect(find.text('Enter a positive whole number'), findsNWidgets(3));
      expect(popped, isNull);
    });

    testWidgets('clearing optional strings on edit normalizes apiKey to null '
        'and the header name to empty', (tester) async {
      await pumpForm(
        tester,
        provider: ProviderRecord(
          id: 7,
          name: 'Acme',
          apiKey: 'sk-old',
          baseUrl: 'https://api.acme.test',
          endpointPath: '/v1/chat',
          authType: 'header',
          authHeaderName: 'x-api-key',
        ),
      );
      await fill(tester, 'API Key', '');
      await fill(tester, 'Auth Header Name', '');

      await action(tester, 'Save Changes');

      expect(service.updated, hasLength(1));
      expect(service.updated.single.value.apiKey, isNull);
      // The header name is sent as '' so the reset persists (an absent key
      // would keep the stale server-side name).
      expect(service.updated.single.value.authHeaderName, isEmpty);
    });

    testWidgets('multi-line headers and colons in values round-trip',
        (tester) async {
      await pumpForm(
        tester,
        provider: existing(headers: const <String, String>{
          'X-Api-Key': 'abc:def:ghi',
          'X-Region': '  eu-west  ',
        }),
      );

      await action(tester, 'Save Changes');

      expect(service.updated, hasLength(1));
      // Each entry is rendered as "key: value" on its own line and re-parsed
      // at the first colon, so embedded colons survive and surrounding
      // whitespace is trimmed from both halves.
      expect(service.updated.single.value.headersTemplate, {
        'X-Api-Key': 'abc:def:ghi',
        'X-Region': 'eu-west',
      });
    });

    /// There is no header-template TextField in the form: the controller is
    /// seeded from the existing record as `"key: value"` lines and re-parsed
    /// on save. The merged form validates each line inline (mirroring the
    /// parser's rule) instead of the old silent drop: a server-supplied
    /// header with an empty key blocks the save with feedback.
    testWidgets('a server header with an empty key is rejected with '
        'validation feedback', (tester) async {
      await pumpForm(
        tester,
        provider: existing(headers: const <String, String>{
          '': 'dropped',
          'X-Good': 'yes',
        }),
      );

      await action(tester, 'Save Changes');

      expect(service.updated, isEmpty);
      expect(
        find.text('One "Name: value" per line — ": dropped" has no header name'),
        findsOneWidget,
      );
      expect(popped, isNull);
    });
  });
}
