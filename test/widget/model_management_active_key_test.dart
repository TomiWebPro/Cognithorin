import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/settings/model_management_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The active-flag map (`activeModels`) is keyed by the model's *name* — the
/// `models` map key — not the id shown in the second field. The name field is
/// editable, but renaming a row neither migrates its active-map key nor calls
/// `setState` on the parent, so the row keeps showing its old active indicator
/// until some later rebuild while the orphaned original key is echoed back by
/// `onSave` and the popped snapshot. Deleting a renamed row has the same
/// orphaning effect: `_remove` drops the *new* label from the active map.
///
/// These tests lock that observable behaviour. It is a real bug — see
/// UX-REVIEW.md "Renaming a model orphans its active flag". The screen is driven
/// through a hand fake, so no HTTP client or platform channel is used.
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

  group('renaming a model orphans its active flag', () {
    testWidgets('renaming an active model keeps a stale indicator and saves '
        'an active flag under the old key', (tester) async {
      await pumpScreen(tester);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);

      await tester.enterText(field('Model Name').at(0), 'gpt-4o-renamed');
      await tester.pumpAndSettle();

      // The onChanged handler only assigns entry.label; it does not call
      // setState, so the parent has not rebuilt and the old check icon stays
      // visible even though the text field now holds the new name.
      expect(nameAt(tester, 0), 'gpt-4o-renamed');
      expect(find.byIcon(Icons.check_circle), findsOneWidget);

      await tapSave(tester);

      // _save builds `models` from the edited labels but passes _activeModels
      // untouched: the new name has no active entry and the pre-rename key is
      // still persisted for a model that no longer exists.
      expect(savedModels, {'gpt-4o-renamed': 'GPT-4o', 'claude': 'Claude'});
      expect(savedActive, {'gpt-4o': true});

      final result = popped! as Map<String, dynamic>;
      expect(result['models'], savedModels);
      expect(result['activeModels'], savedActive);
    });

    testWidgets('removing a renamed active model leaves its original active '
        'key behind', (tester) async {
      await pumpScreen(tester);

      await tester.enterText(field('Model Name').at(0), 'gpt-4o-renamed');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithIcon(IconButton, Icons.delete).at(0));
      await tester.pumpAndSettle();

      // _remove drops _activeModels[removed.label] — the *new* label — so the
      // original 'gpt-4o' key survives even though its row is gone.
      expect(field('Model Name'), findsOneWidget);
      expect(nameAt(tester, 0), 'claude');

      await tapSave(tester);

      expect(savedModels, {'claude': 'Claude'});
      expect(savedActive, {'gpt-4o': true});
    });

    testWidgets('testing a renamed model probes and files the result under '
        'the edited name', (tester) async {
      await pumpScreen(
        tester,
        models: const <String, String>{'gpt-4o': 'GPT-4o'},
        activeModels: const <String, bool>{},
      );

      await tester.enterText(field('Model Name').at(0), 'renamed');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Test model'));
      await tester.pumpAndSettle();

      // _testModel reads entry.label, so both the probe and the resulting
      // active flag use the edited name, not the original map key.
      expect(service.testedModels, [
        ('Acme', 'renamed'),
      ]);
      // The result dialog and the row now both show a check icon; dismiss the
      // dialog so only the row's 18px indicator remains before asserting it.
      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
    });
  });
}
