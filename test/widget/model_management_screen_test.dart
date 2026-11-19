import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/settings/model_management_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Hand fake for the only ProviderService method this screen calls directly.
/// No HTTP client is exercised, so every test stays hermetic.
class FakeProviderService extends ProviderService {
  FakeProviderService() : super(ApiClient());

  final List<(String, String)> testedModels = <(String, String)>[];
  Map<String, dynamic> testResult = <String, dynamic>{
    'available': true,
    'latency_ms': 42,
  };
  Object? testError;

  @override
  Future<Map<String, dynamic>> testModel(String provider, String model) async {
    testedModels.add((provider, model));
    if (testError != null) throw testError!;
    return Map<String, dynamic>.from(testResult);
  }
}

void main() {
  late FakeProviderService service;
  late Object? popped;
  late Object? saveError;
  late int saveCalls;
  late Map<String, String> savedModels;
  late Map<String, bool> savedActive;

  setUp(() {
    service = FakeProviderService();
    popped = null;
    saveError = null;
    saveCalls = 0;
    savedModels = const <String, String>{};
    savedActive = const <String, bool>{};
  });

  Future<void> onSave(
    String name,
    Map<String, String> models,
    Map<String, bool> active,
  ) async {
    saveCalls++;
    savedModels = Map<String, String>.from(models);
    savedActive = Map<String, bool>.from(active);
    if (saveError != null) throw saveError!;
  }

  /// Pushes the screen on a real Navigator so the snapshot it pops with can
  /// be observed through [popped].
  Future<void> pumpScreen(
    WidgetTester tester, {
    Map<String, String> models = const <String, String>{
      'gpt-4o': 'GPT-4o',
      'claude': 'Claude',
    },
    Map<String, bool> activeModels = const <String, bool>{'gpt-4o': true},
    String providerName = 'Acme',
  }) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              popped = await Navigator.of(context).push<Object?>(
                MaterialPageRoute(
                  builder: (_) => ModelManagementScreen(
                    providerName: providerName,
                    models: models,
                    activeModels: activeModels,
                    providerService: service,
                    onSave: onSave,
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

  Future<void> tapDelete(WidgetTester tester, int index) async {
    await tester.tap(find.widgetWithIcon(IconButton, Icons.delete).at(index));
    await tester.pumpAndSettle();
  }

  Future<void> tapTest(WidgetTester tester, int index) async {
    await tester.tap(find.byTooltip('Test model').at(index));
    await tester.pumpAndSettle();
  }

  Future<void> dismissDialog(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'OK'));
    await tester.pumpAndSettle();
  }

  Future<void> tapSave(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();
  }

  group('ModelManagementScreen rendering', () {
    testWidgets('prefills name/id fields and reflects the active flags',
        (tester) async {
      await pumpScreen(tester);

      expect(find.text('Models — Acme'), findsOneWidget);
      expect(field('Model Name'), findsNWidgets(2));
      expect(field('Model ID'), findsNWidgets(2));
      expect(
        tester.widget<TextField>(field('Model Name').at(0)).controller!.text,
        'gpt-4o',
      );
      expect(
        tester.widget<TextField>(field('Model ID').at(0)).controller!.text,
        'GPT-4o',
      );
      // One active (check) and one inactive (empty circle) indicator.
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_unchecked), findsOneWidget);
      expect(saveCalls, 0);
    });

    testWidgets('the empty state adds a model that is saved on Save',
        (tester) async {
      await pumpScreen(tester, models: const {}, activeModels: const {});

      expect(find.text('No models configured'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Add Model'));
      await tester.pumpAndSettle();

      expect(find.text('No models configured'), findsNothing);
      expect(field('Model Name'), findsOneWidget);
      await tester.enterText(field('Model Name'), 'new-model');
      await tester.enterText(field('Model ID'), 'New Model');

      await tapSave(tester);

      expect(savedModels, {'new-model': 'New Model'});
      expect(savedActive, isEmpty);
    });
  });

  group('ModelManagementScreen save', () {
    testWidgets('Save passes current data to onSave and pops its snapshot',
        (tester) async {
      await pumpScreen(tester);

      await tapSave(tester);

      expect(saveCalls, 1);
      expect(savedModels, {'gpt-4o': 'GPT-4o', 'claude': 'Claude'});
      expect(savedActive, {'gpt-4o': true});
      expect(popped, isA<Map<String, dynamic>>());
      final result = popped! as Map<String, dynamic>;
      expect(result['models'], savedModels);
      expect(result['activeModels'], savedActive);
    });

    testWidgets('editing a model id is reflected in the saved data',
        (tester) async {
      await pumpScreen(tester);

      await tester.enterText(field('Model ID').at(0), 'GPT-4o-2024');
      await tapSave(tester);

      expect(savedModels['gpt-4o'], 'GPT-4o-2024');
    });

    testWidgets('removing a model drops it from both saved maps',
        (tester) async {
      await pumpScreen(tester);

      // Index 0 is the active gpt-4o entry.
      await tapDelete(tester, 0);

      expect(field('Model Name'), findsOneWidget);
      await tapSave(tester);
      expect(savedModels, {'claude': 'Claude'});
      expect(savedActive, isEmpty);
    });

    testWidgets('a save error shows a snackbar and keeps the screen open',
        (tester) async {
      saveError = Exception('storage down');
      await pumpScreen(tester);

      await tapSave(tester);

      expect(find.text('Exception: storage down'), findsOneWidget);
      expect(saveCalls, 1);
      expect(popped, isNull);
    });
  });

  group('ModelManagementScreen test model', () {
    testWidgets('an available result activates the model and shows latency',
        (tester) async {
      await pumpScreen(
        tester,
        activeModels: const <String, bool>{'gpt-4o': false, 'claude': false},
      );

      await tapTest(tester, 1); // claude

      expect(service.testedModels, [('Acme', 'claude')]);
      expect(find.text('Model OK'), findsOneWidget);
      expect(find.text('Latency: 42 ms'), findsOneWidget);
      await dismissDialog(tester);

      await tapSave(tester);
      expect(savedActive['claude'], isTrue);
    });

    testWidgets('an unavailable result deactivates the model and shows the '
        'backend error', (tester) async {
      service.testResult = <String, dynamic>{
        'available': false,
        'error': 'bad key',
      };
      await pumpScreen(
        tester,
        activeModels: const <String, bool>{'gpt-4o': true, 'claude': true},
      );

      await tapTest(tester, 1);

      expect(find.text('Model failed'), findsOneWidget);
      expect(find.text('bad key'), findsOneWidget);
      await dismissDialog(tester);

      await tapSave(tester);
      expect(savedActive['claude'], isFalse);
    });

    testWidgets('a thrown test error deactivates the model and shows a '
        'snackbar', (tester) async {
      service.testError = Exception('offline');
      await pumpScreen(
        tester,
        activeModels: const <String, bool>{'gpt-4o': true, 'claude': true},
      );

      await tapTest(tester, 1);

      expect(find.text('Exception: offline'), findsOneWidget);
      await tapSave(tester);
      expect(savedActive['claude'], isFalse);
    });

    testWidgets('an empty model name is not tested', (tester) async {
      await pumpScreen(
        tester,
        models: const <String, String>{'': ''},
        activeModels: const <String, bool>{},
      );

      await tapTest(tester, 0);

      expect(service.testedModels, isEmpty);
      expect(find.text('Model OK'), findsNothing);
      expect(find.text('Model failed'), findsNothing);
    });
  });

  /// The real `POST /providers/{name}/test-model/{model}` response carries
  /// `available`, `latency_ms`, `output_tokens` and (on failure) `error`. The
  /// tests above use trimmed payloads, so this group locks the full backend
  /// shape the dialog actually renders — in particular the "Output tokens"
  /// row, which is conditional on the field being non-null, not on success.
  group('ModelManagementScreen test result payload', () {
    testWidgets('a passing probe shows latency and output tokens and activates '
        'the model', (tester) async {
      service.testResult = <String, dynamic>{
        'available': true,
        'latency_ms': 42.6,
        'output_tokens': 1,
      };
      await pumpScreen(
        tester,
        activeModels: const <String, bool>{'gpt-4o': false, 'claude': false},
      );

      await tapTest(tester, 0); // gpt-4o

      expect(service.testedModels, [('Acme', 'gpt-4o')]);
      // 42.6 ms is rendered with toStringAsFixed(0), i.e. rounded to 43 ms.
      expect(find.text('Latency: 43 ms'), findsOneWidget);
      expect(find.text('Output tokens: 1'), findsOneWidget);
      expect(find.text('Model failed'), findsNothing);
      await dismissDialog(tester);

      await tapSave(tester);
      expect(savedActive['gpt-4o'], isTrue);
    });

    testWidgets('a failed probe still shows its token count and the backend '
        'error', (tester) async {
      service.testResult = <String, dynamic>{
        'available': false,
        'latency_ms': 12,
        'output_tokens': 3,
        'error': 'Expected 1 token, got 3',
      };
      await pumpScreen(
        tester,
        activeModels: const <String, bool>{'gpt-4o': true, 'claude': true},
      );

      await tapTest(tester, 1); // claude

      expect(find.text('Model failed'), findsOneWidget);
      expect(find.text('Latency: 12 ms'), findsOneWidget);
      expect(find.text('Output tokens: 3'), findsOneWidget);
      expect(find.text('Expected 1 token, got 3'), findsOneWidget);
      await dismissDialog(tester);

      await tapSave(tester);
      expect(savedActive['claude'], isFalse);
    });

    testWidgets('an exception payload omits latency but shows a zero token '
        'count and the error', (tester) async {
      service.testResult = <String, dynamic>{
        'available': false,
        'latency_ms': null,
        'output_tokens': 0,
        'error': 'connection refused',
      };
      await pumpScreen(
        tester,
        activeModels: const <String, bool>{'gpt-4o': true, 'claude': true},
      );

      await tapTest(tester, 1);

      expect(find.text('Model failed'), findsOneWidget);
      expect(find.textContaining('Latency:'), findsNothing);
      // The row is keyed on `!= null`, so a real zero is still displayed.
      expect(find.text('Output tokens: 0'), findsOneWidget);
      expect(find.text('connection refused'), findsOneWidget);
      await dismissDialog(tester);

      await tapSave(tester);
      expect(savedActive['claude'], isFalse);
    });

    testWidgets('a payload without "available" is treated as unavailable',
        (tester) async {
      service.testResult = <String, dynamic>{
        'latency_ms': 7,
        'output_tokens': 1,
      };
      await pumpScreen(
        tester,
        activeModels: const <String, bool>{'gpt-4o': true, 'claude': true},
      );

      await tapTest(tester, 0);

      expect(find.text('Model failed'), findsOneWidget);
      expect(find.text('Latency: 7 ms'), findsOneWidget);
      expect(find.text('Output tokens: 1'), findsOneWidget);
      await dismissDialog(tester);

      await tapSave(tester);
      expect(savedActive['gpt-4o'], isFalse);
    });
  });
}
