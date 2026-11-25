import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/settings/tabs/agents_tab.dart';
import 'package:cognithor_frontend/settings/tabs/connection_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// A backend whose connection state a test can flip at will. Flipping it to
/// connected is the only trigger SettingsScreen needs to quietly refresh its
/// already-populated lists; no socket, timer or plugin is involved.
class _MutableBackend extends BackendConnectionService {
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

Map<String, dynamic> _agent(String id, String name) => {
      'id': 1,
      'agent_id': id,
      'name': name,
      'status': 'active',
      'context_window': 4096,
    };

/// Locks two real failure paths of SettingsScreen's three-list coordinator that
/// the suite had not observed:
///
///  * a *background* refresh failure, where each list is already populated and
///    so swallows its own error — stale rows stay on screen with no global
///    error banner and no shimmer;
///  * a *partial* first load, where one list is empty and its GET fails while
///    the other two load — the error is recorded but the shell still renders
///    its tabs with the data that did arrive.
///
/// Every HTTP call is routed through [FakeHttp]; no network is touched.
void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late _MutableBackend backend;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    backend = _MutableBackend();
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

  void populateAllLists() {
    fake.jsonGet('/providers', [
      {'id': 1, 'name': 'openai', 'base_url': 'https://x.test'},
    ]);
    fake.jsonGet('/agents', [_agent('a1', 'Alpha')]);
    fake.jsonGet('/apps/all', [
      {'id': 1, 'app_id': 'notes', 'name': 'Notes'},
    ]);
  }

  void failAllLists() {
    for (final path in ['/providers', '/agents', '/apps/all']) {
      fake.jsonGet(path, {'detail': 'boom'}, statusCode: 500);
    }
  }

  group('SettingsScreen failed background refresh', () {
    testWidgets('a failed quiet refresh keeps stale rows and shows no error',
        (tester) async {
      populateAllLists();

      await withFakeHttp(fake, () async {
        await pumpSettings(tester);
        await tester.tap(find.text('Agents'));
        await settle(tester);
      });
      expect(find.byType(AgentsTab), findsOneWidget);
      expect(find.text('Alpha'), findsOneWidget);
      expect(fake.callCount('GET', '/agents'), 1);

      // All lists are populated, so the reconnect path takes the quiet
      // background refresh branch. Make every refresh GET fail.
      failAllLists();
      final countsBefore = [
        fake.callCount('GET', '/providers'),
        fake.callCount('GET', '/agents'),
        fake.callCount('GET', '/apps/all'),
      ];

      await withFakeHttp(fake, () async {
        backend.emitConnected(true);
        await settle(tester);
      });

      // Each loader swallows its own failure when its list is non-empty, so
      // none of the three errors escapes to the shell: the stale row stays,
      // there is no shimmer and no ErrorWithRetry anywhere on the screen.
      expect([
        fake.callCount('GET', '/providers'),
        fake.callCount('GET', '/agents'),
        fake.callCount('GET', '/apps/all'),
      ], countsBefore.map((c) => c + 1).toList());
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.byType(SettingsShimmer), findsNothing);
      expect(find.byType(ErrorWithRetry), findsNothing);
      // A failed GET never overwrites the last good snapshot in the cache, so
      // a later mount still hydrates the row the user is currently seeing.
      final cached =
          DataCache.instance.get<List<AgentRecord>>('settings:agents');
      expect(cached, hasLength(1));
      expect(cached!.single.name, 'Alpha');
    });
  });

  group('SettingsScreen partial first load', () {
    testWidgets('a failing empty list among successful ones still renders the '
        'shell with the data that loaded', (tester) async {
      fake.jsonGet('/providers', [
        {'id': 1, 'name': 'openai', 'base_url': 'https://x.test'},
      ]);
      fake.jsonGet('/agents', {'detail': 'boom'}, statusCode: 500);
      fake.jsonGet('/apps/all', [
        {'id': 1, 'app_id': 'notes', 'name': 'Notes'},
      ]);

      await withFakeHttp(fake, () async {
        await pumpSettings(tester);
      });

      expect(fake.callCount('GET', '/providers'), 1);
      expect(fake.callCount('GET', '/agents'), 1);
      expect(fake.callCount('GET', '/apps/all'), 1);
      // _loadAgents rethrows because its list is empty, so the shell records
      // an error — but the global ErrorWithRetry is only shown when *all three*
      // lists are empty. With providers and apps present the tabs render.
      expect(find.byType(ConnectionTab), findsOneWidget);
      expect(find.byType(ErrorWithRetry), findsNothing);
      expect(find.byType(SettingsShimmer), findsNothing);
      // Only the successful lists are cached; the failed one leaves no stale or
      // placeholder snapshot behind.
      expect(
        DataCache.instance.get<List<ProviderRecord>>('settings:providers'),
        hasLength(1),
      );
      expect(DataCache.instance.get('settings:agents'), isNull);

      // The successfully loaded lists are still usable: the Agents destination
      // opens with its own empty state rather than a shell-level failure.
      await withFakeHttp(fake, () async {
        await tester.tap(find.text('Agents'));
        await settle(tester);
      });
      expect(find.byType(AgentsTab), findsOneWidget);
    });
  });
}
