/// Regression coverage for UX-REVIEW #210 in the Settings shell: a failed write
/// surfaced the caught exception verbatim (`TimeoutException after ...`,
/// `SocketException: ...`, a Dart `TypeError`) in a user-facing SnackBar. Those
/// strings leak implementation detail, read like a crash and are announced
/// badly by assistive technology. The shell now routes errors through the shared
/// [AppErrorMessage.friendlyActionError] helper, which maps technical throwables
/// to short, actionable wording but keeps a backend `ApiException`'s own status
/// and detail (the rule the data screens already follow).
///
/// These are pure widget tests over [FakeHttp]; no sockets/backend.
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

  /// Open the Agents tab, expand [name]'s card and confirm its Delete chip,
  /// leaving the DELETE future gated so we control how it fails.
  Future<void> deleteAgent(WidgetTester tester, String name) async {
    final tile = find.ancestor(
      of: find.text(name),
      matching: find.byType(ExpansionTile),
    ).first;
    await tester.tap(tile);
    await tester.pumpAndSettle();
    final chip = find.descendant(
      of: tile,
      matching: find.widgetWithText(ActionChip, 'Delete'),
    );
    final scrollable =
        find.ancestor(of: chip, matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(chip, 200, scrollable: scrollable);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settle(tester);
  }

  Future<void> pumpShell(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: SettingsScreen(
          apiClient: apiClient,
          backendService: _ConnectedBackend(),
          onDisconnect: () {},
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('Agents'));
    await settle(tester);
  }

  Future<void> seedAgents() async {
    fake.jsonGet('/agents', <dynamic>[_agent('a1', 'Alpha')]);
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);
  }

  /// Fail the gated DELETE with [error] and settle the resulting SnackBar.
  Future<void> failDelete(
    WidgetTester tester,
    Completer<http.StreamedResponse> gate,
    Object error,
  ) async {
    gate.completeError(error);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
  }

  testWidgets('a timeout failure maps to the friendly timeout wording',
      (tester) async {
    await seedAgents();
    final gate = Completer<http.StreamedResponse>();
    fake.handle('DELETE', '/agents/a1', (_) => gate.future);

    await withFakeHttp(fake, () async {
      await pumpShell(tester);
      await deleteAgent(tester, 'Alpha');

      // Pre-fix: `_showError(e.toString())` rendered "TimeoutException: boom".
      await failDelete(tester, gate, TimeoutException('boom'));
      expect(find.textContaining('TimeoutException'), findsNothing);
      expect(
        find.text('The request took too long. Please try again.'),
        findsOneWidget,
      );
      // The rollback is unchanged: the agent stays recoverable.
      expect(find.text('Alpha'), findsOneWidget);
    });
  });

  testWidgets('a socket failure maps to the friendly reachability wording',
      (tester) async {
    await seedAgents();
    final gate = Completer<http.StreamedResponse>();
    fake.handle('DELETE', '/agents/a1', (_) => gate.future);

    await withFakeHttp(fake, () async {
      await pumpShell(tester);
      await deleteAgent(tester, 'Alpha');

      // Pre-fix: the raw "SocketException: Connection refused" leaked through.
      await failDelete(
        tester,
        gate,
        'SocketException: Connection refused',
      );
      expect(find.textContaining('SocketException'), findsNothing);
      expect(
        find.text('Could not reach the server. Check your connection and try again.'),
        findsOneWidget,
      );
    });
  });

  testWidgets('a backend ApiException keeps its own status and detail',
      (tester) async {
    await seedAgents();
    final gate = Completer<http.StreamedResponse>();
    fake.handle('DELETE', '/agents/a1', (_) => gate.future);

    await withFakeHttp(fake, () async {
      await pumpShell(tester);
      await deleteAgent(tester, 'Alpha');

      // Backend-authored rejection detail is preserved (the same rule as the
      // data screens' friendlyFetchError), so validation reasons stay readable.
      await failDelete(tester, gate, ApiException(422, 'Name already exists'));
      expect(
        find.text('ApiException(422): Name already exists'),
        findsOneWidget,
      );
    });
  });
}
