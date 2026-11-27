import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/loading_indicator.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/world/capabilities_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The pane is presentational: it receives typed [AgentAppRecord] and
/// [AppRecord] snapshots supplied by `AppService`, so these tests need no HTTP.
/// They pin the read-only contract, the honest catalog degradation and the
/// independent section states; end-to-end service wiring is covered in
/// `test/widget/agent_world_screen_test.dart`.
void main() {
  Future<void> pumpPane(
    WidgetTester tester, {
    List<AgentAppRecord> installedApps = const <AgentAppRecord>[],
    List<AppRecord> catalogApps = const <AppRecord>[],
    bool installedLoading = false,
    bool catalogLoading = false,
    String? installedError,
    String? catalogError,
    void Function()? onRetryInstalled,
    void Function()? onRetryCatalog,
    Map<String, AppConfigSchema> declaredSchemas = const <String, AppConfigSchema>{},
    Map<String, String> schemaErrors = const <String, String>{},
    Set<String> schemaLoading = const <String>{},
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CapabilitiesPane(
              installedApps: installedApps,
              installedLoading: installedLoading,
              installedError: installedError,
              onRetryInstalled: onRetryInstalled ?? () {},
              catalogApps: catalogApps,
              catalogLoading: catalogLoading,
              catalogError: catalogError,
              onRetryCatalog: onRetryCatalog ?? () {},
              declaredSchemas: declaredSchemas,
              schemaErrors: schemaErrors,
              schemaLoading: schemaLoading,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  AgentAppRecord enabled(String id) => AgentAppRecord(
        agentId: 'a1',
        appId: id,
        isEnabled: true,
        installedAt: '2026-11-25T10:30:45Z',
      );

  AgentAppRecord disabled(String id) => AgentAppRecord(
        agentId: 'a1',
        appId: id,
        isEnabled: false,
      );

  testWidgets('renders installations with catalog hints, read only',
      (tester) async {
    await pumpPane(
      tester,
      installedApps: <AgentAppRecord>[enabled('notes'), disabled('shell')],
      catalogApps: <AppRecord>[
        AppRecord(
          appId: 'notes',
          name: 'Notes',
          version: '1.2.0',
          requiresConfirmation: true,
          timeoutSeconds: 30,
        ),
        AppRecord(appId: 'shell', name: 'Shell', timeoutSeconds: 10),
      ],
    );

    expect(find.text('Installed Capabilities'), findsOneWidget);
    expect(find.text('1 of 2 installed apps enabled'), findsOneWidget);

    // The catalog supplies a human label and the only permission-shaped facts
    // the backend actually exposes.
    expect(find.text('Notes'), findsOneWidget);
    expect(find.text('Shell'), findsOneWidget);
    expect(find.textContaining('Confirmation: required'), findsOneWidget);
    expect(find.textContaining('Confirmation: not required'), findsOneWidget);
    expect(find.textContaining('Timeout: 30s'), findsOneWidget);
    expect(find.textContaining('25 Nov 2026, 10:30:45 UTC'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Installed app Notes.*Enabled.*read only')),
        findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Installed app Shell.*Disabled.*read only')),
        findsOneWidget);

    // Effective permission scopes are named as unavailable rather than faked.
    expect(find.text('Permissions'), findsOneWidget);
    expect(find.textContaining('no backend permission API'), findsOneWidget);
    expect(find.bySemanticsLabel(
        RegExp('Permissions: catalog hints only, effective scopes unavailable')),
        findsOneWidget);

    // No install/enable/disable/configure affordance of any kind.
    expect(find.byType(IconButton), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.text('Enable'), findsNothing);
    expect(find.text('Disable'), findsNothing);
    expect(find.text('Uninstall'), findsNothing);
  });

  testWidgets('shows an honest empty state with the permission limits',
      (tester) async {
    await pumpPane(tester);

    expect(find.text('No installed apps'), findsOneWidget);
    expect(find.text('This agent has no installed capabilities.'), findsOneWidget);
    expect(find.text('Permissions'), findsOneWidget);
    expect(find.byType(ErrorWithRetry), findsNothing);
    expect(find.byType(LoadingIndicator), findsNothing);
  });

  testWidgets('an app missing from the catalog degrades to an explicit notice',
      (tester) async {
    await pumpPane(
      tester,
      installedApps: <AgentAppRecord>[enabled('mystery')],
    );

    // No invented name or permission value: the app id is shown and the
    // missing metadata is stated.
    expect(find.text('mystery'), findsOneWidget);
    expect(find.textContaining('No catalog record — source missing'), findsOneWidget);
    expect(find.textContaining('Confirmation'), findsNothing);
  });

  testWidgets('an unavailable catalog app is reported, not silently dropped',
      (tester) async {
    await pumpPane(
      tester,
      installedApps: <AgentAppRecord>[enabled('legacy')],
      catalogApps: <AppRecord>[
        AppRecord(appId: 'legacy', name: 'Legacy', isAvailable: false),
      ],
    );

    expect(find.text('Legacy'), findsOneWidget);
    expect(find.textContaining('Unavailable in catalog'), findsOneWidget);
    expect(find.textContaining('Timeout: 30s'), findsOneWidget);
  });

  testWidgets('installation and catalog sections load and retry independently',
      (tester) async {
    var installedRetries = 0;
    var catalogRetries = 0;
    await pumpPane(
      tester,
      installedError: 'apps endpoint down',
      installedApps: const <AgentAppRecord>[],
      catalogError: 'catalog endpoint down',
      onRetryInstalled: () => installedRetries++,
      onRetryCatalog: () => catalogRetries++,
    );

    // Both failures are visible; neither hides the permission-limit notice.
    expect(find.byType(ErrorWithRetry), findsNWidgets(2));
    expect(find.textContaining('apps endpoint down'), findsOneWidget);
    expect(find.textContaining('catalog endpoint down'), findsOneWidget);
    expect(find.text('Permissions'), findsOneWidget);

    // The pane is presentational, so both error cards stay up until the owner
    // rebuilds it with fresh snapshots. Tap each one's Retry independently.
    await tester.ensureVisible(find.text('Retry').at(0));
    await tester.tap(find.text('Retry').at(0));
    await tester.pump();
    expect(installedRetries, 1);
    expect(catalogRetries, 0);

    await tester.ensureVisible(find.text('Retry').at(1));
    await tester.tap(find.text('Retry').at(1));
    await tester.pump();
    expect(installedRetries, 1);
    expect(catalogRetries, 1);
  });

  testWidgets('a failing catalog keeps installation rows visible',
      (tester) async {
    await pumpPane(
      tester,
      installedApps: <AgentAppRecord>[enabled('notes')],
      catalogError: 'catalog endpoint down',
    );

    expect(find.text('Notes'), findsNothing); // no catalog label to borrow
    expect(find.text('notes'), findsOneWidget); // backend app id still shown
    expect(find.textContaining('1 of 1 installed apps enabled'), findsOneWidget);
    expect(find.textContaining('Catalog metadata unavailable'), findsOneWidget);
    expect(find.byType(ErrorWithRetry), findsOneWidget);
  });

  testWidgets('projects declared config fields as read-only data', (tester) async {
    await pumpPane(
      tester,
      installedApps: <AgentAppRecord>[enabled('notes'), disabled('shell')],
      catalogApps: <AppRecord>[
        AppRecord(appId: 'notes', name: 'Notes'),
        AppRecord(appId: 'shell', name: 'Shell'),
      ],
      declaredSchemas: <String, AppConfigSchema>{
        'notes': AppConfigSchema(
          appId: 'notes',
          fields: <AppConfigField>[
            AppConfigField(
              name: 'max_rows',
              label: 'Max rows',
              type: 'integer',
              defaultValue: 20,
            ),
            AppConfigField(
              name: 'allow_external',
              label: 'Allow external',
              type: 'boolean',
              required: true,
              enumValues: <String>['yes', 'no'],
            ),
          ],
        ),
        // An app that declares nothing says so explicitly; no fields are
        // invented to make the surface look populated.
        'shell': const AppConfigSchema(appId: 'shell'),
      },
    );

    // Every declared fact is backend data shown verbatim, not a client default.
    expect(find.text('Declared settings:'), findsOneWidget);
    expect(find.textContaining('Max rows (integer · default: 20)'), findsOneWidget);
    expect(
      find.textContaining('Allow external (boolean · required · options: yes, no)'),
      findsOneWidget,
    );
    expect(find.text('No config fields declared by this app.'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
          RegExp('Declared setting Max rows.*default: 20.*read only')),
      findsOneWidget,
    );

    // A read-only projection: nothing can be edited, saved or toggled.
    expect(find.byType(IconButton), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.text('Save'), findsNothing);
  });

  testWidgets('renders stored config values read-only, labelled by schema',
      (tester) async {
    await pumpPane(
      tester,
      installedApps: <AgentAppRecord>[
        AgentAppRecord(
          agentId: 'a1',
          appId: 'notes',
          isEnabled: true,
          // The backend stores config as a JSON string in the installation row.
          config: '{"max_rows":30,"token":"abc123","legacy_flag":true}',
        ),
      ],
      catalogApps: <AppRecord>[AppRecord(appId: 'notes', name: 'Notes')],
      declaredSchemas: <String, AppConfigSchema>{
        'notes': AppConfigSchema(
          appId: 'notes',
          fields: <AppConfigField>[
            AppConfigField(name: 'max_rows', label: 'Max rows', type: 'integer'),
            AppConfigField(name: 'token', label: 'API token', type: 'secret'),
          ],
        ),
      },
    );

    // Real backend values are shown verbatim, paired with the declared label.
    expect(find.textContaining('Stored config:'), findsOneWidget);
    expect(find.text('· Max rows: 30'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Stored setting Max rows: 30, read only')),
      findsOneWidget,
    );

    // The descriptor marks `token` secret: only its set state is exposed, so
    // no plaintext credential is painted even though the backend returned one.
    expect(find.text('· API token: set (value hidden)'), findsOneWidget);
    expect(find.textContaining('abc123'), findsNothing);

    // A config key the descriptor does not declare is still shown honestly by
    // its raw key — no invented label, no silently dropped value.
    expect(find.text('· legacy_flag: true'), findsOneWidget);

    // Read-only projection: no field, toggle or save control of any kind.
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.text('Save'), findsNothing);
  });

  testWidgets('a malformed or non-object stored config is stated, not faked',
      (tester) async {
    await pumpPane(
      tester,
      installedApps: <AgentAppRecord>[
        AgentAppRecord(
            agentId: 'a1', appId: 'broken', config: '{not json'),
        AgentAppRecord(
            agentId: 'a1', appId: 'list', config: '[1,2,3]'),
        AgentAppRecord(agentId: 'a1', appId: 'empty', config: '{}'),
      ],
      catalogApps: <AppRecord>[
        AppRecord(appId: 'broken', name: 'Broken'),
        AppRecord(appId: 'list', name: 'List'),
        AppRecord(appId: 'empty', name: 'Empty'),
      ],
    );

    expect(find.textContaining('Stored config unreadable: malformed JSON.'),
        findsOneWidget);
    expect(find.textContaining('Stored config unreadable: not a JSON object.'),
        findsOneWidget);
    expect(find.text('Stored config: no values saved.'), findsOneWidget);
    // No value is synthesised for an unreadable payload.
    expect(find.textContaining('Stored config:'), findsNWidgets(1));
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('an installation without stored config adds no config surface',
      (tester) async {
    await pumpPane(
      tester,
      installedApps: <AgentAppRecord>[enabled('notes')],
      catalogApps: <AppRecord>[AppRecord(appId: 'notes', name: 'Notes')],
    );

    expect(find.textContaining('Stored config'), findsNothing);
    expect(find.bySemanticsLabel('Stored configuration, read only'),
        findsNothing);
  });

  test('StoredConfigView parses absent, malformed and object payloads', () {
    expect(StoredConfigView.parse(null).present, isFalse);
    expect(StoredConfigView.parse('  ').present, isFalse);
    expect(StoredConfigView.parse('{oops').error, 'malformed JSON');
    expect(StoredConfigView.parse('"text"').error, 'not a JSON object');
    final view = StoredConfigView.parse('{"b":2,"a":1}');
    expect(view.error, isNull);
    expect(view.entries.map((e) => e.key).toList(), <String>['a', 'b']);
    expect(view.entries.first.value, 1);
  });

  testWidgets('a failed or in-flight schema read is stated, never fabricated',
      (tester) async {
    await pumpPane(
      tester,
      installedApps: <AgentAppRecord>[enabled('a'), enabled('b')],
      catalogApps: <AppRecord>[
        AppRecord(appId: 'a', name: 'A'),
        AppRecord(appId: 'b', name: 'B'),
      ],
      schemaErrors: <String, String>{'a': 'config-schema down'},
      schemaLoading: <String>{'b'},
    );

    expect(find.textContaining('Declared settings unavailable: config-schema down'),
        findsOneWidget);
    expect(find.text('Loading declared settings…'), findsOneWidget);
    expect(find.text('No config fields declared by this app.'), findsNothing);
    // The failure does not add a second retry for a read owned by the screen.
    expect(find.byType(ErrorWithRetry), findsNothing);
  });

  testWidgets('both sections announce their own loading state', (tester) async {
    await pumpPane(tester, installedLoading: true, catalogLoading: true);

    expect(find.byType(LoadingIndicator), findsNWidgets(2));
    expect(find.bySemanticsLabel(RegExp('Loading installed apps')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Loading app catalog')), findsOneWidget);
    expect(find.text('No installed apps'), findsNothing);
  });
}
