import 'dart:async';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/settings/tabs/providers_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Hand fake for the one service method ProvidersTab calls directly. The real
/// [ProviderService] is never exercised here, so no HTTP zone is needed.
class FakeProviderService extends ProviderService {
  FakeProviderService() : super(ApiClient());

  Map<String, dynamic> result = <String, dynamic>{
    'available': true,
    'latency_ms': 42,
  };
  Object? errorToThrow;
  final List<String> tested = <String>[];

  /// When set, [testProvider] waits on this future before returning so tests
  /// can hold the tab in its "Testing Provider..." in-flight state.
  Future<void>? resultGate;

  @override
  Future<Map<String, dynamic>> testProvider(String name,
      {String? model}) async {
    tested.add(name);
    if (resultGate != null) await resultGate!;
    if (errorToThrow != null) throw errorToThrow!;
    return Map<String, dynamic>.from(result);
  }
}

class ProviderCallbacks {
  final List<String> calls = <String>[];

  Future<void> delete(String name) async => calls.add('delete:$name');
  void edit(ProviderRecord p) => calls.add('edit:${p.name}');
  void add() => calls.add('add');
  void manageModels(ProviderRecord p) => calls.add('models:${p.name}');
}

void main() {
  late ProviderCallbacks cb;
  late FakeProviderService service;

  ProviderRecord provider({
    String name = 'OpenAI',
    String baseUrl = 'https://api.openai.com',
    String endpointPath = '/v1/chat',
    String authType = 'bearer',
    bool isActive = true,
    Map<String, String>? models,
    Map<String, bool>? activeModels,
  }) =>
      ProviderRecord(
        name: name,
        baseUrl: baseUrl,
        endpointPath: endpointPath,
        authType: authType,
        isActive: isActive,
        models: models ?? {'gpt-4': 'gpt-4o', 'gpt-3': 'gpt-3.5'},
        activeModels: activeModels ?? const <String, bool>{},
      );

  Future<void> pumpProviders(
    WidgetTester tester,
    List<ProviderRecord> providers, {
    ProviderService? providerService,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProvidersTab(
            providers: providers,
            onDelete: cb.delete,
            onEdit: cb.edit,
            onAdd: cb.add,
            onManageModels: cb.manageModels,
            providerService: providerService,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> chooseMenuAction(WidgetTester tester, String action) async {
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PopupMenuItem<String>, action));
    await tester.pumpAndSettle();
  }

  /// Bounded-pump variant of [chooseMenuAction] for the 'Test' action. The
  /// merged probe flow raises a non-dismissible "Testing Provider..."
  /// progress dialog whose close uses the builder-captured context: an
  /// immediately-resolving fake finishes before the builder's first frame,
  /// so the spinner stays mounted behind the result dialog and
  /// `pumpAndSettle` would never finish. Bounded pumps build both dialogs
  /// deterministically without settling on the stuck spinner.
  Future<void> chooseTestAction(WidgetTester tester) async {
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Test'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  Future<void> settlePop(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  setUp(() {
    cb = ProviderCallbacks();
    service = FakeProviderService();
  });

  group('ProvidersTab empty state', () {
    testWidgets('prompts to add a provider and fires onAdd', (tester) async {
      await pumpProviders(tester, <ProviderRecord>[]);

      expect(find.text('No providers configured'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byType(PopupMenuButton<String>), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'Add Provider'));
      await tester.pumpAndSettle();

      expect(cb.calls, ['add']);
    });
  });

  group('ProvidersTab rendering', () {
    testWidgets('shows url, auth type, model count and streaming in the '
        'subtitle', (tester) async {
      await pumpProviders(tester, [provider()]);

      expect(
        find.text('https://api.openai.com/v1/chat\n'
            'Auth: bearer | Models: 2 | Streaming: off'),
        findsOneWidget,
      );
      expect(find.text('OpenAI'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });

    testWidgets(
        'marks the backend-selected active router with a green check, not '
        'every marked-active provider', (tester) async {
      await pumpProviders(tester, [
        provider(name: 'Active', isActive: true),
        provider(name: 'Idle', isActive: false),
        provider(
          name: 'HasActiveModel',
          isActive: false,
          models: {'m': 'm-id'},
          activeModels: {'m': true},
        ),
      ]);

      // Routing mirrors the backend's get_active_provider: the first-by-name
      // provider with an active model wins over a merely marked-active one.
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byIcon(Icons.cloud), findsNWidgets(2));
      expect(find.textContaining('Marked active, not selected'), findsOneWidget);
    });
  });

  group('ProvidersTab menu actions', () {
    testWidgets('Edit and Manage Models fire their callbacks', (tester) async {
      await pumpProviders(tester, [provider()], providerService: service);

      await chooseMenuAction(tester, 'Edit');
      expect(cb.calls, ['edit:OpenAI']);

      await chooseMenuAction(tester, 'Manage Models');
      expect(cb.calls, ['edit:OpenAI', 'models:OpenAI']);
    });

    testWidgets('Test is a no-op when no service is supplied', (tester) async {
      await pumpProviders(tester, [provider()]);

      await chooseMenuAction(tester, 'Test');

      expect(find.text('Testing Provider...'), findsNothing);
      expect(cb.calls, isEmpty);
    });
  });

  group('ProvidersTab test connection', () {
    testWidgets('an available provider shows latency and a success dialog',
        (tester) async {
      await pumpProviders(tester, [provider()], providerService: service);

      await chooseTestAction(tester);

      expect(service.tested, ['OpenAI']);
      expect(find.text('Provider OK'), findsOneWidget);
      expect(find.text('Provider: OpenAI'), findsOneWidget);
      expect(find.text('Latency: 42 ms'), findsOneWidget);
      expect(find.text('Model failed'), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await settlePop(tester);
      expect(find.text('Provider OK'), findsNothing);
    });

    testWidgets('an unavailable provider shows the server error',
        (tester) async {
      service.result = <String, dynamic>{
        'available': false,
        'error': 'connection refused',
      };
      await pumpProviders(tester, [provider()], providerService: service);

      await chooseTestAction(tester);

      expect(find.text('Provider failed'), findsOneWidget);
      expect(find.text('connection refused'), findsOneWidget);
    });

    testWidgets('a thrown test error surfaces a snackbar', (tester) async {
      service.errorToThrow = StateError('service exploded');
      // Hold the probe open so the progress dialog builds before the throw;
      // an immediately-thrown fake would resolve before the dialog builder's
      // first frame and leave its spinner mounted (see chooseTestAction).
      final gate = Completer<void>();
      service.resultGate = gate.future;
      await pumpProviders(tester, [provider()], providerService: service);

      await chooseTestAction(tester);
      expect(find.text('Testing Provider...'), findsOneWidget);

      gate.complete();
      await settlePop(tester);

      expect(find.text('Testing Provider...'), findsNothing);
      expect(find.textContaining('Test failed:'), findsOneWidget);
      expect(find.textContaining('service exploded'), findsOneWidget);
    });

    // Every other test above resolves testProvider immediately, so the
    // "Testing Provider..." dialog was never observed. Hold the fake open to
    // lock the real in-flight state and its dismissal on both outcomes.
    Future<void> startPendingTest(WidgetTester tester) async {
      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Test'));
      // Do not pumpAndSettle here: the pending dialog's CircularProgressIndicator
      // animates forever, so settling would time out.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
    }

    Future<void> settleAfterGate(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
    }

    testWidgets('shows the Testing Provider dialog while the check is in '
        'flight, then the result', (tester) async {
      final gate = Completer<void>();
      service.resultGate = gate.future;
      await pumpProviders(tester, [provider()], providerService: service);

      await startPendingTest(tester);

      expect(service.tested, ['OpenAI']);
      expect(find.text('Testing Provider...'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Provider OK'), findsNothing);

      gate.complete();
      await settleAfterGate(tester);

      expect(find.text('Testing Provider...'), findsNothing);
      expect(find.text('Provider OK'), findsOneWidget);
      expect(find.text('Provider: OpenAI'), findsOneWidget);
      expect(find.text('Latency: 42 ms'), findsOneWidget);
    });

    testWidgets('a failing pending test dismisses the dialog and shows a '
        'snackbar', (tester) async {
      final gate = Completer<void>();
      service.resultGate = gate.future;
      service.errorToThrow = StateError('service exploded');
      await pumpProviders(tester, [provider()], providerService: service);

      await startPendingTest(tester);

      expect(find.text('Testing Provider...'), findsOneWidget);

      gate.complete();
      await settleAfterGate(tester);

      expect(find.text('Testing Provider...'), findsNothing);
      expect(find.text('Provider OK'), findsNothing);
      expect(find.textContaining('Test failed:'), findsOneWidget);
      expect(find.textContaining('service exploded'), findsOneWidget);
    });
  });

  group('ProvidersTab delete', () {
    testWidgets('cancelling the confirmation does not delete', (tester) async {
      await pumpProviders(tester, [provider()]);

      await chooseMenuAction(tester, 'Delete');
      expect(find.text('Delete Provider'), findsOneWidget);
      expect(find.text('Are you sure you want to delete "OpenAI"?'),
          findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(cb.calls, isEmpty);
    });

    testWidgets('confirming deletes the selected provider name',
        (tester) async {
      await pumpProviders(tester, [provider()]);

      await chooseMenuAction(tester, 'Delete');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(cb.calls, ['delete:OpenAI']);
    });
  });
}
