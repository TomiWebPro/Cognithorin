/// Regression coverage for UX-REVIEW #29: the dashboard's failed-status
/// "Operation Failed" dialog used a hardcoded `Colors.amber` warning icon that
/// leaked into the semantics tree. The outcome was conveyed by colour alone,
/// ignored dark mode, and left assistive tech with no spoken indication that
/// the action had failed.
///
/// The dialog now:
///   * names itself `Error: Operation Failed` via `AlertDialog.semanticLabel`,
///     so the failure is spoken and is never colour-only;
///   * draws the icon from the ambient `ColorScheme.error` token in both themes;
///   * excludes the decorative icon and the visually duplicated title from the
///     semantics tree, so the single spoken name is not read out twice.
///
/// Hermetic: all HTTP goes through [FakeHttp]; no socket, timer or platform
/// channel is involved. Both [AppTheme] brightnesses are exercised.
library;

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _FakeBackend extends BackendConnectionService {}

Map<String, dynamic> _runtime(String id) => {
      'agent': {
        'agent_id': id,
        'name': 'Alpha',
        'status': 'active',
        'context_window': 8192,
      },
      'notes_count': 0,
      'diary_count': 0,
      'alarms_count': 0,
      'installed_apps_count': 1,
      'enabled_apps_count': 1,
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    apiClient.setToken('test-jwt');
    DataCache.instance.invalidateAll();
    // Settings prefetch routes — empty responses keep them out of the way.
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

  for (final entry in <(String, ThemeData)>[
    ('light', AppTheme.light),
    ('dark', AppTheme.dark),
  ]) {
    final (brightness, theme) = entry;
    testWidgets('failure dialog is themed and announced in $brightness',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[_runtime('a1')]);
      fake.jsonPut('/agents/a1', {'detail': 'cannot pause'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: DashboardScreen(
              apiClient: apiClient,
              backendService: _FakeBackend(),
              onDisconnect: () {},
            ),
          ),
        );
        await pumpSettled(tester);

        // Trigger a failed status change to open the error dialog.
        await tester.tap(find.byTooltip('Change status (Active)'));
        await pumpSettled(tester);
        await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Paused'));
        await pumpSettled(tester);
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Operation Failed'), findsOneWidget);

        final dialog = find.byType(AlertDialog);
        final alert = tester.widget<AlertDialog>(dialog);
        final colors = Theme.of(tester.element(dialog)).colorScheme;

        // 1. The dialog names its outcome, so failure is never colour-only.
        expect(alert.semanticLabel, 'Error: Operation Failed');

        // 2. The icon comes from the theme's error token in both themes — never
        //    the old hardcoded `Colors.amber`.
        final iconFinder = find.descendant(
          of: dialog,
          matching: find.byIcon(Icons.warning_amber_rounded),
        );
        expect(tester.widget<Icon>(iconFinder).color, colors.error);
        expect(tester.widget<Icon>(iconFinder).color, isNot(Colors.amber));

        // 3. The decorative icon and duplicated title stay out of the semantics
        //    tree; the spoken name above is heard exactly once.
        expect(
          find.ancestor(
            of: iconFinder,
            matching: find.byWidgetPredicate(
              (w) => w is ExcludeSemantics && w.excluding,
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.ancestor(
            of: find.text('Operation Failed'),
            matching: find.byType(ExcludeSemantics),
          ),
          findsOneWidget,
        );
      });

      expect(tester.takeException(), isNull);
    });
  }
}
