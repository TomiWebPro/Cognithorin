import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/settings/tabs/connection_tab.dart';
import 'package:cognithor_frontend/settings/tabs/notes_tab.dart';
import 'package:cognithor_frontend/settings/tabs/security_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
  late _FakeBackend backend;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    backend = _FakeBackend();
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

  testWidgets('constructs a tab body only after its first selection', (
    tester,
  ) async {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[_agentJson('a1', 'Alpha')]);
    fake.jsonGet('/apps/all', <dynamic>[]);
    fake.jsonGet('/agents/a1/notes', {'notes': <dynamic>[]});

    await withFakeHttp(fake, () async {
      await pumpSettings(tester);

      List<Widget> tabChildren() =>
          tester.widget<TabBarView>(find.byType(TabBarView)).children;

      expect(tabChildren().whereType<SizedBox>(), hasLength(9));
      expect(find.byType(ConnectionTab), findsOneWidget);
      expect(find.byType(NotesTab, skipOffstage: false), findsNothing);
      expect(find.byType(SecurityTab, skipOffstage: false), findsNothing);
      expect(fake.callCount('GET', '/agents/a1/notes'), 0);

      await tester.tap(find.text('Notes'));
      await settle(tester);

      expect(tabChildren().whereType<SizedBox>(), hasLength(8));
      expect(find.byType(NotesTab), findsOneWidget);
      expect(find.byType(SecurityTab, skipOffstage: false), findsNothing);
      expect(fake.callCount('GET', '/agents/a1/notes'), 1);
    });
  });

  testWidgets('keeps a visited tab alive with its selected agent', (
    tester,
  ) async {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[
      _agentJson('a1', 'Alpha'),
      _agentJson('b2', 'Bravo'),
    ]);
    fake.jsonGet('/apps/all', <dynamic>[]);
    fake.jsonGet('/agents/a1/notes', {'notes': <dynamic>[]});
    fake.jsonGet('/agents/b2/notes', {'notes': <dynamic>[]});

    await withFakeHttp(fake, () async {
      await pumpSettings(tester);
      await tester.tap(find.text('Notes'));
      await settle(tester);

      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await settle(tester);
      await tester.tap(find.text('Bravo (b2)').last);
      await settle(tester);
      expect(fake.callCount('GET', '/agents/b2/notes'), 1);

      await tester.tap(find.text('Providers'));
      await settle(tester);
      expect(find.byType(NotesTab, skipOffstage: false), findsOneWidget);

      await tester.tap(find.text('Notes'));
      await settle(tester);
      expect(find.text('Bravo (b2)'), findsOneWidget);
      expect(fake.callCount('GET', '/agents/a1/notes'), 1);
      expect(fake.callCount('GET', '/agents/b2/notes'), 1);
    });
  });
}
