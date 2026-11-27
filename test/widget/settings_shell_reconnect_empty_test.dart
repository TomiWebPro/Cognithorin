import 'dart:async';

import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// A backend whose connection state a test can flip at will. Driving
/// `SettingsScreen._onBackendChanged` through a real [BackendConnectionService]
/// notification needs no socket, timer or platform channel.
class _ReconnectBackend extends BackendConnectionService {
  bool _connected = false;

  @override
  bool get isConnected => _connected;

  @override
  BackendInfo? get backendInfo => null;

  @override
  void startMonitoring() {}

  @override
  void stopMonitoring() {}

  void reconnect() {
    _connected = true;
    notifyListeners();
  }
}

/// UX-REVIEW #430: `_loadAll()` used list emptiness as a proxy for "already
/// loaded". A fresh, legitimately empty setup therefore went down the full
/// reload branch on every backend reconnect, swapping all ten tabs for the
/// shimmer (destroying scroll positions, open dialogs and in-flight work) even
/// though there was nothing to load. These tests lock the corrected contract:
/// an empty-but-loaded shell refreshes quietly, while a failed empty load still
/// retries visibly.
void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late _ReconnectBackend backend;

  const paths = <String>['/providers', '/agents', '/apps/all'];

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    backend = _ReconnectBackend();
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  void respondEmpty({int statusCode = 200}) {
    for (final path in paths) {
      fake.jsonGet(path, <dynamic>[], statusCode: statusCode);
    }
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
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
    await settle(tester);
  }

  /// Gate the three list GETs so a full reload would leave the shimmer on
  /// screen, while a background refresh leaves the resolved tab body mounted.
  List<Completer<http.StreamedResponse>> gateRefreshes() {
    final gates = List.generate(
      paths.length,
      (_) => Completer<http.StreamedResponse>(),
    );
    for (var i = 0; i < paths.length; i++) {
      fake.handle('GET', paths[i], (_) => gates[i].future);
    }
    return gates;
  }

  testWidgets('reconnect on an empty-but-loaded setup keeps the tabs mounted',
      (tester) async {
    respondEmpty();
    await pumpSettings(tester);
    expect(find.byType(TabBarView), findsOneWidget,
        reason: 'an empty first load still resolves into the tab body');
    expect(find.byType(SettingsShimmer), findsNothing);

    final gates = gateRefreshes();
    await withFakeHttp(fake, () async {
      backend.reconnect();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    });

    expect(find.byType(SettingsShimmer), findsNothing,
        reason: 'a legitimate empty result is a loaded state; reconnect must '
            'not flash the whole shell back into the shimmer (#430)');
    expect(find.byType(TabBarView), findsOneWidget,
        reason: 'the resolved tab body stays mounted across the refresh');
    for (final path in paths) {
      expect(fake.callCount('GET', path), 2,
          reason: 'the reconnect still issued a fresh GET for $path');
    }

    for (final gate in gates) {
      if (!gate.isCompleted) gate.complete(FakeHttp.json(200, <dynamic>[]));
    }
    await withFakeHttp(fake, () => settle(tester));
    expect(find.byType(SettingsShimmer), findsNothing);
    expect(find.byType(TabBarView), findsOneWidget);
  });

  testWidgets('a failed empty load still retries visibly on reconnect',
      (tester) async {
    respondEmpty(statusCode: 500);
    await pumpSettings(tester);
    expect(find.byType(SettingsShimmer), findsNothing,
        reason: 'the full load error resolved');
    expect(find.byType(TabBarView), findsNothing,
        reason: 'a failed empty load shows the retry view, not content');

    final gates = gateRefreshes();
    await withFakeHttp(fake, () async {
      backend.reconnect();
      await tester.pump();
    });

    expect(find.byType(SettingsShimmer), findsOneWidget,
        reason: 'retrying a failed empty load must show progress again');
    for (final gate in gates) {
      if (!gate.isCompleted) gate.complete(FakeHttp.json(200, <dynamic>[]));
    }
    await withFakeHttp(fake, () => settle(tester));
    expect(find.byType(TabBarView), findsOneWidget,
        reason: 'a successful retry resolves back into the tab body');
  });
}
