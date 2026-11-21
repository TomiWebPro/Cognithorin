/// Hermetic failure/retry coverage for [AppsTab]'s list load.
///
/// `apps_tab_test.dart` covers the happy path, the shimmer, cache-first render
/// and a failed *per-agent* fetch, but its `throwOnGetApps` flag is never set:
/// a failed top-level `GET /apps/all` is untested. The tab's `_fullLoad` has a
/// `finally` (clearing the shimmer) but no `catch`, so the failure settles to
/// the ordinary "No apps registered" empty state with no in-tab error, and the
/// rejected future escapes as an unhandled error (see UX-REVIEW.md). These
/// tests lock that real contract and prove the Refresh button and FAB still
/// retry and can recover. All service calls are hand-faked; no socket, plugin
/// channel or real timer is touched.
library;

import 'dart:async';
import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class FailingLoaderAppService extends AppService {
  FailingLoaderAppService() : super(ApiClient());

  List<AppRecord> apps = <AppRecord>[];
  bool failGetApps = false;
  final Set<String> failGetAgentApps = {};
  int getAppsCalls = 0;

  @override
  Future<List<AppRecord>> getApps({bool all = false}) async {
    getAppsCalls++;
    if (failGetApps) throw StateError('apps load failed');
    return List<AppRecord>.unmodifiable(apps);
  }

  @override
  Future<List<AgentAppRecord>> getAgentApps(
    String agentId, {
    bool enabledOnly = false,
  }) async {
    if (failGetAgentApps.contains(agentId)) {
      throw StateError('agent apps failed');
    }
    return <AgentAppRecord>[];
  }
}

AppRecord makeApp(String appId, String name) => AppRecord(
      appId: appId,
      name: name,
      manifest: jsonEncode(<String, dynamic>{}),
    );

void main() {
  late FailingLoaderAppService apps;
  late ApiClient apiClient;
  late List<AgentRecord> agents;
  final cache = DataCache.instance;

  setUp(() {
    cache.invalidateAll();
    apps = FailingLoaderAppService();
    apiClient = ApiClient();
    agents = <AgentRecord>[AgentRecord(agentId: 'a1', name: 'Alpha')];
  });

  tearDown(() => cache.invalidateAll());

  Widget buildTab() => MaterialApp(
        home: Scaffold(
          body: AppsTab(
            apiClient: apiClient,
            appService: apps,
            agents: agents,
            onRefresh: () {},
          ),
        ),
      );

  /// Pumps [buildTab] while capturing uncaught zone errors. `_fullLoad` does
  /// not catch a failed `getApps`, so the rejected future escapes to the test
  /// zone rather than being available via [WidgetTester.takeException]; the
  /// nested zone catches it without failing the test, while the captured list
  /// must match the one expected error exactly (so real render errors still
  /// surface as extra entries or as a mismatch).
  Future<List<Object>> pumpTab(WidgetTester tester) async {
    final captured = <Object>[];
    await runZonedGuarded(
      () async {
        await tester.pumpWidget(buildTab());
        await pumpSettled(tester);
      },
      (error, _) => captured.add(error),
    );
    return captured;
  }

  Matcher loadFailure() => isA<StateError>()
      .having((e) => e.message, 'message', 'apps load failed');

  group('AppsTab failed list load', () {
    testWidgets('settles to the empty state and keeps the Refresh retry',
        (tester) async {
      apps.failGetApps = true;

      final errors = await pumpTab(tester);

      // _fullLoad's finally clears the shimmer, so a failed load is
      // indistinguishable from a genuinely empty backend in the UI.
      expect(errors, hasLength(1));
      expect(errors.single, loadFailure());
      expect(apps.getAppsCalls, 1);
      expect(find.text('No apps registered'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // The empty-state button still drives a fresh attempt.
      apps.failGetApps = false;
      await tester.tap(find.widgetWithText(OutlinedButton, 'Refresh'));
      await pumpSettled(tester);

      expect(apps.getAppsCalls, 2);
      expect(find.text('No apps registered'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a successful Refresh after a failure renders the apps',
        (tester) async {
      apps.failGetApps = true;
      apps.apps = [makeApp('weather', 'Weather')];

      final errors = await pumpTab(tester);

      expect(errors, hasLength(1));
      expect(errors.single, loadFailure());
      expect(find.text('No apps registered'), findsOneWidget);

      apps.failGetApps = false;
      await tester.tap(find.widgetWithText(OutlinedButton, 'Refresh'));
      await pumpSettled(tester);

      expect(apps.getAppsCalls, 2);
      expect(find.text('Weather'), findsOneWidget);
      expect(find.text('No apps registered'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a failed reload leaves cached rows on screen', (tester) async {
      cache.set(
        'apps:all',
        [makeApp('cached', 'Cached App')],
        group: 'apps',
      );
      apps.apps = [makeApp('fresh', 'Fresh App')];
      apps.failGetApps = true;

      final errors = await pumpTab(tester);

      // Cache-first render wins: the failed network load must not blank out
      // rows the user is already looking at.
      expect(errors, hasLength(1));
      expect(errors.single, loadFailure());
      expect(find.text('Cached App'), findsOneWidget);
      expect(find.text('Fresh App'), findsNothing);
      expect(find.text('No apps registered'), findsNothing);

      apps.failGetApps = false;
      // Two mini FABs now share the corner (Register + Refresh); target the
      // refresh one by tooltip.
      await tester.tap(find.byTooltip('Refresh apps'));
      await pumpSettled(tester);

      expect(apps.getAppsCalls, 2);
      expect(find.text('Fresh App'), findsOneWidget);
      expect(find.text('Cached App'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
