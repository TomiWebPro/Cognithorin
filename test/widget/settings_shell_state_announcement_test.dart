import 'dart:async';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// The shell only reads connection state from the backend; no socket, timer,
/// storage or preference is touched by these pure widget tests.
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

/// UX-REVIEW #469: the Settings shell's "Loading settings…" shimmer live region
/// simply unmounts when the three GETs resolve. Screen-reader users are told
/// nothing about the outcome (or that loading finished at all). The shared
/// [StateAnnouncer] primitive is the authored fix: a dedicated, layout-inert
/// live-region sibling whose message changes with the resolved state while the
/// tab content's own controls stay fully operable.
void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late _FakeBackend backend;

  const paths = <String>['/providers', '/agents', '/apps/all'];

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    backend = _FakeBackend();
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  /// Gates all three list fetches so the shell stays in its loading state until
  /// the test explicitly releases them.
  Map<String, Completer<void>> gateLoads({int statusCode = 200}) {
    final gates = <String, Completer<void>>{};
    for (final path in paths) {
      final gate = Completer<void>();
      gates[path] = gate;
      fake.handle('GET', path, (_) async {
        await gate.future;
        return FakeHttp.json(statusCode, <dynamic>[]);
      });
    }
    return gates;
  }

  Future<void> pumpSettings(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            apiClient: apiClient,
            backendService: backend,
            onDisconnect: () {},
          ),
        ),
      );
    });
    await tester.pump();
  }

  Future<void> release(WidgetTester tester, Map<String, Completer<void>> gates) async {
    for (final gate in gates.values) {
      if (!gate.isCompleted) gate.complete();
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
  }

  /// The StateAnnouncer's dedicated 1x1 live-region node, identified by its
  /// flags so a plain Text with the same copy cannot satisfy the assertion.
  Finder announcement(String label) => find.byWidgetPredicate(
        (w) => w is Semantics &&
            w.properties.liveRegion == true &&
            w.properties.label == label,
      );

  testWidgets('announces that Settings finished loading when the shimmer resolves',
      (tester) async {
    final gates = gateLoads();
    await pumpSettings(tester);

    expect(announcement('Loading settings…'), findsOneWidget,
        reason: 'shimmer is showing while the three lists load');
    expect(announcement('Settings loaded'), findsNothing,
        reason: 'must not claim loaded while still loading');

    await release(tester, gates);

    expect(find.byType(TabBarView), findsOneWidget,
        reason: 'resolved content replaced the shimmer');
    expect(announcement('Settings loaded'), findsOneWidget,
        reason: 'the loading->content swap must be announced to assistive tech');

    // StateAnnouncer adds a sibling live region; it must NOT strip the tab
    // content's own semantics by excluding the whole child subtree.
    expect(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.excludeSemantics == true && w.child is TabBarView,
      ),
      findsNothing,
      reason: 'resolved tab controls must stay operable',
    );
  });

  testWidgets('announces a failure when loading fails with empty lists',
      (tester) async {
    final gates = gateLoads(statusCode: 500);
    await pumpSettings(tester);
    await release(tester, gates);

    expect(announcement('Failed to load settings'), findsOneWidget,
        reason: 'a failed load must be announced, not silently shown as an error card');
  });
}
