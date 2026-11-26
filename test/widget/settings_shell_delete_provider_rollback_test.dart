/// Regression coverage for the Settings shell's failed provider-delete rollback.
///
/// `_deleteProvider` used to capture the provider's list index *before* awaiting
/// `DELETE /providers/{name}` and, on failure, re-insert the removed row at that
/// same index. A background reload or a second delete can replace/shorten the
/// list during the await, so that stale index either dropped the provider into
/// the wrong row or threw a `RangeError` (an unhandled async exception that
/// crashed the shell). A disconnect mid-request also called `setState` on a
/// disposed State. The rollback now re-resolves by name, skips the insert when a
/// reload already restored the provider, clamps the index to the current list
/// length, and guards `mounted` on both paths (UX-REVIEW #407 / #360).
///
/// These are pure widget tests over [FakeHttp]; no sockets or real backend.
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

/// A connected backend whose listeners we can drive explicitly, so a reload
/// can be triggered while a delete request is in flight.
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

Map<String, dynamic> _provider(String name) => {
      'name': name,
      'base_url': 'http://$name.local',
      'api_key': '',
      'models': <String, dynamic>{},
      'is_active': false,
      'is_streaming': false,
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

  /// Delete [name] from the Providers tab through its real UI (popup menu →
  /// Delete → confirmation), leaving the returned DELETE future in flight.
  Future<void> deleteProvider(WidgetTester tester, String name) async {
    final tile = find.ancestor(
      of: find.text(name),
      matching: find.byType(ListTile),
    );
    expect(tile, findsOneWidget, reason: 'provider $name should be listed');
    final menu = find.descendant(
      of: tile,
      matching: find.byType(PopupMenuButton<String>),
    );
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(PopupMenuItem<String>, 'Delete'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settle(tester);
  }

  testWidgets('a failed delete rolls back safely when the list was shortened '
      'during the request', (tester) async {
    final backend = _ConnectedBackend();
    // GET /providers reads a mutable list so a reload can replace it mid-flight.
    List<dynamic> servedProviders = <dynamic>[
      _provider('Alpha'),
      _provider('Beta'),
      _provider('Gamma'),
    ];
    fake.handle('GET', '/providers', (_) async =>
        FakeHttp.json(200, servedProviders));
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);

    // Gate Beta's DELETE; Alpha/Gamma delete successfully so the in-memory
    // provider list becomes empty before Beta's failure is delivered.
    final betaGate = Completer<http.StreamedResponse>();
    fake.handle('DELETE', '/providers/Beta', (_) => betaGate.future);
    fake.jsonDelete('/providers/Alpha', body: <String, dynamic>{'deleted': true});
    fake.jsonDelete('/providers/Gamma', body: <String, dynamic>{'deleted': true});

    await withFakeHttp(fake, () async {
      await pumpShell(tester, backend);
      await tester.tap(find.text('Providers'));
      await settle(tester);

      // Beta is removed optimistically and its DELETE is now pending.
      await deleteProvider(tester, 'Beta');
      expect(find.text('Beta'), findsNothing);

      // Two more successful deletes empty the list while Beta is in flight.
      await deleteProvider(tester, 'Alpha');
      await deleteProvider(tester, 'Gamma');
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();

      // Deliver the failure. The stale `idx` was 1 but the list is now empty;
      // the pre-fix `insert(1, old)` threw a RangeError here.
      betaGate.complete(FakeHttp.json(500, <String, dynamic>{'detail': 'boom'}));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();

      // The provider is restored without crashing the shell.
      expect(tester.takeException(), isNull);
      expect(find.text('Beta'), findsOneWidget);
    });
  });

  testWidgets('a failed delete after the shell was disposed does not call '
      'setState on a dead State', (tester) async {
    final backend = _ConnectedBackend();
    fake.jsonGet('/providers', <dynamic>[_provider('Alpha'), _provider('Beta')]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);

    final gate = Completer<http.StreamedResponse>();
    fake.handle('DELETE', '/providers/Beta', (_) => gate.future);

    await withFakeHttp(fake, () async {
      await pumpShell(tester, backend);
      await tester.tap(find.text('Providers'));
      await settle(tester);

      await deleteProvider(tester, 'Beta');

      // Disconnect/navigate away while the DELETE is in flight.
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();

      // The failure lands on an unmounted State; the guard prevents a
      // "setState() called after dispose()" error.
      gate.complete(FakeHttp.json(500, <String, dynamic>{'detail': 'boom'}));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();

      expect(tester.takeException(), isNull);
    });
  });
}
