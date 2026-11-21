/// Tripwires for a failure-feedback bug in the per-agent field-edit dialogs on
/// [SettingsScreen]: `_updateAgentField` used to catch a failed PUT internally
/// (rolling the optimistic row back and enqueueing an error snackbar) without
/// reporting failure, so both callers unconditionally called `_showSuccess` and
/// the snackbar queue ended with a *green "updated" confirmation for a write
/// that was rejected by the backend*.
///
/// The merged coordinator fix (build/fe-settings) made `_updateAgentField`
/// return a `bool`: the dialogs only pop and show success when the backend
/// accepted the write, and stay open with an inline error otherwise. These
/// tests lock that fixed contract: no success message is queued after a
/// rejected PUT, and the dialog stays open for correction/retry.
///
/// All HTTP is in-memory via [FakeHttp]; no socket, storage or timer is used.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _FakeBackend extends BackendConnectionService {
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

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    DataCache.instance.invalidateAll();
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[
      {
        'id': 1,
        'agent_id': 'a1',
        'name': 'Alpha',
        'status': 'active',
        'context_window': 4096,
        'max_past_actions': 7,
      },
    ]);
    fake.jsonGet('/apps/all', <dynamic>[]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  Future<void> openAgentDetail(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            apiClient: apiClient,
            backendService: _FakeBackend(),
            onDisconnect: () {},
          ),
        ),
      );
      await settle(tester);
      await tester.tap(find.text('Agents'));
      await settle(tester);
      await tester.tap(find.byType(ExpansionTile).first);
      await settle(tester);
    });
  }

  Future<void> editField(
    WidgetTester tester, {
    required String chip,
    required String label,
    required String value,
  }) async {
    final hit = find.widgetWithText(ActionChip, chip);
    await tester.ensureVisible(hit);
    await settle(tester);
    await tester.tap(hit);
    await settle(tester);

    await withFakeHttp(fake, () async {
      await tester.enterText(
        find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == label,
        ),
        value,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await settle(tester);
    });
  }

  /// Dismisses the queued error snackbar so the next one is promoted.
  Future<void> promoteNextSnackbar(WidgetTester tester) async {
    ScaffoldMessenger.of(tester.element(find.byType(SettingsScreen)))
        .hideCurrentSnackBar();
    await settle(tester);
  }

  testWidgets('a failed Context Window PUT queues no "Context window '
      'updated" after the error is dismissed', (tester) async {
    fake.jsonPut('/agents/a1', {'detail': 'nope'}, statusCode: 500);
    await openAgentDetail(tester);

    await editField(
      tester,
      chip: 'CW',
      label: 'Context Window',
      value: '8192',
    );

    expect(fake.callCount('PUT', '/agents/a1'), 1);
    expect(find.textContaining('ApiException(500)'), findsOneWidget);
    // The dialog stays open for correction/retry, keeping the attempted
    // value, while the optimistic row behind it is rolled back.
    expect(find.text('8192'), findsOneWidget);
    expect(find.text('4096'), findsOneWidget);

    await promoteNextSnackbar(tester);
    expect(find.text('Context window updated'), findsNothing,
        reason: 'A rejected PUT must not queue a green success message.');
  });

  testWidgets('a failed Past Actions PUT queues no "Past actions limit '
      'updated" after the error is dismissed', (tester) async {
    fake.jsonPut('/agents/a1', {'detail': 'nope'}, statusCode: 500);
    await openAgentDetail(tester);

    await editField(
      tester,
      chip: 'Past Actions',
      label: 'Past Actions (min 3)',
      value: '20',
    );

    expect(fake.callCount('PUT', '/agents/a1'), 1);
    expect(find.textContaining('ApiException(500)'), findsOneWidget);
    expect(find.text('20'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);

    await promoteNextSnackbar(tester);
    expect(find.text('Past actions limit updated'), findsNothing,
        reason: 'A rejected PUT must not queue a green success message.');
  });
}
