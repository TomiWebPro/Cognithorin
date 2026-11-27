/// Regression coverage for the Settings shell's failed agent-delete rollback.
///
/// `_deleteAgent` used to remove the agent from `_agents` optimistically and,
/// on a failed `DELETE /agents/{id}`, call `_loadAgents()` (which swallows the
/// error when the list is non-empty) and show the raw `e.toString()`. When the
/// backend had actually committed the delete before the response was lost (a
/// 500 after the write), that reload confirmed the agent was gone and left it
/// permanently missing from the UI, with a technical exception as the only
/// explanation (UX-REVIEW #281/#210).
///
/// The fix mirrors the already-locked provider-delete rollback (#407): keep the
/// removed record, re-resolve by `agentId` after the await, skip the rollback
/// if a reload already restored the agent, clamp the insertion index so a
/// shorter list cannot throw, and guard `mounted`. Error wording is unchanged
/// (the app-wide friendly-error migration is the separate #210 finding). These
/// are pure widget tests over [FakeHttp]; no sockets/backend.
library;

import 'dart:async';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

class _ConnectedBackend extends BackendConnectionService {
  @override
  bool get isConnected => true;

  @override
  String? get currentUrl => 'http://localhost:4464';

  @override
  String? get token => 'test-token';

  @override
  BackendInfo? get backendInfo => null;

  @override
  String? get error => null;

  @override
  void startMonitoring() {}

  @override
  void stopMonitoring() {}

  @override
  Future<String?> autoDetect() async => null;

  void emitChange() => notifyListeners();
}

Map<String, dynamic> _agent(String id, String name) => {
      'id': 1,
      'agent_id': id,
      'name': name,
      'status': 'active',
      'context_window': 4096,
    };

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

  Future<void> pumpShell(WidgetTester tester, _ConnectedBackend backend) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: SettingsScreen(
          apiClient: apiClient,
          backendService: backend,
          onDisconnect: () {},
        ),
      ),
    );
    await settle(tester);
  }

  /// Delete [name] from the Agents tab through its real UI (expand the card →
  /// Delete chip → confirmation), leaving the returned DELETE future in flight.
  Future<void> deleteAgent(WidgetTester tester, String name) async {
    final tile = find.ancestor(
      of: find.text(name),
      matching: find.byType(ExpansionTile),
    ).first;
    expect(tile, findsWidgets, reason: 'agent $name should be listed');
    await tester.tap(tile);
    await tester.pumpAndSettle();

    final chip = find.descendant(
      of: tile,
      matching: find.widgetWithText(ActionChip, 'Delete'),
    );
    // The expanded card's action row sits below the fold on a phone-sized
    // viewport, so scroll it into view before tapping (ensureVisible alone
    // cannot reach it in one step).
    final scrollable = find
        .ancestor(of: chip, matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(chip, 200, scrollable: scrollable);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settle(tester);
  }

  testWidgets('a failed delete restores the agent and shows a friendly error '
      'when the backend had committed the write', (tester) async {
    final backend = _ConnectedBackend();
    // GET /agents reads a mutable list so a reload can reflect a committed
    // delete that the response never reported.
    List<dynamic> servedAgents = <dynamic>[
      _agent('a1', 'Alpha'),
      _agent('b1', 'Beta'),
    ];
    fake.handle('GET', '/agents', (_) async =>
        FakeHttp.json(200, servedAgents));
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);

    // Gate Beta's DELETE, then fail it *after* the backend had dropped Beta.
    final betaGate = Completer<http.StreamedResponse>();
    fake.handle('DELETE', '/agents/b1', (_) => betaGate.future);

    await withFakeHttp(fake, () async {
      await pumpShell(tester, backend);
      await tester.tap(find.text('Agents'));
      await settle(tester);

      await deleteAgent(tester, 'Beta');
      expect(find.text('Beta'), findsNothing);

      // The write reached the backend but the response was lost, so a reload
      // no longer sees Beta. The pre-fix `_loadAgents()` in the catch left the
      // agent permanently missing even though the removed record was still
      // available to restore.
      servedAgents = <dynamic>[_agent('a1', 'Alpha')];
      betaGate.complete(FakeHttp.json(500, <String, dynamic>{'detail': 'boom'}));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();

      expect(tester.takeException(), isNull);
      // The optimistically removed record is restored for another attempt.
      expect(find.text('Beta'), findsOneWidget);
      // Feedback is still surfaced for the failed write.
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
    });
  });

  testWidgets('a failed delete after the shell was disposed does not call '
      'setState on a dead State', (tester) async {
    final backend = _ConnectedBackend();
    fake.jsonGet('/agents', <dynamic>[
      _agent('a1', 'Alpha'),
      _agent('b1', 'Beta'),
    ]);
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);

    final gate = Completer<http.StreamedResponse>();
    fake.handle('DELETE', '/agents/b1', (_) => gate.future);

    await withFakeHttp(fake, () async {
      await pumpShell(tester, backend);
      await tester.tap(find.text('Agents'));
      await settle(tester);

      await deleteAgent(tester, 'Beta');

      // Disconnect/navigate away while the DELETE is in flight.
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();

      gate.complete(FakeHttp.json(500, <String, dynamic>{'detail': 'boom'}));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();

      expect(tester.takeException(), isNull);
    });
  });
}
