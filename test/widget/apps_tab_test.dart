import 'dart:async';
import 'dart:convert';

import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/apps_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Hand fake for [AppService]. AppsTab talks only to this service plus the
/// [DataCache] singleton, so no network, secure storage or shared prefs is
/// touched. Every method the widget calls is overridden with an in-memory
/// implementation and records its calls for behaviour assertions.
class FakeAppService extends AppService {
  FakeAppService() : super(ApiClient());

  List<AppRecord> apps = <AppRecord>[];
  final Map<String, List<AgentAppRecord>> _installed = {};

  /// When set, `getApps` blocks until the completer is completed. Used to lock
  /// the cache-first rendering and the shimmer loading state deterministically.
  Completer<void>? getAppsGate;
  bool throwOnGetApps = false;
  final Set<String> failGetAgentApps = {};

  final Set<String> failInstall = {};
  final Set<String> failUninstall = {};
  final Set<String> failEnable = {};
  final Set<String> failDisable = {};
  bool throwOnConfig = false;

  int getAppsCalls = 0;
  final List<String> installCalls = [];
  final List<String> uninstallCalls = [];
  final List<String> enableCalls = [];
  final List<String> disableCalls = [];
  final List<Map<String, dynamic>> configCalls = [];

  void seedInstalled(String agentId, AgentAppRecord record) =>
      _installed.putIfAbsent(agentId, () => <AgentAppRecord>[]).add(record);

  @override
  Future<List<AppRecord>> getApps({bool all = false}) async {
    getAppsCalls++;
    if (getAppsGate != null) await getAppsGate!.future;
    if (throwOnGetApps) throw StateError('load failed');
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
    // AppsTab mutates this list in place for optimistic toggles/uninstalls,
    // so hand back a modifiable copy rather than an unmodifiable view.
    return List<AgentAppRecord>.of(_installed[agentId] ?? const []);
  }

  @override
  Future<AgentAppRecord> installApp(
    String agentId,
    String appId, {
    String? config,
  }) async {
    installCalls.add('$agentId:$appId');
    if (failInstall.contains('$agentId:$appId')) {
      throw StateError('install failed');
    }
    final record = AgentAppRecord(agentId: agentId, appId: appId);
    _installed.putIfAbsent(agentId, () => <AgentAppRecord>[]).add(record);
    return record;
  }

  @override
  Future<List<TabRecord>> getAgentTabs(String agentId) async =>
      const <TabRecord>[];

  @override
  Future<DeleteResult> uninstallApp(String agentId, String appId) async {
    uninstallCalls.add('$agentId:$appId');
    if (failUninstall.contains('$agentId:$appId')) {
      throw StateError('uninstall failed');
    }
    _installed[agentId]?.removeWhere((a) => a.appId == appId);
    return const DeleteResult(deleted: true);
  }

  @override
  Future<AgentAppRecord> enableApp(String agentId, String appId) async {
    enableCalls.add('$agentId:$appId');
    if (failEnable.contains('$agentId:$appId')) {
      throw StateError('enable failed');
    }
    _setEnabled(agentId, appId, true);
    return AgentAppRecord(agentId: agentId, appId: appId, isEnabled: true);
  }

  @override
  Future<AgentAppRecord> disableApp(String agentId, String appId) async {
    disableCalls.add('$agentId:$appId');
    if (failDisable.contains('$agentId:$appId')) {
      throw StateError('disable failed');
    }
    _setEnabled(agentId, appId, false);
    return AgentAppRecord(agentId: agentId, appId: appId, isEnabled: false);
  }

  @override
  Future<AgentAppRecord> setAppConfig(
    String agentId,
    String appId,
    Map<String, dynamic> config,
  ) async {
    configCalls.add(Map<String, dynamic>.from(config));
    if (throwOnConfig) throw StateError('config failed');
    return AgentAppRecord(agentId: agentId, appId: appId);
  }

  void _setEnabled(String agentId, String appId, bool value) {
    final list = _installed[agentId];
    if (list == null) return;
    final idx = list.indexWhere((a) => a.appId == appId);
    if (idx < 0) return;
    final old = list[idx];
    list[idx] = AgentAppRecord(
      id: old.id,
      agentId: old.agentId,
      appId: old.appId,
      isEnabled: value,
      config: old.config,
      installedAt: old.installedAt,
      updatedAt: old.updatedAt,
    );
  }
}

AppRecord makeApp(
  String appId,
  String name, {
  String description = '',
  Map<String, dynamic>? manifest,
}) =>
    AppRecord(
      appId: appId,
      name: name,
      description: description,
      manifest: manifest == null ? null : jsonEncode(manifest),
    );

AgentAppRecord installed(
  String agentId,
  String appId, {
  bool isEnabled = true,
  String? config,
}) =>
    AgentAppRecord(
      agentId: agentId,
      appId: appId,
      isEnabled: isEnabled,
      config: config,
    );

void main() {
  late FakeAppService apps;
  late ApiClient apiClient;
  late List<AgentRecord> agents;
  final cache = DataCache.instance;

  setUp(() {
    cache.invalidateAll();
    apps = FakeAppService();
    apiClient = ApiClient();
    agents = [AgentRecord(agentId: 'a1', name: 'Alpha')];
  });

  tearDown(() => cache.invalidateAll());

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == label,
      );

  Future<void> pumpApps(
    WidgetTester tester, {
    List<AgentRecord>? withAgents,
  }) async {
    // The merged tab stacks two mini FABs (Register + Refresh) at the
    // bottom-right. On the default 800x600 surface an expanded app's
    // trailing per-agent buttons land underneath that overlay, so taps miss.
    // A taller surface keeps the rows clear of the FAB column.
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppsTab(
            apiClient: apiClient,
            appService: apps,
            agents: withAgents ?? agents,
            onRefresh: () {},
          ),
        ),
      ),
    );
    await pumpSettled(tester);
  }

  /// Scrolls [finder] into view before tapping. The per-agent controls live
  /// inside an expanded [ExpansionTile] below the fold, so a plain tap would
  /// land on the viewport instead of the target.
  Future<void> tapWidget(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await pumpSettled(tester);
    await tester.tap(finder);
    await pumpSettled(tester);
  }

  Future<void> expandFirstApp(WidgetTester tester) async {
    await tapWidget(tester, find.byType(ExpansionTile).first);
  }

  /// The merged header adds an app-level 'Unregister app' delete icon (size
  /// 16) next to Edit; the per-agent uninstall keeps size 18. Scope uninstall
  /// taps/assertions to the per-agent button.
  Finder uninstallButton() => find.byWidgetPredicate(
        (w) => w is Icon && w.icon == Icons.delete_outline && w.size == 18,
      );

  group('AppsTab loading and empty states', () {
    testWidgets('shows the shimmer while the first load is pending',
        (tester) async {
      apps.getAppsGate = Completer<void>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppsTab(
              apiClient: apiClient,
              appService: apps,
              agents: agents,
              onRefresh: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(apps.getAppsCalls, 1);
      expect(find.byType(ShimmerWidget), findsNWidgets(4));
      expect(find.text('No apps registered'), findsNothing);
    });

    testWidgets('renders cached apps immediately while reload is pending',
        (tester) async {
      cache.set('apps:all', [makeApp('cached', 'Cached App')], group: 'apps');
      apps.apps = [makeApp('fresh', 'Fresh App')];
      apps.getAppsGate = Completer<void>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppsTab(
              apiClient: apiClient,
              appService: apps,
              agents: agents,
              onRefresh: () {},
            ),
          ),
        ),
      );
      await pumpSettled(tester);

      // Cache-first render: cached data is visible and the shimmer is gone
      // even though the full network load has not completed.
      expect(find.text('Cached App'), findsOneWidget);
      expect(find.text('Fresh App'), findsNothing);
      expect(find.byType(ShimmerWidget), findsNothing);

      apps.getAppsGate!.complete();
      await pumpSettled(tester);

      expect(find.text('Fresh App'), findsOneWidget);
      expect(find.text('Cached App'), findsNothing);
    });

    testWidgets('shows the empty state and reloads from the refresh button',
        (tester) async {
      await pumpApps(tester);

      expect(find.text('No apps registered'), findsOneWidget);
      expect(
        find.text(
          'Built-in apps are auto-discovered; use + to register a custom app',
        ),
        findsOneWidget,
      );
      expect(find.byType(ExpansionTile), findsNothing);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Refresh'));
      await pumpSettled(tester);

      expect(apps.getAppsCalls, 2);
    });

    testWidgets('renders each app with id/version and expands its details',
        (tester) async {
      apps.apps = [
        makeApp('weather', 'Weather', description: 'A weather app'),
      ];

      await pumpApps(tester);

      expect(find.text('Weather'), findsOneWidget);
      expect(find.text('weather v1.0.0'), findsOneWidget);
      expect(find.text('A weather app'), findsNothing);

      await expandFirstApp(tester);

      expect(find.text('A weather app'), findsOneWidget);
      expect(find.textContaining('Author: system'), findsOneWidget);
      expect(find.textContaining('Available: Yes'), findsOneWidget);
    });

    testWidgets('shows a message when there are no agents to install on',
        (tester) async {
      apps.apps = [makeApp('weather', 'Weather')];

      await pumpApps(tester, withAgents: <AgentRecord>[]);
      await expandFirstApp(tester);

      expect(find.text('No agents to install on'), findsOneWidget);
      expect(find.byIcon(Icons.download), findsNothing);
    });
  });

  group('AppsTab install and uninstall', () {
    setUp(() {
      apps.apps = [makeApp('weather', 'Weather')];
    });

    testWidgets('installs for an agent and shows the installed controls',
        (tester) async {
      await pumpApps(tester);
      await expandFirstApp(tester);

      expect(find.byIcon(Icons.download), findsOneWidget);
      await tapWidget(tester, find.byIcon(Icons.download));
      await pumpSettled(tester);

      expect(apps.installCalls, ['a1:weather']);
      expect(find.text('App installed'), findsOneWidget);
      expect(find.byIcon(Icons.download), findsNothing);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
    });

    testWidgets('a failed install leaves the app uninstalled and shows error',
        (tester) async {
      apps.failInstall.add('a1:weather');

      await pumpApps(tester);
      await expandFirstApp(tester);
      await tapWidget(tester, find.byIcon(Icons.download));
      await pumpSettled(tester);

      expect(apps.installCalls, ['a1:weather']);
      expect(find.textContaining('install failed'), findsOneWidget);
      expect(find.byIcon(Icons.download), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNothing);
    });

    testWidgets('uninstalls optimistically and confirms via the service',
        (tester) async {
      apps.seedInstalled('a1', installed('a1', 'weather'));

      await pumpApps(tester);
      await expandFirstApp(tester);

      expect(uninstallButton(), findsOneWidget);
      await tapWidget(tester, uninstallButton());
      await pumpSettled(tester);
      // Uninstall is confirmed through a truthful impact dialog.
      expect(find.text('Uninstall app'), findsOneWidget);
      await tapWidget(tester, find.widgetWithText(FilledButton, 'Uninstall'));

      expect(apps.uninstallCalls, ['a1:weather']);
      expect(find.text('App uninstalled'), findsOneWidget);
      expect(find.byIcon(Icons.download), findsOneWidget);
    });

    testWidgets('restores the app when uninstall fails', (tester) async {
      apps.seedInstalled('a1', installed('a1', 'weather'));
      apps.failUninstall.add('a1:weather');

      await pumpApps(tester);
      await expandFirstApp(tester);
      await tapWidget(tester, uninstallButton());
      await pumpSettled(tester);
      expect(find.text('Uninstall app'), findsOneWidget);
      await tapWidget(tester, find.widgetWithText(FilledButton, 'Uninstall'));

      expect(apps.uninstallCalls, ['a1:weather']);
      expect(find.textContaining('uninstall failed'), findsOneWidget);
      expect(uninstallButton(), findsOneWidget);
      expect(find.byIcon(Icons.download), findsNothing);
    });
  });

  group('AppsTab enable and disable', () {
    setUp(() {
      apps.apps = [makeApp('weather', 'Weather')];
    });

    testWidgets('disabling a running app calls disableApp', (tester) async {
      apps.seedInstalled('a1', installed('a1', 'weather', isEnabled: true));

      await pumpApps(tester);
      await expandFirstApp(tester);

      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      await tapWidget(tester, find.byType(Switch));
      await pumpSettled(tester);

      expect(apps.disableCalls, ['a1:weather']);
      expect(apps.enableCalls, isEmpty);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    });

    testWidgets('enabling a stopped app calls enableApp', (tester) async {
      apps.seedInstalled('a1', installed('a1', 'weather', isEnabled: false));

      await pumpApps(tester);
      await expandFirstApp(tester);

      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await tapWidget(tester, find.byType(Switch));
      await pumpSettled(tester);

      expect(apps.enableCalls, ['a1:weather']);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    });

    testWidgets('a failed disable rolls the switch back and shows an error',
        (tester) async {
      apps.seedInstalled('a1', installed('a1', 'weather', isEnabled: true));
      apps.failDisable.add('a1:weather');

      await pumpApps(tester);
      await expandFirstApp(tester);
      await tapWidget(tester, find.byType(Switch));
      await pumpSettled(tester);

      expect(apps.disableCalls, ['a1:weather']);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect(find.textContaining('disable failed'), findsOneWidget);
    });

    testWidgets('a failed enable rolls the switch back and shows an error',
        (tester) async {
      apps.seedInstalled('a1', installed('a1', 'weather', isEnabled: false));
      apps.failEnable.add('a1:weather');

      await pumpApps(tester);
      await expandFirstApp(tester);

      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await tapWidget(tester, find.byType(Switch));
      await pumpSettled(tester);

      // The optimistic flip to true is reverted and the service error surfaces.
      expect(apps.enableCalls, ['a1:weather']);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(find.textContaining('enable failed'), findsOneWidget);
    });
  });

  group('AppsTab config and details', () {
    setUp(() {
      apps.seedInstalled('a1', installed('a1', 'weather'));
    });

    testWidgets('config dialog parses typed values and saves them',
        (tester) async {
      apps.apps = [
        makeApp('weather', 'Weather', manifest: {
          'config_schema': [
            {
              'name': 'api_key',
              'type': 'string',
              'label': 'API Key',
              'description': 'Key',
              'required': true,
            },
            {'name': 'retries', 'type': 'integer', 'label': 'Retries', 'default': 3},
            {'name': 'verbose', 'type': 'boolean', 'label': 'Verbose', 'default': false},
          ],
        }),
      ];

      await pumpApps(tester);
      await expandFirstApp(tester);
      await tapWidget(tester, find.byIcon(Icons.settings));
      await pumpSettled(tester);

      expect(find.text('Configure Weather for Alpha'), findsOneWidget);
      await tester.enterText(fieldByLabel('API Key *'), 'secret');
      await tester.enterText(fieldByLabel('Retries'), '5');
      await tapWidget(tester, find.widgetWithText(CheckboxListTile, 'Verbose'));
      await pumpSettled(tester);
      await tapWidget(tester, find.widgetWithText(FilledButton, 'Save'));
      await pumpSettled(tester);

      expect(apps.configCalls, [
        {'api_key': 'secret', 'retries': 5, 'verbose': true},
      ]);
      expect(find.text('Configuration saved'), findsOneWidget);
    });

    testWidgets('an unparseable integer value is rejected inline and not saved',
        (tester) async {
      apps.apps = [
        makeApp('weather', 'Weather', manifest: {
          'config_schema': [
            {'name': 'retries', 'type': 'integer', 'label': 'Retries', 'default': 3},
          ],
        }),
      ];

      await pumpApps(tester);
      await expandFirstApp(tester);
      await tapWidget(tester, find.byIcon(Icons.settings));
      await pumpSettled(tester);

      await tester.enterText(fieldByLabel('Retries'), 'not-a-number');
      await tapWidget(tester, find.widgetWithText(FilledButton, 'Save'));
      await pumpSettled(tester);

      // The merged form validates integer fields inline, so an invalid value
      // blocks the save instead of reaching the service as 0.
      expect(find.text('Enter a whole number'), findsOneWidget);
      expect(apps.configCalls, isEmpty);
    });

    testWidgets('an app with no config schema explains why nothing can be '
        'edited', (tester) async {
      apps.apps = [makeApp('weather', 'Weather')];

      await pumpApps(tester);
      await expandFirstApp(tester);
      await tapWidget(tester, find.byIcon(Icons.settings));
      await pumpSettled(tester);

      // Configure is a real action: it opens a truthful read-only view instead
      // of an error snackbar, and writes nothing.
      expect(find.text('Settings for Weather'), findsOneWidget);
      expect(find.textContaining('no configurable fields'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(apps.configCalls, isEmpty);
    });

    testWidgets('a failed config save surfaces the error', (tester) async {
      apps.throwOnConfig = true;
      apps.apps = [
        makeApp('weather', 'Weather', manifest: {
          'config_schema': [
            {'name': 'key', 'type': 'string', 'label': 'Key'},
          ],
        }),
      ];

      await pumpApps(tester);
      await expandFirstApp(tester);
      await tapWidget(tester, find.byIcon(Icons.settings));
      await pumpSettled(tester);
      await tapWidget(tester, find.widgetWithText(FilledButton, 'Save'));
      await pumpSettled(tester);

      expect(apps.configCalls, [
        {'key': ''},
      ]);
      expect(find.textContaining('config failed'), findsOneWidget);
    });

    testWidgets('details dialog lists manifest parameters and outputs',
        (tester) async {
      apps.apps = [
        makeApp('weather', 'Weather', manifest: {
          'parameters': [
            {
              'name': 'city',
              'type': 'string',
              'required': true,
              'description': 'City name',
            },
          ],
          'outputs': [
            {'name': 'temp', 'type': 'number', 'description': 'Temperature'},
          ],
        }),
      ];

      await pumpApps(tester);
      await expandFirstApp(tester);
      await tapWidget(tester, find.widgetWithText(TextButton, 'Details'));
      await pumpSettled(tester);

      expect(find.text('App ID'), findsOneWidget);
      expect(find.text('Parameters (1)'), findsOneWidget);
      expect(
        find.textContaining('city (string) * — City name'),
        findsOneWidget,
      );
      expect(find.text('Outputs (1)'), findsOneWidget);
      expect(
        find.textContaining('temp (number) — Temperature'),
        findsOneWidget,
      );
    });
  });

  group('AppsTab edge paths', () {
    setUp(() {
      apps.apps = [makeApp('weather', 'Weather')];
    });

    testWidgets('a failed per-agent fetch degrades to not-installed and keeps '
        'rendering', (tester) async {
      // The fake store has the app installed, but the fetch throws. The tab's
      // per-agent catch must fall back to an empty list rather than crash or
      // show the installed controls from stale state.
      apps.seedInstalled('a1', installed('a1', 'weather'));
      apps.failGetAgentApps.add('a1');

      await pumpApps(tester);
      await expandFirstApp(tester);

      // The tab header sections carry their own agent pickers that also
      // render the agent name; scope to the per-app expanded row.
      final tile = find.byType(ExpansionTile).first;
      expect(
        find.descendant(
          of: tile,
          matching: find.textContaining('Alpha (a1)'),
        ),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.download), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('details dialog lists the config_schema fields', (tester) async {
      apps.apps = [
        makeApp('weather', 'Weather', manifest: {
          'config_schema': [
            {
              'name': 'api_key',
              'type': 'string',
              'required': true,
              'description': 'API key',
            },
            {
              'name': 'retries',
              'type': 'integer',
              'description': 'Retry count',
            },
          ],
        }),
      ];

      await pumpApps(tester);
      await expandFirstApp(tester);
      await tapWidget(tester, find.widgetWithText(TextButton, 'Details'));
      await pumpSettled(tester);

      expect(find.text('App ID'), findsOneWidget);
      expect(find.text('Config Schema (2)'), findsOneWidget);
      expect(
        find.textContaining('api_key (string) * — API key'),
        findsOneWidget,
      );
      expect(
        find.textContaining('retries (integer) — Retry count'),
        findsOneWidget,
      );
    });

    testWidgets('config dialog pre-fills from the installed config', (tester) async {
      apps.apps = [
        makeApp('weather', 'Weather', manifest: {
          'config_schema': [
            {
              'name': 'api_key',
              'type': 'string',
              'label': 'API Key',
              'default': 'fallback',
            },
            {
              'name': 'retries',
              'type': 'integer',
              'label': 'Retries',
              'default': 3,
            },
          ],
        }),
      ];
      apps.seedInstalled(
        'a1',
        installed('a1', 'weather', config: jsonEncode({'api_key': 'existing', 'retries': 7})),
      );

      await pumpApps(tester);
      await expandFirstApp(tester);
      await tapWidget(tester, find.byIcon(Icons.settings));
      await pumpSettled(tester);

      expect(
        tester.widget<TextField>(fieldByLabel('API Key')).controller!.text,
        'existing',
      );
      expect(
        tester.widget<TextField>(fieldByLabel('Retries')).controller!.text,
        '7',
      );
    });

    testWidgets('a boolean config field shows its description as a subtitle',
        (tester) async {
      apps.apps = [
        makeApp('weather', 'Weather', manifest: {
          'config_schema': [
            {
              'name': 'verbose',
              'type': 'boolean',
              'label': 'Verbose',
              'description': 'Enable verbose logs',
            },
          ],
        }),
      ];
      apps.seedInstalled('a1', installed('a1', 'weather'));

      await pumpApps(tester);
      await expandFirstApp(tester);
      await tapWidget(tester, find.byIcon(Icons.settings));
      await pumpSettled(tester);

      expect(find.text('Enable verbose logs'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsOneWidget);
    });
  });
}
