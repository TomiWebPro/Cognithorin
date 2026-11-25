import 'dart:async';

import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/settings/tabs/agents_tab.dart';
import 'package:cognithor_frontend/settings/tabs/connection_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// A backend whose connection state a test can flip at will. Exercising
/// SettingsScreen's `_onBackendChanged` listener through a real
/// [BackendConnectionService] notification needs no platform channel, timer
/// or socket — only this mutable, in-memory fake.
class MutableBackend extends BackendConnectionService {
  bool _connected = false;

  @override
  bool get isConnected => _connected;

  @override
  BackendInfo? get backendInfo => null;

  @override
  void startMonitoring() {}

  @override
  void stopMonitoring() {}

  void emitConnected(bool value) {
    _connected = value;
    notifyListeners();
  }
}

Map<String, dynamic> _agentJson(String id, String name) => {
      'id': 1,
      'agent_id': id,
      'name': name,
      'status': 'active',
      'context_window': 4096,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late MutableBackend backend;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    backend = MutableBackend();
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  /// Pumps the sidebar (200 ms), TabBarView page and shimmer frames.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  Future<void> pumpSettings(WidgetTester tester) async {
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
  }

  void emptyLists() {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps/all', <dynamic>[]);
  }

  /// Opens the Agents tab so parsed records are observable on screen.
  Future<void> openAgents(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.tap(find.text('Agents'));
      await settle(tester);
    });
    expect(find.byType(AgentsTab), findsOneWidget);
  }

  group('SettingsScreen backend reconnect reload', () {
    testWidgets('reconnect refreshes populated lists in the background, '
        'keeping stale rows until fresh data arrives', (tester) async {
      // All three lists must be populated for _loadAll to choose the
      // quiet background-refresh path instead of a full shimmering reload.
      fake.jsonGet('/providers', <dynamic>[
        {'id': 1, 'name': 'openai', 'base_url': 'https://x.test'},
      ]);
      fake.jsonGet('/agents', <dynamic>[_agentJson('a1', 'Alpha')]);
      fake.jsonGet('/apps/all', <dynamic>[
        {'id': 1, 'app_id': 'notes', 'name': 'Notes'},
      ]);

      await withFakeHttp(fake, () => pumpSettings(tester));
      await openAgents(tester);
      expect(find.text('Alpha'), findsWidgets);
      expect(fake.callCount('GET', '/agents'), 1);

      // Gate the whole refresh so its in-flight state is observable.
      final gates = List.generate(
        3,
        (_) => Completer<http.StreamedResponse>(),
      );
      fake.handle('GET', '/providers', (_) => gates[0].future);
      fake.handle('GET', '/agents', (_) => gates[1].future);
      fake.handle('GET', '/apps/all', (_) => gates[2].future);

      await withFakeHttp(fake, () async {
        backend.emitConnected(true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      });

      // A populated list refreshes quietly: no shimmer, and the previous row
      // stays on screen until the new response lands.
      expect(find.byType(SettingsShimmer), findsNothing);
      expect(find.text('Alpha'), findsWidgets);
      expect(fake.callCount('GET', '/agents'), 2);

      gates[0].complete(FakeHttp.json(200, <dynamic>[
        {'id': 1, 'name': 'openai', 'base_url': 'https://x.test'},
      ]));
      gates[1].complete(
        FakeHttp.json(200, <dynamic>[_agentJson('a2', 'Bravo')]),
      );
      gates[2].complete(FakeHttp.json(200, <dynamic>[
        {'id': 1, 'app_id': 'notes', 'name': 'Notes'},
      ]));
      await withFakeHttp(fake, () => settle(tester));

      expect(find.byType(SettingsShimmer), findsNothing);
      expect(find.text('Alpha'), findsNothing);
      expect(find.text('Bravo'), findsWidgets);
    });

    testWidgets('reconnect with empty lists re-runs the full load',
        (tester) async {
      emptyLists();
      await withFakeHttp(fake, () => pumpSettings(tester));
      expect(find.byType(ConnectionTab), findsOneWidget);
      expect(fake.callCount('GET', '/providers'), 1);
      expect(fake.callCount('GET', '/agents'), 1);
      expect(fake.callCount('GET', '/apps/all'), 1);

      await withFakeHttp(fake, () async {
        backend.emitConnected(true);
        await settle(tester);
      });

      expect(fake.callCount('GET', '/providers'), 2);
      expect(fake.callCount('GET', '/agents'), 2);
      expect(fake.callCount('GET', '/apps/all'), 2);
      expect(find.byType(ConnectionTab), findsOneWidget);
    });

    testWidgets('a disconnect notification does not reload any list',
        (tester) async {
      emptyLists();
      await withFakeHttp(fake, () => pumpSettings(tester));

      // First a real reconnect bumps the counts once.
      await withFakeHttp(fake, () async {
        backend.emitConnected(true);
        await settle(tester);
      });
      final counts = [
        fake.callCount('GET', '/providers'),
        fake.callCount('GET', '/agents'),
        fake.callCount('GET', '/apps/all'),
      ];
      expect(counts, [2, 2, 2]);

      // Dropping the connection notifies listeners too, but the guard in
      // _onBackendChanged means no further load is issued.
      await withFakeHttp(fake, () async {
        backend.emitConnected(false);
        await settle(tester);
      });

      expect(fake.callCount('GET', '/providers'), counts[0]);
      expect(fake.callCount('GET', '/agents'), counts[1]);
      expect(fake.callCount('GET', '/apps/all'), counts[2]);
    });
  });
}
