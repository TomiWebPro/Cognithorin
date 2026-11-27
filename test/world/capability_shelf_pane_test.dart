import 'package:cognithor_frontend/reuseable_widgets/empty_state.dart';
import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/reuseable_widgets/loading_indicator.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/world/capability_shelf_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The shelf is presentational: both snapshots are supplied by `AppService`
/// (`GET /apps/all` and `GET /agents/{id}/apps`) and the screen already owns
/// their retry, so these tests need no HTTP. They pin the descriptor-driven
/// state matrix, the read-only contract and the honest degradation; end-to-end
/// wiring is covered in `test/widget/agent_world_screen_test.dart`.
void main() {
  Future<void> pumpPane(
    WidgetTester tester, {
    List<AppRecord> catalogApps = const <AppRecord>[],
    List<AgentAppRecord> installedApps = const <AgentAppRecord>[],
    bool catalogLoading = false,
    bool installedLoading = false,
    String? catalogError,
    String? installedError,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CapabilityShelfPane(
              catalogApps: catalogApps,
              catalogLoading: catalogLoading,
              catalogError: catalogError,
              installedApps: installedApps,
              installedLoading: installedLoading,
              installedError: installedError,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  AppRecord catalog(
    String id, {
    String name = '',
    bool available = true,
    String version = '2.0.0',
  }) =>
      AppRecord(
        appId: id,
        name: name,
        isAvailable: available,
        version: version,
      );

  AgentAppRecord installed(String id, {bool enabled = true}) => AgentAppRecord(
        agentId: 'a1',
        appId: id,
        isEnabled: enabled,
      );

  group('state resolution is descriptor-driven', () {
    test('maps every backend fact combination without app-specific ids', () {
      // Arbitrary ids prove no switchboard: the same facts always resolve the
      // same way regardless of which capability they belong to.
      expect(
        CapabilityShelfPane.stateFor(
          installed: true,
          enabled: true,
          catalogAvailable: true,
        ),
        CapabilityShelfState.enabled,
      );
      expect(
        CapabilityShelfPane.stateFor(
          installed: true,
          enabled: false,
          catalogAvailable: true,
        ),
        CapabilityShelfState.disabled,
      );
      expect(
        CapabilityShelfPane.stateFor(
          installed: true,
          enabled: false,
          catalogAvailable: false,
        ),
        CapabilityShelfState.disabled,
      );
      expect(
        CapabilityShelfPane.stateFor(
          installed: false,
          enabled: false,
          catalogAvailable: true,
        ),
        CapabilityShelfState.available,
      );
      expect(
        CapabilityShelfPane.stateFor(
          installed: false,
          enabled: true,
          catalogAvailable: false,
        ),
        CapabilityShelfState.unavailable,
      );
    });

    test('composes a stable, complete shelf with source-missing rows', () {
      final entries = CapabilityShelfPane.buildEntries(
        catalogApps: <AppRecord>[
          catalog('zulu', name: 'Zulu'),
          catalog('alpha', name: 'Alpha', available: false),
          catalog('mike', name: 'Mike'),
        ],
        installedApps: <AgentAppRecord>[
          installed('mike', enabled: false),
          installed('ghost'),
        ],
      );

      // Stable ordering by app id, and no capability silently dropped.
      expect(entries.map((e) => e.appId),
          <String>['alpha', 'ghost', 'mike', 'zulu']);
      expect(entries.map((e) => e.state), <CapabilityShelfState>[
        CapabilityShelfState.unavailable,
        CapabilityShelfState.sourceMissing,
        CapabilityShelfState.disabled,
        CapabilityShelfState.available,
      ]);
      expect(entries.first.label, 'Alpha');
      expect(entries[1].label, 'ghost'); // id used when catalog row is gone
    });
  });

  testWidgets('renders every present/absent state read only', (tester) async {
    await pumpPane(
      tester,
      catalogApps: <AppRecord>[
        catalog('notes_cap', name: 'Notes Capability', version: '1.2.0'),
        catalog('shell_cap', name: 'Shell Capability'),
        catalog('mail_cap', name: 'Mail Capability'),
        catalog('legacy_cap', name: 'Legacy Capability', available: false),
      ],
      installedApps: <AgentAppRecord>[
        installed('notes_cap'),
        installed('shell_cap', enabled: false),
        installed('ghost_cap'),
      ],
    );

    expect(find.text('Capability Shelf'), findsOneWidget);
    expect(find.text('Notes Capability'), findsOneWidget);
    expect(find.text('Shell Capability'), findsOneWidget);
    expect(find.text('Mail Capability'), findsOneWidget);
    expect(find.text('Legacy Capability'), findsOneWidget);
    expect(find.text('ghost_cap'), findsOneWidget);

    // Counts are derived from the composed backend rows, not invented.
    expect(find.text('Enabled apps: 1'), findsOneWidget);
    expect(find.text('Disabled apps: 1'), findsOneWidget);
    expect(find.text('Available apps: 1'), findsOneWidget);
    expect(find.text('Unavailable apps: 1'), findsOneWidget);
    expect(find.text('Source missing: 1'), findsOneWidget);

    expect(
      find.bySemanticsLabel(RegExp('Capability Notes Capability.*Enabled.*read only')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('Capability Shell Capability.*Disabled.*read only')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('Capability Mail Capability.*Available.*read only')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
          RegExp('Capability Legacy Capability.*Unavailable.*read only')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('Capability ghost_cap.*Source missing.*read only')),
      findsOneWidget,
    );

    // Descriptor states and revisions are named, not faked.
    expect(find.text('Shelf limits'), findsOneWidget);
    expect(find.textContaining('needs configuration, updating, quarantined'),
        findsOneWidget);
    expect(find.textContaining('no backend capability API'), findsOneWidget);
    expect(find.textContaining('no event stream'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
          RegExp('Capability shelf limits: lifecycle states and revisions unavailable')),
      findsOneWidget,
    );

    // No install/enable/disable/configure affordance of any kind.
    expect(find.byType(IconButton), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.text('Install'), findsNothing);
    expect(find.text('Enable'), findsNothing);
    expect(find.text('Disable'), findsNothing);
    expect(find.text('Uninstall'), findsNothing);
  });

  testWidgets('shows an honest empty state', (tester) async {
    await pumpPane(tester);

    expect(find.text('No capabilities'), findsOneWidget);
    expect(find.text('The backend catalog has no app entries.'), findsOneWidget);
    expect(find.byType(EmptyState), findsOneWidget);
    expect(find.byType(ErrorWithRetry), findsNothing);
    expect(find.byType(LoadingIndicator), findsNothing);
  });

  testWidgets('a loading or failed snapshot is stated without duplicate retry',
      (tester) async {
    await pumpPane(
      tester,
      catalogApps: <AppRecord>[catalog('notes_cap', name: 'Notes Capability')],
      catalogError: 'catalog endpoint down',
    );

    // The installed-capabilities pane owns the single retry for this call; the
    // shelf neither hides the failure nor renders a second Retry button.
    expect(
      find.textContaining('the Installed Capabilities pane shows the snapshot status'),
      findsOneWidget,
    );
    expect(find.text('Notes Capability'), findsNothing);
    expect(find.byType(ErrorWithRetry), findsNothing);
    expect(find.byType(LoadingIndicator), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp('Capability shelf unavailable')),
      findsOneWidget,
    );

    await pumpPane(tester, installedLoading: true);
    expect(find.bySemanticsLabel(RegExp('Capability shelf unavailable')),
        findsOneWidget);
  });
}
