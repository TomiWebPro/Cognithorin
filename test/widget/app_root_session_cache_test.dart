/// Hermetic coverage for app-root session/cache isolation in `lib/main.dart`.
///
/// `DataCache` is a process-wide singleton keyed by fixed names
/// (`dashboard:runtimes`, `settings:providers`, `settings:agents`,
/// `settings:apps`, `stats:*`). It carries no notion of which backend or login
/// produced an entry, so `MyApp` calls `DataCache.instance.invalidateAll()` on
/// every connection flip and disconnect: a fresh connection (or teardown) must
/// never hydrate rows the previous session wrote. These tests lock that
/// isolation: stale seeded rows are gone after the transition, and the new
/// session's own fetches still run.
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

  /// Cold restore with saved credentials: MyApp re-authenticates with the
  /// stored login (POST /token, verified via /users/me) and lands on the
  /// dashboard. The JWT itself is never persisted — only the credentials are.
  void stubAuthenticatedRestore() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'backend_url': 'http://127.0.0.1:4464',
    });
    secureStore['secure_username'] = 'admin';
    secureStore['secure_password'] = 'pw';
    fake.jsonGet('', rootBody);
    fake.jsonPost('/token', <String, dynamic>{'access_token': 'fresh-jwt'});
    fake.jsonGet('/users/me', <String, dynamic>{'username': 'admin'});
    fake.jsonGet('/agents/runtime', <dynamic>[]);
    fake.jsonGet('/onboarding/passkey', <String, dynamic>{'passkey': null});
  }

  group('app-root session / cache isolation', () {
    testWidgets('a fresh connection drops the previous session\'s cached '
        'rows before its own fetch resolves', (tester) async {
      stubAuthenticatedRestore();
      // Gate the settings-list fetches so the post-invalidation fetch stays
      // observable; the seeded rows must be gone regardless of it.
      final gates = List.generate(3, (_) => Completer<http.StreamedResponse>());
      fake.handle('GET', '/providers', (_) => gates[0].future);
      fake.handle('GET', '/agents', (_) => gates[1].future);
      fake.handle('GET', '/apps/all', (_) => gates[2].future);

      seedPreviousSessionRows();

      await withFakeHttp(fake, () async {
        await tester.pumpWidget(const MyApp());
        await pumpSettled(tester);
        expect(find.byType(DashboardScreen), findsOneWidget);

        // Open Settings -> Agents tab. The connection flip invalidated the
        // cache, so no stale row hydrates — only the gated fetch is pending.
        await tapWithFake(tester, find.byTooltip('Settings'));
        await tapWithFake(tester, find.text('Agents'));

        expect(find.text('OLD SESSION AGENT'), findsNothing);

        for (final gate in gates) {
          gate.complete(FakeHttp.json(200, <dynamic>[]));
        }
        await pumpSettled(tester);
        expect(find.text('OLD SESSION AGENT'), findsNothing);
      });

      // The new session's own fetches still ran.
      expect(fake.wasCalled('GET', '/agents'), isTrue);
    });

    testWidgets('a UI disconnect clears auth state and the cached rows',
        (tester) async {
      stubAuthenticatedRestore();
      // Gate the settings-list fetches the Settings screen would use.
      final gates = List.generate(3, (_) => Completer<http.StreamedResponse>());
      fake.handle('GET', '/providers', (_) => gates[0].future);
      fake.handle('GET', '/agents', (_) => gates[1].future);
      fake.handle('GET', '/apps/all', (_) => gates[2].future);

      await pumpApp(tester);
      expect(find.byType(DashboardScreen), findsOneWidget);

      // Rows written during this session must not survive it.
      seedPreviousSessionRows();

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

      // Teardown wiped the credentials ...
      expect(secureStore['secure_username'], isNull);
      expect(secureStore['secure_password'], isNull);
      // The status line may be scrolled above the button that was tapped.
      expect(
        find.text('Disconnected', skipOffstage: false),
        findsWidgets,
      );

      // ... and the process-wide cache went with the session.
      expect(
        DataCache.instance.get<List<AgentRecord>>('settings:agents'),
        isNull,
      );
      expect(
        DataCache.instance.get<List<ProviderRecord>>('settings:providers'),
        isNull,
      );

      // Release the gated fetches so no pending futures remain at test end.
      for (final gate in gates) {
        gate.complete(FakeHttp.json(200, <dynamic>[]));
      }
      await pumpSettled(tester);
    });
  });
}
