/// Hermetic tripwires for the four provider/model "Test connection" result
/// dialogs when an independently-versioned backend returns a *string* where
/// the widget expects `available: bool?` or `latency_ms: num`.
///
/// `test/unit/remaining_model_cast_tripwires_test.dart` locks these strict
/// casts at the model layer (`EndpointStatus.fromJson`), but none of the four
/// widget dialogs has ever been driven with a wrongly-typed payload. This file
/// locks the observable widget-layer contract:
///
///   * a string `latency_ms` reaches the `as num` cast *inside the dialog
///     builder*, which runs on a later frame outside the surrounding
///     `try/catch`. The `TypeError` therefore escapes as a framework error and
///     the result dialog never renders its rows.
///   * a string `available` hits the `as bool?` cast *inside* the `try` block,
///     so it is caught: no result dialog opens, the model/provider is marked
///     inactive, and a snackbar surfaces the failure.
///
/// These are tripwires, not an endorsement: when a defensive-reader/coercion
/// fix lands here (several are already queued on sibling depts' branches),
/// invert them to expect the coerced value and a rendered dialog. No socket,
/// platform channel, secure storage or real service is touched — every probe
/// is answered by an in-memory [ProviderService] fake.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/settings/model_management_screen.dart';
import 'package:cognithor_frontend/settings/provider_form_screen.dart';
import 'package:cognithor_frontend/settings/tabs/models_tab.dart';
import 'package:cognithor_frontend/settings/tabs/providers_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// One fake serves all four widgets: they only call `testModel` and/or
/// `testProvider`, and both return the same probe-result shape from the
/// backend. Calls are recorded so no tripwire can pass vacuously.
class _ProbeService extends ProviderService {
  _ProbeService(this.result) : super(ApiClient());

  Map<String, dynamic> result;
  final List<String> calls = <String>[];

  @override
  Future<Map<String, dynamic>> testModel(String provider, String model) async {
    calls.add('model:$provider/$model');
    return Map<String, dynamic>.from(result);
  }

  @override
  Future<Map<String, dynamic>> testProvider(String name) async {
    calls.add('provider:$name');
    return Map<String, dynamic>.from(result);
  }
}

ProviderRecord _provider() => ProviderRecord(
      name: 'Acme',
      baseUrl: 'https://api.example.com',
      endpointPath: '/v1/chat',
      authType: 'bearer',
      isActive: true,
      models: const <String, String>{'gpt-4o': 'gpt-4o'},
      activeModels: const <String, bool>{'gpt-4o': false},
    );

/// Pumps [app], runs [probe] and returns every [FlutterError] reported in that
/// window. Restoring the previous handler in `finally` keeps the capture from
/// leaking into any other test (the same guard the other tripwire files use).
Future<List<FlutterErrorDetails>> _captureErrors(
  WidgetTester tester,
  Widget app,
  Future<void> Function() probe,
) async {
  final captured = <FlutterErrorDetails>[];
  final previous = FlutterError.onError;
  FlutterError.onError = captured.add;
  try {
    await tester.pumpWidget(app);
    await pumpSettled(tester);
    await probe();
    await pumpSettled(tester);
  } finally {
    FlutterError.onError = previous;
  }
  return captured;
}

bool _isTypeError(FlutterErrorDetails d) => d.exception is TypeError;

void main() {
  group('ModelsTab probe result casts', () {
    late _ProbeService service;

    setUp(() => service = _ProbeService(<String, dynamic>{}));

    Widget app() => MaterialApp(
          home: Scaffold(
            body: ModelsTab(
              providers: <ProviderRecord>[_provider()],
              providerService: service,
              onReload: () {},
            ),
          ),
        );

    testWidgets('a string latency_ms escapes from the result dialog build',
        (tester) async {
      service.result = <String, dynamic>{
        'available': true,
        'latency_ms': '42',
      };

      final errors = await _captureErrors(tester, app(), () async {
        await tester.tap(find.byIcon(Icons.wifi_find));
      });

      expect(service.calls, ['model:Acme/gpt-4o']);
      expect(errors.where(_isTypeError), isNotEmpty,
          reason: 'The latency cast lives in the dialog builder, outside the '
              'probe try/catch; once coerced, expect a rendered latency row.');
      expect(find.text('Model OK'), findsNothing);
    });

    testWidgets('a string available is caught and surfaces a snackbar',
        (tester) async {
      service.result = <String, dynamic>{'available': 'true'};

      final errors = await _captureErrors(tester, app(), () async {
        await tester.tap(find.byIcon(Icons.wifi_find));
      });

      expect(service.calls, ['model:Acme/gpt-4o']);
      expect(errors.where(_isTypeError), isEmpty,
          reason: 'This cast is inside the try block, so it must not escape.');
      expect(find.text('Model OK'), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
    });
  });

  group('ProvidersTab probe result casts', () {
    late _ProbeService service;

    setUp(() => service = _ProbeService(<String, dynamic>{}));

    Widget app() => MaterialApp(
          home: Scaffold(
            body: ProvidersTab(
              providers: <ProviderRecord>[_provider()],
              providerService: service,
              onDelete: (_) async {},
              onEdit: (_) {},
              onAdd: () {},
              onManageModels: (_) {},
            ),
          ),
        );

    Future<void> runProbe(WidgetTester tester) async {
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Test'));
    }

    testWidgets('a string latency_ms escapes from the result dialog build',
        (tester) async {
      service.result = <String, dynamic>{
        'available': true,
        'latency_ms': '42',
      };

      final errors = await _captureErrors(tester, app(), () => runProbe(tester));

      expect(service.calls, ['provider:Acme']);
      expect(errors.where(_isTypeError), isNotEmpty);
      expect(find.text('Provider OK'), findsNothing);
    });

    testWidgets('a string available is caught and surfaces a snackbar',
        (tester) async {
      service.result = <String, dynamic>{'available': 'true'};

      final errors = await _captureErrors(tester, app(), () => runProbe(tester));

      expect(service.calls, ['provider:Acme']);
      expect(errors.where(_isTypeError), isEmpty);
      expect(find.text('Provider OK'), findsNothing);
      expect(find.textContaining('Test failed:'), findsOneWidget);
    });
  });

  group('ProviderFormScreen probe result casts', () {
    late _ProbeService service;

    setUp(() => service = _ProbeService(<String, dynamic>{}));

    Widget app() => MaterialApp(
          home: ProviderFormScreen(
            existing: _provider(),
            providerService: service,
          ),
        );

    Future<void> runProbe(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(TextButton, 'Test'));
    }

    testWidgets('a string latency_ms escapes from the result dialog build',
        (tester) async {
      service.result = <String, dynamic>{
        'available': true,
        'latency_ms': '42',
      };

      final errors = await _captureErrors(tester, app(), () => runProbe(tester));

      expect(service.calls, ['provider:Acme']);
      expect(errors.where(_isTypeError), isNotEmpty);
      expect(find.text('Connection successful'), findsNothing);
    });

    testWidgets('a string available is caught and surfaces a snackbar',
        (tester) async {
      service.result = <String, dynamic>{'available': 'true'};

      final errors = await _captureErrors(tester, app(), () => runProbe(tester));

      expect(service.calls, ['provider:Acme']);
      expect(errors.where(_isTypeError), isEmpty);
      expect(find.text('Connection successful'), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
    });
  });

  group('ModelManagementScreen probe result casts', () {
    late _ProbeService service;

    setUp(() => service = _ProbeService(<String, dynamic>{}));

    Widget app() => MaterialApp(
          home: ModelManagementScreen(
            providerName: 'Acme',
            models: const <String, String>{'gpt-4o': 'gpt-4o'},
            activeModels: const <String, bool>{'gpt-4o': false},
            providerService: service,
            onSave: (_, _, _) async {},
          ),
        );

    Future<void> runProbe(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Test model'));
    }

    testWidgets('a string latency_ms escapes from the result dialog build',
        (tester) async {
      service.result = <String, dynamic>{
        'available': true,
        'latency_ms': '42',
      };

      final errors = await _captureErrors(tester, app(), () => runProbe(tester));

      expect(service.calls, ['model:Acme/gpt-4o']);
      expect(errors.where(_isTypeError), isNotEmpty);
      expect(find.text('Model OK'), findsNothing);
    });

    testWidgets('a string available is caught and surfaces a snackbar',
        (tester) async {
      service.result = <String, dynamic>{'available': 'true'};

      final errors = await _captureErrors(tester, app(), () => runProbe(tester));

      expect(service.calls, ['model:Acme/gpt-4o']);
      expect(errors.where(_isTypeError), isEmpty);
      expect(find.text('Model OK'), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
    });
  });
}
