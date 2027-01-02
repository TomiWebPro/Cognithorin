/// The list of models: searched, filtered, changed and chosen from.
library;

import 'package:cognithor_frontend/l10n/l10n.dart';
import 'package:cognithor_frontend/models/model_browser.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/catalog.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Service extends ProviderService {
  _Service() : super(ApiClient());

  final List<(String, List<String>, List<String>)> changes = [];
  final Map<String, String> models = {'maker/old-flash': 'maker/old-flash'};
  Object? error;
  List<LocalService> local = const [];
  final List<String> connected = [];

  ProviderRecord get record => ProviderRecord(
    name: 'hub',
    baseUrl: 'https://x.test',
    models: {...models},
  );

  @override
  Future<ModelCatalog> getCatalog(String name) async {
    if (error != null) throw error!;
    return ModelCatalog(
      provider: name,
      models: const [
        CatalogModel(
          id: 'maker/grand',
          name: 'Grand',
          description: 'For hard work.',
          tier: 'flagship',
          input: 4,
          output: 20,
          context: 200000,
        ),
        CatalogModel(id: 'maker/old-flash', name: 'Old Flash', tier: 'flash'),
        CatalogModel(
          id: 'maker/painter',
          name: 'Painter',
          kind: 'image',
          usable: false,
        ),
      ],
    );
  }

  @override
  Future<ProviderRecord> changeModels(
    String name, {
    List<String> add = const [],
    List<String> remove = const [],
  }) async {
    changes.add((name, add, remove));
    models.addAll({for (final m in add) m: m});
    remove.forEach(models.remove);
    return record;
  }

  @override
  Future<List<LocalService>> getLocalServices() async => local;

  @override
  Future<ProviderRecord> connectLocalService(String id) async {
    connected.add(id);
    return record;
  }
}

void main() {
  late _Service service;
  ModelChoice? choice;
  setUp(() {
    service = _Service();
    choice = null;
  });
  tearDown(AppLanguageChoice.instance.reset);

  Future<void> open(
    WidgetTester tester, {
    bool choose = false,
    List<String> users = const [],
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => choice = await showModelBrowser(
              context,
              service: service,
              providers: [service.record],
              provider: choose ? null : 'hub',
              choose: choose,
              usedBy: (_) => users,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  test('numbers are short', () {
    expect([1048576, 1000000, 200000, 131072, 4096, 512].map(shortCount), [
      '1M',
      '1M',
      '200K',
      '131K',
      '4.1K',
      '512',
    ]);
  });

  testWidgets('searches and filters what the provider offers', (tester) async {
    await open(tester);
    expect(find.text('Grand'), findsOneWidget);
    expect(
      find.text('200K context  ·  \$4 in, \$20 out per million tokens'),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField), 'flash maker');
    await tester.pumpAndSettle();
    expect(find.text('Old Flash'), findsOneWidget);
    expect(find.text('Grand'), findsNothing);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Images'));
    await tester.pumpAndSettle();
    expect(find.text('Painter'), findsOneWidget);
    expect(find.text('Old Flash'), findsNothing);
  });

  testWidgets('adds at once and asks before agents lose a model', (
    tester,
  ) async {
    await open(tester, users: ['Atlas']);
    await tester.tap(find.byTooltip('Add Grand'));
    await tester.pumpAndSettle();
    expect(service.models, contains('maker/grand'));
    await tester.tap(find.byTooltip('Remove Old Flash'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Used by Atlas'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(service.models.keys, ['maker/grand']);
  });

  testWidgets('choosing a model that is not there yet adds it', (tester) async {
    await open(tester, choose: true);
    expect(find.text('Grand'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, 'hub'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grand'));
    await tester.pumpAndSettle();
    expect((choice?.ref, choice?.context), ('hub::maker/grand', 200000));
    expect(service.changes.single.$2, ['maker/grand']);
  });

  testWidgets('an older server keeps the own models usable', (tester) async {
    service.error = ApiException(404, 'Not Found');
    await open(tester, choose: true);
    await tester.tap(find.text('maker/old-flash'));
    await tester.pumpAndSettle();
    expect(choice?.ref, 'hub::maker/old-flash');
  });

  for (final size in const [Size(360, 640), Size(1280, 800)]) {
    testWidgets('fits $size with large text', (tester) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a local program is connected with one tap', (tester) async {
    service.local = const [
      LocalService(
        id: 'ollama',
        label: 'Ollama',
        kind: 'chat',
        models: ['llama4'],
        connectable: true,
      ),
      LocalService(id: 'comfyui', label: 'ComfyUI', tasks: ['draw']),
    ];
    var changed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocalServicesCard(service: service, onChanged: () => changed++),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Agents can draw with it'), findsOneWidget);
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect((service.connected.single, changed), ('ollama', 1));
  });
}
