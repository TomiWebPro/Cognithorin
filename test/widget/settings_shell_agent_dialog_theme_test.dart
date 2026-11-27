/// Regression coverage for theme-token adoption in the Settings shell's two
/// agent-data dialogs (`_viewContext` / `_viewRuntime`).
///
/// Both dialogs used to paint their metadata lines with raw `Colors.grey` and
/// pin every line with a hardcoded `fontSize: 10/11/12/13` literal. Grey fails
/// contrast on dark surfaces, the literals ignore the OS text-scaling setting,
/// and neither came from the app's single `TextTheme` token scale
/// (UX-REVIEW theme-token adoption / global #24/#74). Every text in these two
/// dialogs now resolves from `Theme.of(ctx).textTheme` and every muted line
/// from `colorScheme.onSurfaceVariant`, so the same code reads correctly in
/// light and dark and scales with the OS text setting.
///
/// These are pure widget tests over [FakeHttp]; no sockets or real backend.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/theme/theme.dart';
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

Map<String, dynamic> _agent(String id, String name) => {
      'id': 1,
      'agent_id': id,
      'name': name,
      'status': 'active',
      'context_window': 4096,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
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

  Future<void> registerRoutes() async {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[_agent('a1', 'Alpha')]);
    fake.jsonGet('/apps/all', <dynamic>[]);
    final runtime = {
      'agent': _agent('a1', 'Alpha'),
      'notes': <dynamic>[],
      'recent_actions': <dynamic>[],
      'open_tabs': <dynamic>[],
      'context_window': 4096,
    };
    fake.jsonGet('/agents/runtime', <dynamic>[runtime]);
    fake.jsonGet('/agents/a1/runtime', runtime);
    fake.jsonGet('/agents/a1/context', {
      'context': 'Agent context body',
      'last_updated': '2026-11-26T10:00:00Z',
    });
    fake.jsonGet('/agents/a1/alarms', {'alarms': <dynamic>[]});
    fake.jsonGet('/stats/timing/by-agent', {'agents': <String, dynamic>{}});
    fake.jsonGet('/stats/tokens/by-agent', {'agents': <String, dynamic>{}});
  }

  /// Opens the Settings shell, opens the Fleet Runtime overview, taps an
  /// agent tile (which opens its Runtime dialog), and — for the Context case —
  /// follows that dialog's AgentSectionNav chip to the Context dialog.
  Future<void> openAgentDialog(
    WidgetTester tester,
    ThemeData theme,
    String section,
  ) async {
    await registerRoutes();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: SettingsScreen(
          apiClient: apiClient,
          backendService: _FakeBackend(),
          onDisconnect: () {},
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('Agents'));
    await settle(tester);
    await tester.tap(find.text('Fleet Runtime Overview'));
    await settle(tester);
    // The Agents tab also has an "Alpha" expansion tile behind the dialog;
    // the fleet dialog's tile is the last one built (topmost route).
    await tester.tap(find.widgetWithText(ListTile, 'Alpha').last);
    await settle(tester);
    await settle(tester);
    if (section == 'Context') {
      // The Runtime dialog's detail rows can push this chip off the visible
      // portion of the dialog at some text scales; a bare tap then hits the
      // sticky section-nav bar instead. Scroll it into view first so the test
      // is robust to row-height changes rather than pinned to a coordinate.
      final chip = find.widgetWithText(FilterChip, 'Context');
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await settle(tester);
      await settle(tester);
    }
  }

  /// Asserts that a caption/metadata [Text] resolves its colour from the
  /// ambient scheme (never a hardcoded grey) and its size from bodySmall.
  void expectThemedCaption(
    WidgetTester tester,
    String text,
    ThemeData theme,
  ) {
    final style = tester.widget<Text>(find.text(text)).style!;
    expect(style.color, theme.colorScheme.onSurfaceVariant,
        reason: 'metadata colour must come from the ambient scheme');
    expect(style.color, isNot(Colors.grey),
        reason: 'grey fails contrast on dark surfaces');
    expect(style.fontSize, AppTypography.textTheme.bodySmall!.fontSize);
  }

  for (final entry in <(String, ThemeData)>[
    ('light', AppTheme.light),
    ('dark', AppTheme.dark),
  ]) {
    final brightness = entry.$1;
    final theme = entry.$2;

    testWidgets('context dialog metadata is themed in $brightness mode',
        (tester) async {
      await withFakeHttp(fake, () async {
        await openAgentDialog(tester, theme, 'Context');
      });
      expect(find.text('Context — Alpha'), findsOneWidget);
      // "Last updated" is humanised through the shared AppTimeFormat token,
      // so the backend's raw ISO string is never shown verbatim. The dedicated
      // settings_shell_context_time_test.dart covers the zone-preservation and
      // raw-string-absence assertions; this test only checks the theme tokens.
      expectThemedCaption(tester, 'Last updated: 26 Nov 2026, 10:00:00 UTC', theme);
      expectThemedCaption(tester, 'Go to agent data', theme);

      // Running body text uses the bodyMedium token, not a raw 13px literal.
      final body = tester.widget<Text>(find.text('Agent context body')).style!;
      expect(body.fontSize, AppTypography.textTheme.bodyMedium!.fontSize);
    });

    testWidgets('runtime dialog metadata is themed in $brightness mode',
        (tester) async {
      await withFakeHttp(fake, () async {
        await openAgentDialog(tester, theme, 'Runtime');
      });
      expect(find.text('Runtime — Alpha'), findsOneWidget);
      // All four empty lists render the themed "None" caption.
      expect(find.text('None'), findsNWidgets(4));
      for (final element in find.text('None').evaluate()) {
        final none = element.widget as Text;
        expect(none.style!.color, theme.colorScheme.onSurfaceVariant);
        expect(none.style!.color, isNot(Colors.grey));
        expect(none.style!.fontSize, AppTypography.textTheme.bodySmall!.fontSize);
      }
      expectThemedCaption(tester, 'Go to agent data', theme);

      // The six runtime detail rows were the last raw `fontSize: 12` literals
      // anywhere in the shell. They now inherit the bodySmall token (the same
      // 12sp, so layout is unchanged) and speak one coherent "$label: $value"
      // phrase instead of two disconnected Text nodes. The combined semantics
      // label is the regression guard: pre-fix there was no such node. The size
      // assertions lock both rows to the bodySmall token under either theme.
      final rowLabel = tester.widget<Text>(find.text('Context Window'));
      expect(rowLabel.style!.fontSize,
          AppTypography.textTheme.bodySmall!.fontSize);
      expect(rowLabel.style!.fontWeight, FontWeight.w600);
      final rowValue = tester.widget<Text>(find.text('4096'));
      expect(rowValue.style!.fontSize,
          AppTypography.textTheme.bodySmall!.fontSize);
      expect(find.bySemanticsLabel('Context Window: 4096'), findsOneWidget);
    });
  }

  testWidgets('caption colour tracks the active brightness', (tester) async {
    Color captionColor(ThemeData theme) {
      expect(theme.colorScheme.onSurfaceVariant, isNot(Colors.grey));
      return theme.colorScheme.onSurfaceVariant;
    }

    // The light and dark schemes resolve different caption colours — proving
    // the dialogs follow the theme rather than a fixed literal.
    expect(captionColor(AppTheme.light), isNot(captionColor(AppTheme.dark)));
  });
}
