/// Hermetic tripwires for app-root session/cache isolation in `lib/main.dart`.
///
/// `DataCache` is a process-wide singleton keyed by fixed names
/// (`dashboard:runtimes`, `settings:providers`, `settings:agents`,
/// `settings:apps`, `stats:*`). It carries no notion of which backend or login
/// produced an entry. In this branch `MyApp` never calls
/// `DataCache.instance.invalidateAll()` on either a connect or a disconnect, so:
///   * a fresh connection hydrates cached rows from the previous session before
///     its own fetch resolves, and
///   * tearing a session down leaves those rows alive for the next one.
///
/// Both are locked below as *current* behaviour. A fix exists on the sibling
/// `build/frontend` branch (which adds a connection-change listener that calls
/// `invalidateAll()` on connection flips and a `currentUrl|token` session
/// fingerprint) and is awaiting merge into this branch. Once it lands, flip the
/// assertions to expect an empty cache / no stale rows — see UX-REVIEW.md
/// "App-root session changes do not invalidate the process-wide cache".
///
/// The two platform stores MyApp reaches for are faked in-process and all HTTP
/// goes through [FakeHttp]; no socket, timer or plugin channel is touched.
library;

import 'dart:async';

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/main.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  final Map<String, String> secureStore = <String, String>{};

  const rootBody = <String, dynamic>{
    'message': 'Cognithor backend',
    'status': 'ok',
    'version': '2.0.0',
    'timestamp': '2026-11-19T00:00:00Z',
  };

  setUp(() {
    fake = FakeHttp();
    secureStore.clear();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataCache.instance.invalidateAll();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (MethodCall call) async {
            final args = call.arguments as Map<dynamic, dynamic>? ?? const {};
            final key = args['key'] as String?;
            switch (call.method) {
              case 'read':
                return key == null ? null : secureStore[key];
              case 'write':
                if (key != null) secureStore[key] = args['value'] as String;
                return null;
              case 'containsKey':
                return key != null && secureStore.containsKey(key);
              case 'delete':
                if (key != null) secureStore.remove(key);
                return null;
              case 'deleteAll':
                secureStore.clear();
                return null;
              case 'readAll':
                return Map<String, String>.from(secureStore);
              default:
                return null;
            }
          },
        );
  });

  tearDown(() {
    DataCache.instance.invalidateAll();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          null,
        );
  });

  Future<void> pumpApp(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(const MyApp());
      await pumpSettled(tester);
    });
  }

  Future<void> tapWithFake(WidgetTester tester, Finder finder) async {
    await withFakeHttp(fake, () async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await pumpSettled(tester);
    });
  }

  /// Seeds the three settings-list cache keys with rows that belong to a
  /// previous (different) backend/login.
  void seedPreviousSessionRows() {
    DataCache.instance.set<List<AgentRecord>>(
      'settings:agents',
      [AgentRecord(agentId: 'old', name: 'OLD SESSION AGENT')],
      group: 'agents',
    );
    DataCache.instance.set<List<ProviderRecord>>(
      'settings:providers',
      [ProviderRecord(name: 'OLD SESSION PROVIDER', baseUrl: 'http://old')],
      group: 'providers',
    );
    DataCache.instance.set<List<AppRecord>>(
      'settings:apps',
      [AppRecord(appId: 'old', name: 'OLD SESSION APP')],
      group: 'apps',
    );
  }

  group('app-root session / cache isolation (tripwires)', () {
    testWidgets('a fresh connection hydrates the previous session\'s cached '
        'rows before its own fetch resolves', (tester) async {
      // Cold restore with only a saved token: MyApp reconnects anonymously and
      // lands on the dashboard. No invalidateAll() runs on this path, so rows
      // seeded for a prior session remain readable.
      SharedPreferences.setMockInitialValues(<String, Object>{
        'backend_url': 'http://backend.test:4464',
      });
      secureStore['secure_token'] = 'stale-jwt';
      fake.jsonGet('', rootBody);
      fake.jsonGet('/agents/runtime', <dynamic>[]);
      fake.jsonGet('/onboarding/passkey', <String, dynamic>{'passkey': null});
      // Gate the settings-list fetches so stale rows stay observable; the fix
      // would have cleared the cache on the connection change regardless.
      final gates = List.generate(3, (_) => Completer<http.StreamedResponse>());
      fake.handle('GET', '/providers', (_) => gates[0].future);
      fake.handle('GET', '/agents', (_) => gates[1].future);
      fake.handle('GET', '/apps/all', (_) => gates[2].future);

      seedPreviousSessionRows();

      await withFakeHttp(fake, () async {
        await tester.pumpWidget(const MyApp());
        await pumpSettled(tester);
        expect(find.byType(DashboardScreen), findsOneWidget);

        // Open Settings -> Agents tab. The stale rows hydrate synchronously
        // from the cache before any gated response lands.
        await tapWithFake(tester, find.byTooltip('Settings'));
        await tapWithFake(tester, find.text('Agents'));

        // The Agents tab renders the cached agent row before the gated fetch
        // resolves; no invalidateAll() ran on the connect path.
        expect(find.text('OLD SESSION AGENT'), findsOneWidget);

        for (final gate in gates) {
          gate.complete(FakeHttp.json(200, <dynamic>[]));
        }
        await pumpSettled(tester);
      });

      // The fetches did run — the stale rows were replaced only afterwards.
      expect(fake.wasCalled('GET', '/agents'), isTrue);
    });

    testWidgets('a UI disconnect clears auth state but leaves cached rows '
        'alive', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'backend_url': 'http://backend.test:4464',
      });
      secureStore['secure_token'] = 'stale-jwt';
      fake.jsonGet('', rootBody);
      fake.jsonGet('/agents/runtime', <dynamic>[]);
      fake.jsonGet('/onboarding/passkey', <String, dynamic>{'passkey': null});
      // Keep the cached rows observable: gate the settings-list fetches that
      // the Settings screen would otherwise use to overwrite them.
      final gates = List.generate(3, (_) => Completer<http.StreamedResponse>());
      fake.handle('GET', '/providers', (_) => gates[0].future);
      fake.handle('GET', '/agents', (_) => gates[1].future);
      fake.handle('GET', '/apps/all', (_) => gates[2].future);

      seedPreviousSessionRows();

      await pumpApp(tester);
      expect(find.byType(DashboardScreen), findsOneWidget);

      // Settings -> Connection tab -> Disconnect -> confirm.
      await tapWithFake(tester, find.byTooltip('Settings'));
      await tapWithFake(
        tester,
        find.widgetWithText(OutlinedButton, 'Disconnect'),
      );
      await tapWithFake(
        tester,
        find.widgetWithText(FilledButton, 'Disconnect'),
      );

      // Teardown did wipe the secret ...
      expect(secureStore['secure_token'], isNull);
      expect(find.text('Disconnected'), findsWidgets);

      // ... but the process-wide cache was not invalidated: the next session
      // will still read these rows. Tripwire for the missing invalidateAll().
      expect(
        DataCache.instance.get<List<AgentRecord>>('settings:agents'),
        isNotNull,
      );
      expect(
        DataCache.instance
            .get<List<AgentRecord>>('settings:agents')!
            .single
            .name,
        'OLD SESSION AGENT',
      );
      expect(
        DataCache.instance.get<List<ProviderRecord>>('settings:providers'),
        isNotNull,
      );

      // Release the gated fetches so no pending futures remain at test end.
      for (final gate in gates) {
        gate.complete(FakeHttp.json(200, <dynamic>[]));
      }
      await pumpSettled(tester);
    });
  });
}
