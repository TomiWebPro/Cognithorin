/// Regression coverage for the Fleet Runtime dialog's "Stats window" selector.
///
/// The caption used to be a standalone `Text` next to a bare
/// `DropdownButton<String>`. The dropdown's only accessible name was the
/// selected value ("24h") — a screen-reader user focusing the control heard
/// "24h, button" with no indication of *what* it selects — while the caption
/// was a separate, non-actionable semantics node (WCAG 4.1.2 name/role/value).
/// The selector now merges the caption into the dropdown's own actionable
/// semantics node, so it is announced as "Stats window, 24h, button", and the
/// caption shrinks instead of letting the row overflow at narrow widths.
///
/// Pure widget tests over [FakeHttp]; no sockets or real backend.
library;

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

  testWidgets('the Stats window dropdown carries a spoken control name',
      (tester) async {
    await withFakeHttp(fake, () async {
      await openFleetDialog(tester);

      final handle = tester.ensureSemantics();
      final root = RendererBinding.instance.renderViews.single.owner!
          .semanticsOwner!.rootSemanticsNode!;
      final nodes = _descendants(root);

      // The dropdown must be an actionable node whose label names the
      // control ("Stats window"), not a bare "24h, button" with a detached
      // static caption. On the pre-fix code the only node containing
      // "Stats window" was a non-actionable Text and the actionable dropdown
      // node was labelled just "24h", so this assertion fails.
      final namedControls = nodes.where((n) {
        final data = n.getSemanticsData();
        return n.label.contains('Stats window') &&
            data.hasAction(SemanticsAction.tap);
      }).toList();
      expect(namedControls, isNotEmpty,
          reason:
              'the selector must announce its name ("Stats window") on the '
              'actionable dropdown node, not as a detached caption');

      // The visible caption is still present for sighted users.
      expect(find.text('Stats window'), findsOneWidget);
      handle.dispose();
    });
  });
}
