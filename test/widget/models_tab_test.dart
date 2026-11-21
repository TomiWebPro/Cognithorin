import 'dart:async';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/settings/tabs/models_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Hand fake for the single service method ModelsTab calls directly. The real
/// [ProviderService] is never exercised, so no HTTP zone is needed.
class FakeModelService extends ProviderService {
  FakeModelService() : super(ApiClient());

  Map<String, dynamic> result = <String, dynamic>{
    'available': true,
    'latency_ms': 42,
  };
  Object? errorToThrow;
  final List<String> tested = <String>[];

  /// When set, the probe waits on this future before returning, holding the
  /// row's Test button in its in-flight spinner/disabled state.
  Future<void>? testGate;

  @override
  Future<Map<String, dynamic>> testModel(String provider, String model) async {
    tested.add('$provider/$model');
    if (testGate != null) await testGate!;
    if (errorToThrow != null) throw errorToThrow!;
    return Map<String, dynamic>.from(result);
  }
}

void main() {
  late FakeModelService service;
  late int reloads;

  ProviderRecord provider({
    String name = 'OpenAI',
    Map<String, String>? models,
    Map<String, bool>? activeModels,
  }) =>
      ProviderRecord(
        name: name,
        baseUrl: 'https://api.example.com',
        endpointPath: '/v1/chat',
        authType: 'bearer',
        isActive: true,
        models: models ?? <String, String>{'gpt-4': 'gpt-4o'},
        activeModels: activeModels ?? const <String, bool>{},
      );

  setUp(() {
    service = FakeModelService();
    reloads = 0;
  });

  Future<void> pumpModels(
    WidgetTester tester,
    List<ProviderRecord> providers,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ModelsTab(
            providers: providers,
            providerService: service,
            onReload: () => reloads++,
            onManageModels: (_) {},
            onOpenProviders: () {},
            onToggleActive: (_, _, _) async {},
          ),
        ),
      ),
    );
    await pumpSettled(tester);
  }

  group('ModelsTab rendering', () {
    testWidgets('shows the empty states and their hints', (tester) async {
      // With no providers at all the tab routes to the Providers tab.
      await pumpModels(tester, <ProviderRecord>[]);

      expect(find.text('No providers configured'), findsOneWidget);
      expect(
        find.text('Add a provider, then manage its models'),
        findsOneWidget,
      );

      // With providers but no models anywhere the tab offers Manage models.
      await pumpModels(tester, [
        provider(models: <String, String>{}),
      ]);

      expect(find.text('No models configured'), findsOneWidget);
      expect(find.text('Add models from a provider'), findsOneWidget);
    });

    testWidgets('lists every model across providers with active state',
        (tester) async {
      await pumpModels(tester, [
        provider(
          models: {'gpt-4': 'gpt-4o', 'gpt-3': 'gpt-3.5'},
          activeModels: {'gpt-4': true},
        ),
        provider(
          name: 'Anthropic',
          models: {'claude': 'claude-3'},
        ),
      ]);

      expect(find.text('gpt-4'), findsOneWidget);
      expect(find.text('gpt-3'), findsOneWidget);
      expect(find.text('claude'), findsOneWidget);
      expect(find.text('OpenAI  |  gpt-4o'), findsOneWidget);
      expect(find.text('Anthropic  |  claude-3'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_unchecked), findsNWidgets(2));
    });
  });

  group('ModelsTab active-state resync', () {
    testWidgets('mirrors a changed isActive into the local icon',
        (tester) async {
      await pumpModels(tester, [
        provider(
          models: {'gpt-4': 'gpt-4o'},
          activeModels: {'gpt-4': true},
        ),
      ]);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_unchecked), findsNothing);

      // The parent flips the model's active flag (e.g. after a save) and the
      // list rebuilds with the same single entry at the same position.
      // _ModelEntry keeps a local copy of `active`, so didUpdateWidget is the
      // only thing that can refresh it — without it the stale icon lingers.
      await pumpModels(tester, [
        provider(
          models: {'gpt-4': 'gpt-4o'},
          activeModels: {'gpt-4': false},
        ),
      ]);

      expect(find.byIcon(Icons.radio_button_unchecked), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNothing);
    });
  });

  group('ModelsTab test connection', () {
    testWidgets(
        'an available model result is diagnostic-only and leaves the '
        'active flag untouched', (tester) async {
      service.result = {
        'available': true,
        'latency_ms': 123,
        'output_tokens': 7,
      };
      await pumpModels(tester, [provider()]);

      await tester.tap(find.byIcon(Icons.wifi_find));
      await pumpSettled(tester);

      expect(service.tested, ['OpenAI/gpt-4']);
      expect(reloads, 1);
      expect(find.text('Model OK'), findsOneWidget);
      expect(find.text('Latency: 123 ms'), findsOneWidget);
      expect(find.text('Output tokens: 7'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pumpAndSettle();
      // Availability never overwrites the persisted routing flag: the row
      // started inactive and stays inactive.
      expect(find.byIcon(Icons.radio_button_unchecked), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNothing);
    });

    /// The result dialog also identifies *which* provider/model was probed.
    /// Every other test in this group uses the same OpenAI/gpt-4 fixture, so
    /// the identity rows (`Provider:` and `Model: name (id)`) could be swapped
    /// or dropped without a single assertion failing. Use a distinct provider
    /// and model id here so both rows are locked unambiguously.
    testWidgets('the result dialog names the provider and model id',
        (tester) async {
      service.result = {'available': true, 'latency_ms': 9};
      await pumpModels(tester, [
        provider(
          name: 'Anthropic',
          models: {'claude-3': 'Claude 3 Opus'},
        ),
      ]);

      await tester.tap(find.byIcon(Icons.wifi_find));
      await pumpSettled(tester);

      expect(service.tested, ['Anthropic/claude-3']);
      expect(find.text('Provider: Anthropic'), findsOneWidget);
      expect(find.text('Model: claude-3 (Claude 3 Opus)'), findsOneWidget);
    });

    testWidgets(
        'an unavailable model result is diagnostic-only and leaves the '
        'active flag untouched', (tester) async {
      service.result = {'available': false, 'error': 'quota exceeded'};
      await pumpModels(tester, [
        provider(activeModels: {'gpt-4': true}),
      ]);

      await tester.tap(find.byIcon(Icons.wifi_find));
      await pumpSettled(tester);

      expect(service.tested, ['OpenAI/gpt-4']);
      expect(reloads, 1);
      expect(find.text('Model failed'), findsOneWidget);
      expect(find.text('quota exceeded'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pumpAndSettle();
      // The row started active and stays active despite the failed probe.
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_unchecked), findsNothing);
    });

    testWidgets(
        'a thrown error shows a snackbar and leaves the active flag untouched',
        (tester) async {
      service.errorToThrow = 'boom';
      await pumpModels(tester, [
        provider(activeModels: {'gpt-4': true}),
      ]);

      await tester.tap(find.byIcon(Icons.wifi_find));
      await pumpSettled(tester);

      expect(service.tested, ['OpenAI/gpt-4']);
      expect(find.text('boom'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_unchecked), findsNothing);
      // onReload is only called on a returned result, not on a thrown error.
      expect(reloads, 0);
    });

    testWidgets('the Test button is disabled with a spinner while pending',
        (tester) async {
      final gate = Completer<void>();
      service.testGate = gate.future;
      await pumpModels(tester, [provider()]);

      Finder testButton() => find.byWidgetPredicate(
            (w) => w is IconButton && w.tooltip == 'Test connection',
          );

      await tester.tap(testButton());
      await tester.pump();

      expect(tester.widget<IconButton>(testButton()).onPressed, isNull);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(service.tested, ['OpenAI/gpt-4']);
      expect(reloads, 0);
      expect(find.text('Model OK'), findsNothing);

      // A disabled Test button cannot issue a second probe.
      await tester.tap(testButton());
      await tester.pump();
      expect(service.tested, ['OpenAI/gpt-4']);

      gate.complete();
      await pumpSettled(tester);
      expect(find.text('Model OK'), findsOneWidget);
      expect(reloads, 1);
      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(testButton()).onPressed, isNotNull);
    });
  });
}
