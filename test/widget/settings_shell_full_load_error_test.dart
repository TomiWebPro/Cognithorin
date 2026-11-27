/// Regression coverage for UX-REVIEW #332: the Settings shell's full-screen
/// retry view (shown when all three list loads fail) rendered the caught
/// exception verbatim — `TimeoutException after ...`, `SocketException: ...`,
/// a raw Dart `TypeError` — while every other shell error surface already
/// routed through the shared friendly-error helper. Those strings leak
/// implementation detail, read like a crash and are announced badly by screen
/// readers. The shell now humanises the message while preserving a backend
/// `ApiException`'s own status/detail.
///
/// Pure widget tests over [FakeHttp]; no sockets or backend.
library;

import 'dart:async';

import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/settings_screen.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

class _OfflineBackend extends BackendConnectionService {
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

  /// Point all three shell list loads at a handler that throws [error].
  void failAllLoads(Object Function() error) {
    for (final path in <String>['/providers', '/agents', '/apps/all']) {
      fake.handle('GET', path, (_) async => throw error());
    }
  }

  Future<void> pumpShell(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: SettingsScreen(
          apiClient: apiClient,
          backendService: _OfflineBackend(),
          onDisconnect: () {},
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('a timed-out full load shows friendly wording, not the raw exception',
      (tester) async {
    failAllLoads(() => TimeoutException('after 0:00:30.000000'));

    await withFakeHttp(fake, () async {
      await pumpShell(tester);

      expect(find.byType(ErrorWithRetry), findsOneWidget,
          reason: 'a total load failure must keep a retryable error state');
      expect(
        find.text('The request took too long. Please try again.'),
        findsOneWidget,
        reason: 'the known transport failure must be humanised',
      );
      // Pre-fix: `_error = e.toString()` put this straight into ErrorWithRetry.
      expect(find.textContaining('TimeoutException'), findsNothing);
      expect(find.textContaining('0:00:30'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);
    });
  });

  testWidgets('a raw Dart type fault degrades to neutral wording', (tester) async {
    // A String throwable carries the same framework-generated text a real
    // TypeError produces; `TypeError` itself has no message constructor.
    failAllLoads(() =>
        "type 'Null' is not a subtype of type 'String' in type cast");

    await withFakeHttp(fake, () async {
      await pumpShell(tester);

      expect(find.byType(ErrorWithRetry), findsOneWidget);
      // Pre-fix: the framework-generated TypeError text leaked verbatim.
      expect(find.textContaining('is not a subtype of type'), findsNothing);
      expect(
        find.text(AppErrorMessage.generic),
        findsOneWidget,
        reason: 'an unrecognisable internal fault must degrade neutrally',
      );
    });
  });
}
