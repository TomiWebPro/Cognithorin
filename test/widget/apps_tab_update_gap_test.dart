/// The Apps tab must make the `updating` state readable without inventing
/// backend reconciliation. The browser shows one explainable row stating that
/// updates are not reconciled, backed by the installations it actually loaded,
/// and renders no Update/Reconcile control that cannot succeed.
library;

import 'package:cognithor_frontend/capabilities/browser/update_gap.dart';
import 'package:cognithor_frontend/capabilities/browser/update_gap_notice.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _UpdateGapService extends AppService {
  _UpdateGapService({required this.installed}) : super(ApiClient());

  final List<AgentAppRecord> installed;

  @override
  Future<List<AppRecord>> getApps({bool all = false}) async => [
        AppRecord(appId: 'weather', name: 'Weather'),
      ];

  @override
  Future<List<AgentAppRecord>> getAgentApps(
    String agentId, {
    bool enabledOnly = false,
  }) async =>
      List<AgentAppRecord>.of(installed);
}

void main() {
  final cache = DataCache.instance;
  final agents = <AgentRecord>[AgentRecord(agentId: 'a1', name: 'Alpha')];

  tearDown(() => cache.invalidateAll());

  Future<void> pumpApps(WidgetTester tester, _UpdateGapService service) async {
    cache.invalidateAll();
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppsTab(
            apiClient: ApiClient(),
            appService: service,
            agents: agents,
            onRefresh: () {},
          ),
        ),
      ),
    );
    await pumpSettled(tester);
  }

  Finder deadAction(String label) => find.byWidgetPredicate(
        (w) => w is ButtonStyleButton && w.child is Text && (w.child as Text).data == label,
      );

  group('AppsTab updating truth', () {
    testWidgets('the updating gap is readable and explains the missing control',
        (tester) async {
      await pumpApps(
        tester,
        _UpdateGapService(installed: [
          AgentAppRecord(
            agentId: 'a1',
            appId: 'weather',
            config: '{"key":"secret-value"}',
          ),
        ]),
      );

      final notice = find.byType(UpdateGapNotice);
      expect(notice, findsOneWidget);
      expect(
        find.descendant(
          of: notice,
          matching: find.text(UpdateGap.label),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: notice,
          matching: find.textContaining('1 installed capability has stored settings'),
        ),
        findsOneWidget,
      );
      // The full backend gap is one tooltip away and stored values are never
      // echoed anywhere in the browser.
      final tooltip = tester.widget<Tooltip>(
        find.descendant(of: notice, matching: find.byType(Tooltip)),
      );
      expect(tooltip.message, contains('does not migrate stored settings'));
      expect(find.textContaining('secret-value'), findsNothing);

      // No action pretends a reconcile is possible.
      expect(deadAction('Update'), findsNothing);
      expect(deadAction('Reconcile'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no stored settings reports an honest scope, not a fake state',
        (tester) async {
      await pumpApps(
        tester,
        _UpdateGapService(installed: [
          AgentAppRecord(agentId: 'a1', appId: 'weather'),
        ]),
      );

      expect(
        find.textContaining('No stored settings are in scope'),
        findsOneWidget,
      );
      expect(find.textContaining('up to date'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
