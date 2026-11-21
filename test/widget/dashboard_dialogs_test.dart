/// Hermetic coverage for the two dialogs opened from [DashboardScreen] that
/// had no tests: the agent *detail* dialog (tap a card) and the non-happy
/// states of the agent *context* dialog (empty body and load error/retry).
///
/// All HTTP goes through [FakeHttp]; the background settings prefetch is
/// stubbed with harmless empty responses so no assertion depends on a 404.
library;

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class FakeBackend extends BackendConnectionService {}

Map<String, dynamic> runtimeJson({
  String id = 'a1',
  String name = 'Alpha',
  String status = 'active',
  String? modelRef,
  String? backupModelRef,
  int maxPastActions = 27,
  int contextWindow = 16384,
  int notesCount = 11,
  int diaryCount = 12,
  int alarmsCount = 13,
  int installedAppsCount = 14,
  int enabledAppsCount = 9,
  int openTabs = 2,
  String? latestDiary,
}) {
  final agent = <String, dynamic>{
    'agent_id': id,
    'name': name,
    'status': status,
    'context_window': contextWindow,
    'max_past_actions': maxPastActions,
  };
  if (modelRef != null) agent['model_ref'] = modelRef;
  if (backupModelRef != null) agent['backup_model_ref'] = backupModelRef;

  final runtime = <String, dynamic>{
    'agent': agent,
    'notes_count': notesCount,
    'diary_count': diaryCount,
    'alarms_count': alarmsCount,
    'installed_apps_count': installedAppsCount,
    'enabled_apps_count': enabledAppsCount,
    'open_tabs': List.generate(openTabs, (i) => {'tab': i}),
  };
  if (latestDiary != null) runtime['latest_diary'] = latestDiary;
  return runtime;
}

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    DataCache.instance.invalidateAll();
    // DashboardScreen prefetches settings in the background.
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> startDashboard(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: DashboardScreen(
            apiClient: apiClient,
            backendService: FakeBackend(),
            onDisconnect: () {},
          ),
        ),
      );
      await pumpSettled(tester);
    });
  }

  group('agent detail dialog', () {
    testWidgets('a card tap opens a dialog with every runtime field',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        runtimeJson(
          modelRef: 'provider::model',
          backupModelRef: 'provider::backup',
          latestDiary: 'Dear diary',
        ),
      ]);

      await startDashboard(tester);
      await tester.tap(find.text('Alpha'));
      await pumpSettled(tester);

      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      Finder inDialog(String text) =>
          find.descendant(of: dialog, matching: find.text(text));

      expect(inDialog('ID'), findsOneWidget);
      expect(inDialog('a1'), findsOneWidget);
      expect(inDialog('Status'), findsOneWidget);
      expect(inDialog('active'), findsOneWidget);
      expect(inDialog('Context Window'), findsOneWidget);
      expect(inDialog('16384'), findsOneWidget);
      expect(inDialog('Model'), findsOneWidget);
      expect(inDialog('provider::model'), findsOneWidget);
      expect(inDialog('Backup'), findsOneWidget);
      expect(inDialog('provider::backup'), findsOneWidget);
      expect(inDialog('Past Actions'), findsOneWidget);
      expect(inDialog('27'), findsOneWidget);
      expect(inDialog('Notes'), findsOneWidget);
      expect(inDialog('11'), findsOneWidget);
      expect(inDialog('Diary Entries'), findsOneWidget);
      expect(inDialog('12'), findsOneWidget);
      expect(inDialog('Active Alarms'), findsOneWidget);
      expect(inDialog('13'), findsOneWidget);
      expect(inDialog('Open Tabs'), findsOneWidget);
      expect(inDialog('2'), findsOneWidget);
      expect(inDialog('Installed Apps'), findsOneWidget);
      expect(inDialog('14'), findsOneWidget);
      expect(inDialog('Apps Enabled'), findsOneWidget);
      expect(inDialog('9'), findsOneWidget);
      expect(inDialog('Latest Diary'), findsOneWidget);
      expect(inDialog('Dear diary'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('omits optional model, backup and diary rows when absent',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[runtimeJson()]);

      await startDashboard(tester);
      await tester.tap(find.text('Alpha'));
      await pumpSettled(tester);

      final dialog = find.byType(AlertDialog);
      Finder inDialog(String text) =>
          find.descendant(of: dialog, matching: find.text(text));

      expect(inDialog('Model'), findsNothing);
      expect(inDialog('Backup'), findsNothing);
      expect(inDialog('Latest Diary'), findsNothing);
      // Core rows are still present.
      expect(inDialog('ID'), findsOneWidget);
      expect(inDialog('Status'), findsOneWidget);
    });
  });

  group('agent context dialog non-happy paths', () {
    // The context Future is created inside showDialog's builder when the
    // visibility button is tapped, so the whole interaction must run inside
    // the withFakeHttp zone (same pattern as dashboard_screen_test.dart).
    Future<void> openContextInZone(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DashboardScreen(
            apiClient: apiClient,
            backendService: FakeBackend(),
            onDisconnect: () {},
          ),
        ),
      );
      await pumpSettled(tester);
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await pumpSettled(tester);
    }

    testWidgets('an empty context string renders the empty state',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[runtimeJson()]);
      fake.jsonGet('/agents/a1/context', {'context': ''});

      await withFakeHttp(fake, () => openContextInZone(tester));

      expect(find.text('Context — Alpha'), findsOneWidget);
      expect(find.text('Context is empty'), findsOneWidget);
      expect(find.byType(ErrorWithRetry), findsNothing);
    });

    testWidgets('a load error renders ErrorWithRetry with the error text',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[runtimeJson()]);
      fake.jsonGet('/agents/a1/context', {'detail': 'context boom'},
          statusCode: 500);

      await withFakeHttp(fake, () => openContextInZone(tester));

      expect(find.text('Context — Alpha'), findsOneWidget);
      expect(find.byType(ErrorWithRetry), findsOneWidget);
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
    });

    testWidgets('retry re-awaits the original failed future (see UX-REVIEW)',
        (tester) async {
      var attempts = 0;
      fake.jsonGet('/agents/runtime', <dynamic>[runtimeJson()]);
      fake.handle('GET', '/agents/a1/context', (_) {
        attempts++;
        return Future.value(
          FakeHttp.json(500, {'detail': 'context boom'}),
        );
      });

      await withFakeHttp(fake, () async {
        await openContextInZone(tester);

        expect(attempts, 1);
        expect(find.byType(ErrorWithRetry), findsOneWidget);

        await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
        await pumpSettled(tester);
      });

      // The dialog captures the Future once in showDialog's builder; retrying
      // awaits that same already-failed Future, so the error returns and NO
      // second HTTP request is made. Filed as an app bug in UX-REVIEW.md.
      expect(attempts, 1);
      expect(find.byType(ErrorWithRetry), findsOneWidget);
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
    });
  });
}
