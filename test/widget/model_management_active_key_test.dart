import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/settings/model_management_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The active-flag map (`activeModels`) is keyed by the model's *name* — the
/// `models` map key — not the id shown in the second field. The name field is
/// editable, and the merged screen (build/fe-settings) migrates the flag on
/// rename: `_renameModel` carries the activation flag (and any diagnostic test
/// result) to the new name, `_save` rebuilds both maps from the edited labels,
/// `_remove` drops the row's current label, and the active indicator is a
/// `Switch` ("Active model — route agent requests to it") instead of a static
/// check icon. A renamed-but-unsaved row cannot be probed (`canTest` is
/// false), so its test button is disabled with a "Save this model before
/// testing it" tooltip.
///
/// These tests lock that fixed contract. The screen is driven through a hand
/// fake, so no HTTP client or platform channel is used.
class FakeProviderService extends ProviderService {
  FakeProviderService() : super(ApiClient());

  final List<(String, String)> testedModels = <(String, String)>[];
  Map<String, dynamic> testResult = <String, dynamic>{
    'available': true,
    'latency_ms': 42,
  };

  @override
  Future<Map<String, dynamic>> testModel(String provider, String model) async {
    testedModels.add((provider, model));
    return Map<String, dynamic>.from(testResult);
  }
}

void main() {
  late FakeProviderService service;
  late Object? popped;
  late Map<String, String> savedModels;
  late Map<String, bool> savedActive;

  setUp(() {
    service = FakeProviderService();
    popped = null;
    savedModels = const <String, String>{};
    savedActive = const <String, bool>{};
  });

  Future<void> onSave(
    String name,
    Map<String, String> models,
    Map<String, bool> active,
  ) async {
    savedModels = Map<String, String>.from(models);
    savedActive = Map<String, bool>.from(active);
  }

  Future<void> pumpScreen(
    WidgetTester tester, {
    Map<String, String> models = const <String, String>{
      'gpt-4o': 'GPT-4o',
      'claude': 'Claude',
    },
    Map<String, bool> activeModels = const <String, bool>{'gpt-4o': true},
  }) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              popped = await Navigator.of(context).push<Object?>(
                MaterialPageRoute(
                  builder: (_) => ModelManagementScreen(
                    providerName: 'Acme',
                    models: models,
                    activeModels: activeModels,
                    provider: ProviderRecord(
                      name: 'Acme',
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

  String nameAt(WidgetTester tester, int index) =>
      tester.widget<TextField>(field('Model Name').at(index)).controller!.text;

  Future<void> tapSave(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();
  }

  Switch activeSwitch(WidgetTester tester, int index) =>
      tester.widget<Switch>(find.byType(Switch).at(index));

  group('renaming a model migrates its active flag', () {
    testWidgets('renaming an active model moves the active flag to the new key',
        (tester) async {
      await pumpScreen(tester);
      expect(activeSwitch(tester, 0).value, isTrue);

      await tester.enterText(field('Model Name').at(0), 'gpt-4o-renamed');
      await tester.pumpAndSettle();

      // The migrated flag keeps the row's switch on under the edited name.
      expect(nameAt(tester, 0), 'gpt-4o-renamed');
      expect(activeSwitch(tester, 0).value, isTrue);

      await tapSave(tester);

      // _save rebuilds `models` from the edited labels and _activeModels (now
      // keyed by the new name): no orphaned pre-rename key is persisted.
      expect(savedModels, {'gpt-4o-renamed': 'GPT-4o', 'claude': 'Claude'});
      expect(savedActive, {'gpt-4o-renamed': true});

      final result = popped! as Map<String, dynamic>;
      expect(result['models'], savedModels);
      expect(result['activeModels'], savedActive);
    });

    testWidgets('removing a renamed active model drops its migrated active key',
        (tester) async {
      await pumpScreen(tester);

      await tester.enterText(field('Model Name').at(0), 'gpt-4o-renamed');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithIcon(IconButton, Icons.delete).at(0));
      await tester.pumpAndSettle();

      // _remove drops the row's current (migrated) label, so neither the new
      // nor the original key survives for the deleted row.
      expect(field('Model Name'), findsOneWidget);
      expect(nameAt(tester, 0), 'claude');

      await tapSave(tester);

      expect(savedModels, {'claude': 'Claude'});
      expect(savedActive, isEmpty);
    });

    testWidgets('testing a renamed model is refused until the rename is saved',
        (tester) async {
      await pumpScreen(
        tester,
        models: const <String, String>{'gpt-4o': 'GPT-4o'},
        activeModels: const <String, bool>{},
      );

      await tester.enterText(field('Model Name').at(0), 'renamed');
      await tester.pumpAndSettle();

      // The backend can only probe a persisted name. The row does not rebuild
      // on rename, so the button still carries its pre-rename tooltip; tapping
      // it hits `_testModel`'s guard, which refuses with guidance and issues
      // no probe instead of a doomed 400.
      expect(find.byTooltip('Test model'), findsOneWidget);
      await tester.tap(find.byTooltip('Test model'));
      await tester.pumpAndSettle();
      expect(service.testedModels, isEmpty);
      expect(
        find.text('Save this model before testing it'),
        findsOneWidget,
      );
    });
  });
}
