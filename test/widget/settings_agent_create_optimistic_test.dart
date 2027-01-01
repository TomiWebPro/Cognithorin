import 'dart:async';
import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Regression coverage for the optimistic "temp agent" path in
/// `SettingsScreen._addAgent`. A `__temp_...` [AgentRecord] is inserted into the
/// list *before* the POST /agents resolves, then swapped for the persisted
/// record (or removed on failure). The existing CRUD tests let the POST resolve
/// immediately, so the intermediate row was never observed — every assertion
/// there passes even if the optimistic `setState` is deleted. These tests gate
/// the POST so the in-flight state is real, then assert both it and the exact
/// request body the create sends.
class FakeBackend extends BackendConnectionService {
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

Map<String, dynamic> _agentJson(
  String id,
  String name, {
  int contextWindow = 4096,
  int maxPastActions = 15,
}) =>
    {
      'id': 1,
      'agent_id': id,
      'name': name,
      'status': 'active',
      'context_window': contextWindow,
      'max_past_actions': maxPastActions,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late FakeBackend backend;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    backend = FakeBackend();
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

  /// Decoded JSON body of the last recorded request for [method]/[path].
  Map<String, dynamic> bodyFor(String method, String path) {
    final request = fake.requests.lastWhere(
      (r) => r.method == method && r.url.path == path,
    );
    return jsonDecode((request as http.Request).body) as Map<String, dynamic>;
  }

  Future<void> openAgents(WidgetTester tester) async {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          apiClient: apiClient,
          backendService: backend,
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

  Future<void> submitCreate(
    WidgetTester tester, {
    required String name,
    String? contextWindow,
    String? pastActions,
  }) async {
    await tester.tap(find.text('Add Agent'));
    await settle(tester);
    await tester.enterText(dialogField('Name'), name);
    if (contextWindow != null) {
      await tester.enterText(dialogField('Context Window'), contextWindow);
    }
    if (pastActions != null) {
      await tester.enterText(
        dialogField('Past Actions Limit (min 3)'),
        pastActions,
      );
    }
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await settle(tester);
  }

  group('optimistic agent creation', () {
    testWidgets('shows the temp row while the POST is in flight, then swaps '
        'in the persisted record', (tester) async {
      final gate = Completer<http.StreamedResponse>();
      fake.handle('POST', '/agents', (_) => gate.future);

      await withFakeHttp(fake, () async {
        await openAgents(tester);
        await submitCreate(
          tester,
          name: 'Beta',
          contextWindow: '8192',
          pastActions: '7',
        );

        // The POST is still pending: the optimistic row is the only visible
        // trace of the new agent, carrying the typed name and CW.
        expect(fake.callCount('POST', '/agents'), 1);
        expect(find.textContaining('__temp_'), findsOneWidget);
        expect(find.text('Beta'), findsNWidgets(2)); // row + dialog field
        expect(find.textContaining('CW: 8192'), findsOneWidget);
        expect(find.text('Agent Beta created'), findsNothing);

        gate.complete(
          FakeHttp.json(200, _agentJson('a2', 'Beta', contextWindow: 8192)),
        );
        await settle(tester);
      });

      // The temp id is gone and the real record has taken its place.
      expect(find.textContaining('__temp_'), findsNothing);
      expect(find.textContaining('ID: a2'), findsOneWidget);
      expect(find.text('Beta'), findsOneWidget);
      expect(find.text('Agent Beta created'), findsOneWidget);

      // The whole create body is on the wire. The router ignores the legacy
      // show_context_window/show_notes/show_diary flags (backend defaults
      // apply), so only the supported toggles are forwarded.
      expect(bodyFor('POST', '/agents'), {
        'name': 'Beta',
        'context_window': 8192,
        'max_past_actions': 7,
        'agent_can_change_max_past_actions': false,
        'show_time': true,
      });
    });

    testWidgets('a past-actions value below 3 is rejected without a POST',
        (tester) async {
      await withFakeHttp(fake, () async {
        await openAgents(tester);
        await submitCreate(
          tester,
          name: 'Beta',
          contextWindow: '8192',
          pastActions: '1', // below the documented minimum of 3
        );
      });

      // Inline validation blocks the write: no POST, no temp row, dialog open.
      expect(fake.callCount('POST', '/agents'), 0);
      expect(find.text('Must be at least 3'), findsOneWidget);
      expect(find.textContaining('__temp_'), findsNothing);
      expect(find.text('Agent Beta created'), findsNothing);
    });

    testWidgets('the default create body carries the supported toggles',
        (tester) async {
      fake.jsonPost('/agents', _agentJson('a2', 'Gamma'));

      await withFakeHttp(fake, () async {
        await openAgents(tester);
        await submitCreate(tester, name: 'Gamma');
      });

      expect(bodyFor('POST', '/agents'), {
        'name': 'Gamma',
        'context_window': 1000000,
        'max_past_actions': 2000,
        'agent_can_change_max_past_actions': false,
        'show_time': true,
      });
    });

    testWidgets('a failed in-flight create removes the temp row, keeps the '
        'dialog open and shows the error', (tester) async {
      final gate = Completer<http.StreamedResponse>();
      fake.handle('POST', '/agents', (_) => gate.future);

      await withFakeHttp(fake, () async {
        await openAgents(tester);
        await submitCreate(tester, name: 'Delta');

        // Still pending: the optimistic row is visible even though the request
        // will ultimately fail.
        expect(find.textContaining('__temp_'), findsOneWidget);
        expect(find.text('Delta'), findsNWidgets(2)); // row + dialog field

        gate.complete(FakeHttp.json(500, {'detail': 'name taken'}));
        await settle(tester);
      });

      // The temp row is rolled back but the dialog stays mounted with every
      // value intact, carrying the failure inline for a retry.
      expect(find.textContaining('__temp_'), findsNothing);
      expect(find.text('Delta'), findsOneWidget); // the open dialog's field
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
      expect(find.text('Agent Delta created'), findsNothing);
    });
  });
}
