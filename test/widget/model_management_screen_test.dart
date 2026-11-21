import 'dart:async';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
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

  /// A model id present here has its probe held open on that completer, so a
  /// test can observe the per-row in-flight spinner/disabled state.
  final Map<String, Completer<void>> testGates = <String, Completer<void>>{};

  @override
  Future<Map<String, dynamic>> testModel(String provider, String model) async {
    testedModels.add((provider, model));
    final gate = testGates[model];
    if (gate != null) await gate.future;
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
  Future<void>? saveGate;

  setUp(() {
    service = FakeProviderService();
    popped = null;
    saveError = null;
    saveCalls = 0;
    savedModels = const <String, String>{};
    savedActive = const <String, bool>{};
    saveGate = null;
  });

  Future<void> onSave(
    String name,
    Map<String, String> models,
    Map<String, bool> active,
  ) async {
    saveCalls++;
    savedModels = Map<String, String>.from(models);
    savedActive = Map<String, bool>.from(active);
    if (saveGate != null) await saveGate!;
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
                    provider: ProviderRecord(
                      name: providerName,
                      baseUrl: 'https://api.example.com',
                      models: models,
                      activeModels: activeModels,
                    ),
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
      // The active indicator is a Switch per row: one on, one off.
      final switches = tester.widgetList<Switch>(find.byType(Switch)).toList();
      expect(switches.map((s) => s.value), [true, false]);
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

    testWidgets('Save shows a spinner and ignores taps while onSave is pending',
        (tester) async {
      final gate = Completer<void>();
      saveGate = gate.future;
      await pumpScreen(tester);

      await tester.tap(find.widgetWithText(TextButton, 'Save'));
      await tester.pump();

      expect(
        tester.widget<TextButton>(find.widgetWithText(TextButton, 'Save')).onPressed,
        isNull,
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(saveCalls, 1);
      expect(popped, isNull);

      // The disabled button must not re-enter _save while the write is in flight.
      await tester.tap(find.widgetWithText(TextButton, 'Save'));
      await tester.pump();
      expect(saveCalls, 1);

      gate.complete();
      await tester.pumpAndSettle();
      expect(popped, isA<Map<String, dynamic>>());
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });
  });

  group('ModelManagementScreen test model', () {
    testWidgets('an available result is diagnostic-only: shows latency and '
        'leaves the routing flags untouched', (tester) async {
      await pumpScreen(
        tester,
        activeModels: const <String, bool>{'gpt-4o': false, 'claude': false},
      );

      await tapTest(tester, 1); // claude

      expect(service.testedModels, [('Acme', 'claude')]);
      expect(find.text('Model OK'), findsOneWidget);
      expect(find.text('Latency: 42 ms'), findsOneWidget);
      await dismissDialog(tester);

      // Availability never writes the routing flag: both rows stay inactive.
      await tapSave(tester);
      expect(savedActive, isEmpty);
    });

    testWidgets('an unavailable result leaves an active model active and shows '
        'the backend error', (tester) async {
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
      expect(savedActive['claude'], isTrue);
    });

    testWidgets('a thrown test error leaves an active model active and shows a '
        'snackbar', (tester) async {
      service.testError = Exception('offline');
      await pumpScreen(
        tester,
        activeModels: const <String, bool>{'gpt-4o': true, 'claude': true},
      );

      await tapTest(tester, 1);

      expect(find.text('Exception: offline'), findsOneWidget);
      await tapSave(tester);
      expect(savedActive['claude'], isTrue);
    });

    testWidgets('an empty model name is not tested', (tester) async {
      await pumpScreen(
        tester,
        models: const <String, String>{'': ''},
        activeModels: const <String, bool>{},
      );

      // A blank row cannot be probed until it is named; its button carries
      // the save-first tooltip instead of 'Test model'.
      expect(find.byTooltip('Test model'), findsNothing);
      await tester.tap(find.widgetWithIcon(IconButton, Icons.wifi_find));
      await tester.pumpAndSettle();

      expect(service.testedModels, isEmpty);
      expect(find.text('Model OK'), findsNothing);
      expect(find.text('Model failed'), findsNothing);
    });

    testWidgets('the probed row is busy and guarded while its result is '
        'pending; other rows stay tappable', (tester) async {
      final gate = Completer<void>();
      service.testGates['claude'] = gate;
      await pumpScreen(tester);

      Finder testButtons() => find.byWidgetPredicate(
            (w) => w is IconButton && w.tooltip == 'Test model',
          );

      await tester.tap(testButtons().at(1)); // claude
      await tester.pump();

      expect(testButtons(), findsNWidgets(2));
      expect(tester.widget<IconButton>(testButtons().at(1)).onPressed, isNull);
      expect(tester.widget<IconButton>(testButtons().at(0)).onPressed, isNotNull);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(service.testedModels, [('Acme', 'claude')]);
      expect(find.text('Model OK'), findsNothing);

      // Re-tapping a busy row cannot issue a second probe.
      await tester.tap(testButtons().at(1));
      await tester.pump();
      expect(service.testedModels, [('Acme', 'claude')]);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Model OK'), findsOneWidget);
      await dismissDialog(tester);
      expect(tester.widget<IconButton>(testButtons().at(1)).onPressed, isNotNull);
    });
  });

  /// The real `POST /providers/{name}/test-model/{model}` response carries
  /// `available`, `latency_ms`, `output_tokens` and (on failure) `error`. The
  /// tests above use trimmed payloads, so this group locks the full backend
  /// shape the dialog actually renders — in particular the "Output tokens"
  /// row, which is conditional on the field being non-null, not on success.
  group('ModelManagementScreen test result payload', () {
    testWidgets('a passing probe shows latency and output tokens but leaves '
        'the routing flags untouched', (tester) async {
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
      expect(savedActive, isEmpty);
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
      expect(savedActive['claude'], isTrue);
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
      expect(savedActive['claude'], isTrue);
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
      expect(savedActive['gpt-4o'], isTrue);
    });
  });
}
