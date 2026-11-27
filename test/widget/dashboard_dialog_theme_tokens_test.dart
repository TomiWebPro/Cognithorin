/// Regression coverage for the dashboard dialog theme-token adoption
/// (UX-REVIEW #30/#80/#213, part of global #74): the agent-detail dialog's
/// "label — value" rows and the context dialog's long-form body / metadata line
/// used to hand-roll raw `TextStyle(fontSize: 11/13)` literals. They now go
/// through the dept's shared themed widgets so type follows the app text theme
/// and the OS text-size setting, values cannot overflow at narrow widths, and
/// screen readers hear one coherent "label: value" phrase.
library;

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/app_selectable_text.dart';
import 'package:cognithor_frontend/reuseable_widgets/detail_row.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class FakeBackend extends BackendConnectionService {}

Map<String, dynamic> _runtime() => <String, dynamic>{
      'agent': <String, dynamic>{
        'agent_id': 'a1',
        'name': 'Alpha',
        'status': 'active',
        'context_window': 16384,
        'max_past_actions': 27,
      },
      'notes_count': 11,
      'diary_count': 12,
      'alarms_count': 13,
      'installed_apps_count': 14,
      'enabled_apps_count': 9,
      'open_tabs': <dynamic>[],
    };

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    apiClient.setToken('test-jwt');
    DataCache.instance.invalidateAll();
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Future<void> startDashboard(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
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

  testWidgets('agent detail rows use the themed DetailRow with one spoken '
      'label/value phrase and no raw 13px literal', (tester) async {
    fake.jsonGet('/agents/runtime', <dynamic>[_runtime()]);
    await startDashboard(tester);

    await tester.tap(find.text('Alpha'));
    await pumpSettled(tester);

    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);

    // Every detail row goes through the shared widget, keeping the same
    // visible label/value strings the existing detail test asserts on.
    final rows = find.descendant(
      of: dialog,
      matching: find.byType(DetailRow),
    );
    expect(rows, findsNWidgets(10));

    final idRow = rows.evaluate().first.widget as DetailRow;
    expect(idRow.label, 'ID');
    expect(idRow.value, 'a1');

    // The row's Text takes its size from the theme bodyMedium token, not a
    // hardcoded 13px. Under AppTheme.light bodyMedium is 14px.
    final bodyMediumSize = AppTheme.light.textTheme.bodyMedium!.fontSize;
    expect(bodyMediumSize, 14);
    final rowText = find.descendant(
      of: rows.first,
      matching: find.text('a1'),
    );
    expect(rowText, findsOneWidget);
    expect(tester.widget<Text>(rowText).style?.fontSize, bodyMediumSize);

    // Screen readers get one coherent phrase instead of two disconnected
    // Text nodes.
    final spoken = find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == 'ID: a1',
    );
    expect(spoken, findsOneWidget);
  });

  testWidgets('context body is a themed AppSelectableText and the "Last '
      'updated" metadata uses bodySmall', (tester) async {
    fake.jsonGet('/agents/runtime', <dynamic>[_runtime()]);
    fake.jsonGet('/agents/a1/context', <String, dynamic>{
      'context': 'The rebuilt context body',
      'last_updated': '2026-11-19T10:30:45.123456+00:00',
    });

    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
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
    });

    // The body stays selectable/copyable but is now themed, not raw 13px.
    final body = find.byType(AppSelectableText);
    expect(body, findsOneWidget);
    final bodyWidget = tester.widget<AppSelectableText>(body);
    expect(bodyWidget.text, 'The rebuilt context body');
    expect(bodyWidget.role, AppSelectableTextRole.bodyMedium);
    final bodySelectable = find.descendant(
      of: body,
      matching: find.byType(SelectableText),
    );
    expect(
      tester.widget<SelectableText>(bodySelectable).style?.fontSize,
      AppTheme.light.textTheme.bodyMedium!.fontSize,
    );
    expect(
      tester.widget<SelectableText>(bodySelectable).style?.color,
      AppTheme.light.colorScheme.onSurface,
    );

    // The zone-safe "Last updated" line uses the bodySmall token.
    final updated = find.textContaining('Last updated:');
    expect(updated, findsOneWidget);
    expect(
      tester.widget<Text>(updated).style?.fontSize,
      AppTheme.light.textTheme.bodySmall!.fontSize,
    );
    expect(
      tester.widget<Text>(updated).style?.color,
      AppTheme.light.colorScheme.onSurfaceVariant,
    );
  });
}
