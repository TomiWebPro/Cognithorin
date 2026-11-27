import 'dart:convert';

import 'package:cognithor_frontend/capabilities/browser/capability_lifecycle.dart';
import 'package:cognithor_frontend/capabilities/browser/capability_state_badge.dart';
import 'package:cognithor_frontend/capabilities/browser/config_readiness.dart';
import 'package:cognithor_frontend/capabilities/browser/config_readiness_notice.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Serves the registry list and the enabled-installation list separately, as
/// the backend does: `GET /agents/{id}/apps/enabled` filters only on
/// `is_enabled`, so an unavailable or source-missing installation still appears
/// here. No writes are needed — this card only observes lifecycle state.
class EnabledAppsService extends AppService {
  EnabledAppsService() : super(ApiClient());

  List<AppRecord> apps = <AppRecord>[];
  List<AgentAppRecord> enabled = <AgentAppRecord>[];

  @override
  Future<List<AppRecord>> getApps({bool all = false}) async =>
      List<AppRecord>.unmodifiable(apps);

  @override
  Future<List<AgentAppRecord>> getAgentApps(
    String agentId, {
    bool enabledOnly = false,
  }) async =>
      List<AgentAppRecord>.of(enabled);
}

void main() {
  late EnabledAppsService service;
  final cache = DataCache.instance;
  final agents = <AgentRecord>[AgentRecord(agentId: 'a1', name: 'Alpha')];

  setUp(() {
    cache.invalidateAll();
    service = EnabledAppsService();
  });

  tearDown(() => cache.invalidateAll());

  AppRecord app({bool available = true}) =>
      AppRecord(appId: 'weather', name: 'Weather', isAvailable: available);

  AgentAppRecord installed() =>
      AgentAppRecord(agentId: 'a1', appId: 'weather', isEnabled: true);

  Future<void> pumpApps(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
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

  /// Scope badge assertions to the Enabled Apps card: the per-agent catalog
  /// card and the missing-sources card render their own badges too (and the
  /// latter would add a second "Unavailable" label for the source-missing case).
  Finder enabledBadges() => find.descendant(
        of: find.ancestor(
          of: find.text('Enabled Apps'),
          matching: find.byType(Card),
        ),
        matching: find.byType(CapabilityStateBadge),
      );

  Finder enabledNotices() => find.descendant(
        of: find.ancestor(
          of: find.text('Enabled Apps'),
          matching: find.byType(Card),
        ),
        matching: find.byType(ConfigReadinessNotice),
      );

  group('AppsTab enabled-apps lifecycle states', () {
    testWidgets('a healthy enabled app needs no anomaly badge', (tester) async {
      service.apps = [app()];
      service.enabled = [installed()];

      await pumpApps(tester);

      expect(enabledBadges(), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an enabled but unavailable app is not shown as healthy',
        (tester) async {
      service.apps = [app(available: false)];
      service.enabled = [installed()];

      await pumpApps(tester);

      expect(enabledBadges(), findsOneWidget);
      final badge = tester.widget<CapabilityStateBadge>(enabledBadges());
      expect(badge.lifecycle.state, CapabilityLifecycleState.unavailable);
      expect(badge.lifecycle.label, 'Unavailable');
      expect(badge.lifecycle.reason, contains('cannot be enabled'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('an enabled installation whose source was unregistered is '
        'reported unavailable with its real cause', (tester) async {
      // No catalog row for 'weather': the registry deleted the app while its
      // enabled installation remained. Keep another app in the catalog so the
      // tab renders; the backend's enabled list still returns the orphan.
      service.apps = [
        AppRecord(appId: 'notes', name: 'Notes'),
      ];
      service.enabled = [installed()];

      await pumpApps(tester);

      expect(enabledBadges(), findsOneWidget);
      final badge = tester.widget<CapabilityStateBadge>(enabledBadges());
      expect(badge.lifecycle.state, CapabilityLifecycleState.unavailable);
      expect(badge.lifecycle.reason, contains('source is missing'));
      expect(tester.takeException(), isNull);
    });
  });

  group('AppsTab enabled-apps needs-configuration', () {
    AppRecord appWithSchema() => AppRecord(
          appId: 'weather',
          name: 'Weather',
          manifest: jsonEncode({
            'config_schema': [
              {'name': 'api_key', 'type': 'string', 'required': true},
            ],
          }),
        );

    AgentAppRecord installedWithConfig(String? config) => AgentAppRecord(
          agentId: 'a1',
          appId: 'weather',
          isEnabled: true,
          config: config,
        );

    testWidgets('an enabled app missing a required setting is flagged in the '
        'live-world card without echoing values', (tester) async {
      service.apps = [appWithSchema()];
      service.enabled = [installedWithConfig(null)];

      await pumpApps(tester);

      expect(enabledNotices(), findsOneWidget);
      expect(find.text('Needs configuration: api_key'), findsOneWidget);
      final tooltip = tester.widget<Tooltip>(
        find.descendant(
          of: enabledNotices(),
          matching: find.byType(Tooltip),
        ),
      );
      expect(tooltip.message, contains(ConfigReadiness.missingConfigNotice));
      expect(tooltip.message, isNot(contains('api_key=')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('an enabled app with the required setting stored needs no '
        'notice', (tester) async {
      service.apps = [appWithSchema()];
      service.enabled = [
        installedWithConfig(jsonEncode({'api_key': 'top-secret-value'})),
      ];

      await pumpApps(tester);

      expect(enabledNotices(), findsNothing);
      expect(find.textContaining('Needs configuration'), findsNothing);
      // The stored value is never rendered anywhere in the card.
      expect(find.textContaining('top-secret-value'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an enabled installation with no registry source makes no '
        'readiness guess', (tester) async {
      // No catalog row for 'weather': the source was unregistered while its
      // enabled installation remained. With no manifest there is no schema to
      // read, so the card must not claim the config is complete or missing.
      service.apps = [AppRecord(appId: 'notes', name: 'Notes')];
      service.enabled = [installedWithConfig(null)];

      await pumpApps(tester);

      expect(enabledNotices(), findsNothing);
      expect(find.textContaining('Needs configuration'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
