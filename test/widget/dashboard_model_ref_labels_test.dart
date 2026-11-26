/// Hermetic coverage for UX-REVIEW #523: the dashboard's two model-reference
/// surfaces — the card's linked-model line and the detail dialog's Model/Backup
/// rows — must render through the *shared* [AppDisplayLabel.modelRef] humaniser,
/// not a private duplicate.
///
/// The duplicate (`AgentCard.modelRefLabel`) produced a dangling ` — ` for
/// malformed composite keys such as `openai::` / `::gpt-4o`, and its own comment
/// admitted it was a stopgap "until the theme lands" — yet `lib/theme/` has been
/// in this worktree all along. These assertions fail on that old behaviour and
/// pass only once both call sites delegate to the canonical helper.
library;

import 'package:cognithor_frontend/dashboard/agent_card.dart';
import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _FakeBackend extends BackendConnectionService {}

AgentRuntime _runtime({required String? modelRef, String? backupModelRef}) {
  return AgentRuntime(
    agent: AgentRecord(
      agentId: 'a1',
      name: 'Alpha',
      status: 'active',
      modelRef: modelRef,
      backupModelRef: backupModelRef,
      contextWindow: 8192,
    ),
    notesCount: 3,
    diaryCount: 2,
    alarmsCount: 1,
    installedAppsCount: 4,
    enabledAppsCount: 2,
  );
}

Map<String, dynamic> _runtimeJson({
  String? modelRef,
  String? backupModelRef,
}) {
  final agent = <String, dynamic>{
    'agent_id': 'a1',
    'name': 'Alpha',
    'status': 'active',
    'context_window': 8192,
    'max_past_actions': 27,
  };
  if (modelRef != null) agent['model_ref'] = modelRef;
  if (backupModelRef != null) agent['backup_model_ref'] = backupModelRef;
  return <String, dynamic>{
    'agent': agent,
    'notes_count': 3,
    'diary_count': 2,
    'alarms_count': 1,
    'installed_apps_count': 4,
    'enabled_apps_count': 2,
    'open_tabs': <dynamic>[],
  };
}

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    apiClient.setToken('test-jwt');
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> pumpCard(WidgetTester tester, String? modelRef) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AgentCard(
            runtime: _runtime(modelRef: modelRef),
            onStatusChange: (_, _) {},
            onTap: () {},
          ),
        ),
      ),
    );
  }

  group('AgentCard model line', () {
    testWidgets('humanises a well-formed composite key', (tester) async {
      await pumpCard(tester, 'openai::gpt-4o-mini');

      expect(find.text('openai — gpt-4o-mini'), findsOneWidget);
      expect(find.textContaining('::'), findsNothing);
    });

    testWidgets('drops an empty trailing component, not a dangling dash',
        (tester) async {
      await pumpCard(tester, 'openai::');

      expect(find.text('openai'), findsOneWidget);
      expect(find.textContaining(' — '), findsNothing,
          reason: 'the shared formatter must not leave a trailing separator');
    });

    testWidgets('drops an empty leading component', (tester) async {
      await pumpCard(tester, '::gpt-4o');

      expect(find.text('gpt-4o'), findsOneWidget);
      expect(find.textContaining(' — '), findsNothing);
    });
  });

  group('agent detail dialog', () {
    Future<void> openDetail(WidgetTester tester) async {
      await withFakeHttp(fake, () async {
        await tester.pumpWidget(
          MaterialApp(
            home: DashboardScreen(
              apiClient: apiClient,
              backendService: _FakeBackend(),
              onDisconnect: () {},
            ),
          ),
        );
        await pumpSettled(tester);
      });
      await tester.tap(find.text('Alpha'));
      await pumpSettled(tester);
    }

    testWidgets('uses the same shared humaniser for Model and Backup',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        _runtimeJson(modelRef: 'openai::', backupModelRef: '::gpt-4o'),
      ]);
      // Best-effort settings prefetch from DashboardScreen.initState.
      fake.jsonGet('/providers', <dynamic>[]);
      fake.jsonGet('/agents', <dynamic>[]);
      fake.jsonGet('/apps', <dynamic>[]);

      await openDetail(tester);

      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      Finder inDialog(String text) =>
          find.descendant(of: dialog, matching: find.text(text));

      expect(inDialog('Model'), findsOneWidget);
      expect(inDialog('openai'), findsOneWidget,
          reason: 'Model must use AppDisplayLabel.modelRef, not the old helper');
      expect(inDialog('Backup'), findsOneWidget);
      expect(inDialog('gpt-4o'), findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.textContaining('::')),
        findsNothing,
      );
      expect(
        find.descendant(of: dialog, matching: find.textContaining(' — ')),
        findsNothing,
        reason: 'no row may show a dangling composite-key separator',
      );
    });
  });
}
