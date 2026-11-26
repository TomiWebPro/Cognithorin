/// Regression coverage for UX-REVIEW #304 (the reachable half): while
/// `POST /agents` is in flight, the optimistic `__temp_…` row is a normal card
/// with fully live toggles/actions. Those actions PUT/DELETE against a fake id,
/// so the in-flight dialog must stay up and keep the underlying card out of
/// reach until the write settles.
///
/// The Add-Agent dialog used the default dismissible barrier, so a tap outside
/// (or a system back) popped it mid-save and exposed that card. Hermetic
/// [FakeHttp] widget tests; the POST is gated so the in-flight state is exact.
library;

import 'dart:async';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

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
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  Future<void> openAgents(WidgetTester tester) async {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);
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
  }

  Finder dialogField(String label) => find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label,
  );

  Future<void> submitCreate(WidgetTester tester, String name) async {
    await tester.tap(find.text('Add Agent'));
    await settle(tester);
    await tester.enterText(dialogField('Name'), name);
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await settle(tester);
  }

  testWidgets('the create dialog cannot be dismissed while POST /agents is '
      'in flight, so the temp card stays out of reach', (tester) async {
    final gate = Completer<http.StreamedResponse>();
    fake.handle('POST', '/agents', (_) => gate.future);

    await withFakeHttp(fake, () async {
      await openAgents(tester);
      await submitCreate(tester, 'Beta');

      // The POST is still pending and the optimistic __temp_ row is on screen.
      expect(fake.callCount('POST', '/agents'), 1);
      expect(find.textContaining('__temp_'), findsOneWidget);
      expect(find.text('Add Agent'), findsOneWidget);

      // Tap the modal barrier (top-left corner, outside the AlertDialog).
      // The dialog must stay up: dismissing it would expose the live temp
      // card and its fake-id actions while the write is still in flight.
      await tester.tapAt(const Offset(4, 4));
      await settle(tester);

      expect(
        find.text('Add Agent'),
        findsOneWidget,
        reason: 'the in-flight create dialog must not be dismissible',
      );
      expect(find.textContaining('__temp_'), findsOneWidget);

      gate.complete(
        FakeHttp.json(200, {
          'id': 2,
          'agent_id': 'a2',
          'name': 'Beta',
          'status': 'active',
          'context_window': 4096,
          'max_past_actions': 15,
        }),
      );
      await settle(tester);
    });

    // The real record replaced the temp row and the dialog closed normally.
    expect(find.text('Add Agent'), findsNothing);
    expect(find.textContaining('__temp_'), findsNothing);
    expect(find.textContaining('ID: a2'), findsOneWidget);
  });
}
