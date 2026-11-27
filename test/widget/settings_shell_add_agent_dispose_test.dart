/// Regression coverage for the Settings shell's optimistic Add-Agent rollback
/// when the POST settles after the shell has been disposed.
///
/// `SettingsScreen._addAgent` inserts a `__temp_…` [AgentRecord] before awaiting
/// `POST /agents`, then removes it in the `catch` on failure. The success path
/// already guards `mounted` before touching state, but the failure path used to
/// call `setState` unguarded: if the shell was disposed while the POST was in
/// flight (dialog dismissed, Settings route popped / Disconnect), a late 4xx/5xx
/// called `setState()` on a defunct State — a FlutterError in debug/profile and
/// in widget tests (UX-REVIEW #360, the last unguarded mutation helper).
///
/// These are pure widget tests over [FakeHttp]; no sockets, timers or backend.
/// The POST is gated so the in-flight state is deterministic, then the shell is
/// disposed before the gate is completed with a failure.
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

  bool isSetStateAfterDispose(Object error) =>
      '$error'.contains('setState() called after dispose()') &&
      '$error'.contains('_SettingsScreenState');

  testWidgets('a failed create settled after the shell was disposed does not '
      'call setState on a dead State', (tester) async {
    final gate = Completer<http.StreamedResponse>();
    fake.handle('POST', '/agents', (_) => gate.future);

    final errors = <Object>[];
    await runZonedGuarded(() async {
      await withFakeHttp(fake, () async {
        await openAgents(tester);
        await submitCreate(tester, 'Delta');

        // The POST is still pending and the optimistic row is on screen.
        expect(fake.callCount('POST', '/agents'), 1);
        expect(find.textContaining('__temp_'), findsOneWidget);

        // Dispose the shell while the create is in flight.
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await tester.pump();

        // The failure lands on an unmounted State; the guard prevents a
        // "setState() called after dispose()" error.
        gate.complete(FakeHttp.json(500, {'detail': 'name taken'}));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
      });
    }, (error, _) => errors.add(error));

    expect(errors.where(isSetStateAfterDispose), isEmpty);
    expect(errors, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
