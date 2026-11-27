/// Regression coverage for the Fleet Runtime dialog's "Compare all periods"
/// control. It used to be an 18x18 `Checkbox` with
/// `materialTapTargetSize: shrinkWrap` and a disconnected sibling `Text` label:
/// an 18dp hit area (far below the 48dp minimum, WCAG 2.5.8) whose accessible
/// node was an unnamed "checkbox" — the exact class the shared
/// `SettingsCheckbox` exists to remove (UX-REVIEW 48dp-target/semantics-label
/// findings). It now uses `SettingsCheckbox`, which keeps the default padded
/// (>= 48dp) target and merges the visible label into the checkbox's own
/// actionable semantics node.
///
/// These are pure widget tests over [FakeHttp]; no sockets or real backend.
library;

import 'package:cognithor_frontend/reuseable_widgets/settings_checkbox.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

List<SemanticsNode> _descendants(SemanticsNode node) {
  final result = <SemanticsNode>[];
  void visit(SemanticsNode current) {
    current.visitChildren((child) {
      result.add(child);
      visit(child);
      return true;
    });
  }

  visit(node);
  return result;
}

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

  Future<void> openFleetDialog(WidgetTester tester) async {
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[_agent('a1', 'Alpha')]);
    fake.jsonGet('/apps/all', <dynamic>[]);
    fake.jsonGet('/agents/runtime', <dynamic>[]);
    fake.jsonGet('/stats/timing/by-agent', {'agents': <String, dynamic>{}});
    fake.jsonGet('/stats/tokens/by-agent', {'agents': <String, dynamic>{}});
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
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
  }

  for (final brightness in <(String, ThemeData)>[
    ('light', AppTheme.light),
    ('dark', AppTheme.dark),
  ]) {
    testWidgets(
      'Compare all periods is a labelled >=48dp checkbox in ${brightness.$1} mode',
      (tester) async {
        await withFakeHttp(fake, () async {
          // Rebuild with the brightness under test by injecting the theme via a
          // builder (the dialog is an overlay route, below MaterialApp).
          fake.jsonGet('/providers', <dynamic>[]);
          fake.jsonGet('/agents', <dynamic>[_agent('a1', 'Alpha')]);
          fake.jsonGet('/apps/all', <dynamic>[]);
          fake.jsonGet('/agents/runtime', <dynamic>[]);
          fake.jsonGet('/stats/timing/by-agent', {'agents': <String, dynamic>{}});
          fake.jsonGet('/stats/tokens/by-agent', {'agents': <String, dynamic>{}});
          await tester.pumpWidget(
            MaterialApp(
              theme: brightness.$2,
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
        });

        // The shared themed control is used, not a hand-rolled 18dp box.
        expect(find.byType(SettingsCheckbox), findsOneWidget);
        final checkbox = tester.widget<Checkbox>(find.byType(Checkbox));
        expect(checkbox.materialTapTargetSize, isNull,
            reason: 'default padded target is >=48dp; shrinkWrap was 18dp');

        // Its semantics node carries the label, the checkbox role and a tap
        // action, and the hit area is at least 48dp in both dimensions.
        final handle = tester.ensureSemantics();
        final root = RendererBinding
            .instance
            .renderViews
            .single
            .owner!
            .semanticsOwner!
            .rootSemanticsNode!;
        final nodes = _descendants(root).where(
            (n) => n.label == 'Compare all periods' ||
                n.label.contains('Compare all periods')).toList();
        expect(nodes, isNotEmpty,
            reason: 'the checkbox must be labelled "Compare all periods"');
        final node = nodes.first;
        // Merged with the checkbox's own node: one actionable control whose
        // name is the visible label (not an unnamed "checkbox").
        final data = node.getSemanticsData();
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        expect(
          data.toString(),
          contains('hasCheckedState'),
          reason: 'the labelled node must also carry the checkbox state',
        );
        expect(node.rect.width, greaterThanOrEqualTo(48));
        expect(node.rect.height, greaterThanOrEqualTo(48));
        handle.dispose();
      },
    );
  }

  testWidgets('tapping the label toggles the checkbox', (tester) async {
    await withFakeHttp(fake, () async {
      await openFleetDialog(tester);
    });

    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    await tester.tap(find.text('Compare all periods'));
    await settle(tester);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
  });
}
