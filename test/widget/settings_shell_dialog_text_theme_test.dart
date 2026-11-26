/// Regression coverage for theme-token adoption in the remaining Settings
/// shell dialogs (the Add Agent dialog and the Fleet Runtime overview).
///
/// These dialogs used to paint captions with a raw `Colors.grey` and pin every
/// line with a hardcoded `fontSize: 11/12/13/14` literal. Grey fails contrast on
/// dark surfaces, the literals ignore the OS text-scaling setting, and none
/// came from the app's single `TextTheme` token scale — exactly the class the
/// agent-data dialogs were migrated away from in
/// `settings_shell_agent_dialog_theme_test.dart` (UX-REVIEW theme-token
/// adoption / global #24/#74). Every converted line now resolves its size from
/// `Theme.of(ctx).textTheme` and its muted/error colour from the ambient
/// `ColorScheme`, so the same code reads correctly in light and dark and scales
/// with the OS text setting.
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

  Future<void> registerRoutes({List<dynamic> agents = const <dynamic>[]}) async {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', agents);
    fake.jsonGet('/apps/all', <dynamic>[]);
    fake.jsonGet('/agents/runtime', <dynamic>[]);
    fake.jsonGet('/stats/timing/by-agent', {'agents': <String, dynamic>{}});
    fake.jsonGet('/stats/tokens/by-agent', {'agents': <String, dynamic>{}});
  }

  Future<void> pumpSettings(WidgetTester tester, ThemeData theme) async {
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
  }

  /// Asserts a caption resolves its colour from the ambient scheme (never a
  /// hardcoded grey) and its size from the bodySmall token.
  void expectThemedCaption(
    WidgetTester tester,
    String text,
    ThemeData theme,
  ) {
    final style = tester.widget<Text>(find.text(text)).style!;
    expect(style.color, theme.colorScheme.onSurfaceVariant,
        reason: 'muted colour must come from the ambient scheme');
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

    testWidgets('Add Agent dialog text is themed in $brightness mode',
        (tester) async {
      await withFakeHttp(fake, () async {
        await registerRoutes();
        await pumpSettings(tester, theme);
        await tester.tap(find.text('Add Agent'));
        await settle(tester);
      });

      // The no-models caption used to be `fontSize: 11, color: Colors.grey`.
      expectThemedCaption(
        tester,
        'No models available yet — add a provider to link models at creation.',
        theme,
      );
      // The switch labels used to pin `fontSize: 13` instead of a token.
      for (final label in <String>[
        'Agent can change past actions',
        'Time tab',
      ]) {
        final style = tester.widget<Text>(find.text(label)).style!;
        expect(style.fontSize, AppTypography.textTheme.bodyMedium!.fontSize);
      }
    });

    testWidgets('Fleet Runtime overview captions are themed in $brightness mode',
        (tester) async {
      await withFakeHttp(fake, () async {
        await registerRoutes(agents: <dynamic>[_agent('a1', 'Alpha')]);
        await pumpSettings(tester, theme);
        await tester.tap(find.text('Fleet Runtime Overview'));
        await settle(tester);
      });

      // The "Stats window" caption used to pin a raw `fontSize: 11` literal.
      final caption = tester.widget<Text>(find.text('Stats window')).style!;
      expect(caption.fontSize, AppTypography.textTheme.bodySmall!.fontSize);
      expect(caption.fontSize, isNot(11),
          reason: 'must come from the token scale, not the old literal');

      // "Compare all periods" is now the label of a shared SettingsCheckbox
      // (48dp target + merged semantics, see
      // settings_shell_compare_checkbox_a11y_test.dart). Its label comes from
      // the same token scale at the larger bodyLarge role, never a raw size.
      final checkboxLabel =
          tester.widget<Text>(find.text('Compare all periods')).style!;
      expect(checkboxLabel.fontSize, AppTypography.textTheme.bodyLarge!.fontSize);
      expect(checkboxLabel.fontSize, isNot(12),
          reason: 'must come from the token scale, not the old literal');
    });
  }
}
