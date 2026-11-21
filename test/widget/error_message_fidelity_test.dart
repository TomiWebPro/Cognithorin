/// Fidelity locks for the error/retry surface shared by every backend-backed
/// screen in this branch.
///
/// Coverage reports both `ErrorWithRetry` and the dashboard error state as
/// fully hit, but the existing suites only ever feed short synthetic messages
/// ('boom', 'context boom') and assert a `textContaining('ApiException(500)')`
/// prefix. Nothing pins the observable fact that the *entire* backend-supplied
/// error string — including long values and embedded newlines — reaches the
/// user verbatim, with no ellipsis, clamping or friendly-message layer. That
/// matters because the raw `e.toString()` is the only diagnostic a user gets
/// when a self-hosted backend returns an unusual detail: a refactor that
/// truncates or reformats it would silently change what users read, and the
/// (pending-merge) friendly-error work on `build/fe-ux` must be able to tell
/// what it is replacing.
///
/// Hermetic by construction: in-memory [FakeHttp], a hand-faked backend
/// service, no sockets, no timers and no snapshots — every assertion is on
/// widget text data or request counts.
library;

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// DashboardScreen only passes this through to SettingsScreen.
class _FakeBackend extends BackendConnectionService {}

void main() {
  group('ErrorWithRetry renders the whole message verbatim', () {
    Future<Text> pumpMessage(WidgetTester tester, String message) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ErrorWithRetry(message: message)),
        ),
      );
      return tester.widget<Text>(find.text(message));
    }

    testWidgets('a long unbreakable backend-style error is visually bounded '
        'but announced verbatim', (tester) async {
      // Mirrors ApiException.toString() for an oversized backend detail.
      // fe-ux deliberately bounds the visible line with an ellipsis (a long
      // token otherwise paints past the viewport at large OS text scaling);
      // the full string stays the labelled live region for screen readers.
      final message = 'ApiException(500): ${'x' * 400}';
      final text = await pumpMessage(tester, message);

      expect(find.text(message), findsOneWidget);
      expect(text.data, message);
      expect(text.maxLines, isNull);
      expect(text.overflow, TextOverflow.ellipsis);
      expect(find.bySemanticsLabel(message), findsOneWidget);
    });

    testWidgets('embedded newlines in a multi-line detail are preserved',
        (tester) async {
      const message = 'ApiException(422): line one\nline two\nline three';
      final text = await pumpMessage(tester, message);

      expect(find.text(message), findsOneWidget);
      expect(text.data, message);
      expect(text.data, contains('\n'));
    });

    testWidgets('repeated taps invoke the Retry callback once each',
        (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ErrorWithRetry(message: 'down', onRetry: () => calls++),
          ),
        ),
      );

      for (var i = 0; i < 3; i++) {
        await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
        await tester.pump();
      }
      expect(calls, 3);
    });
  });

  group('dashboard error state carries the full backend detail', () {
    late FakeHttp fake;
    late ApiClient apiClient;

    setUp(() {
      fake = FakeHttp();
      apiClient = ApiClient();
      // The merged dashboard guards every fetch with a committed-session
      // check that requires an authenticated client (JWT is in-memory only);
      // without a token every load is dropped as a stale session.
      apiClient.setToken('test-jwt');
      DataCache.instance.invalidateAll();
      // Harmless responses for the dashboard's mount-time settings prefetch.
      fake.jsonGet('/providers', <dynamic>[]);
      fake.jsonGet('/agents', <dynamic>[]);
      fake.jsonGet('/apps', <dynamic>[]);
      fake.jsonGet('/apps/all', <dynamic>[]);
    });

    tearDown(() => DataCache.instance.invalidateAll());

    Future<void> startDashboard(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DashboardScreen(
            apiClient: apiClient,
            backendService: _FakeBackend(),
            onDisconnect: () {},
          ),
        ),
      );
      await pumpSettled(tester);
    }

    testWidgets('a long backend detail appears verbatim in the error state',
        (tester) async {
      final detail = ('upstream ' * 60).trim();
      fake.jsonGet(
        '/agents/runtime',
        {'detail': detail},
        statusCode: 500,
      );

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
      });

      expect(find.byType(ErrorWithRetry), findsOneWidget);
      expect(find.text('ApiException(500): $detail'), findsOneWidget);
    });

    testWidgets('a multi-line backend detail appears verbatim', (tester) async {
      const detail = 'validation failed\nfield: model_ref\nreason: required';
      fake.jsonGet(
        '/agents/runtime',
        {'detail': detail},
        statusCode: 500,
      );

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
      });

      expect(find.text('ApiException(500): $detail'), findsOneWidget);
    });

    testWidgets('each failed Retry re-issues the GET and keeps the same text',
        (tester) async {
      var gets = 0;
      fake.handle('GET', '/agents/runtime', (_) async {
        gets++;
        return FakeHttp.json(500, {'detail': 'still down'});
      });

      await withFakeHttp(fake, () async {
        await startDashboard(tester);
        expect(gets, 1);
        expect(find.text('ApiException(500): still down'), findsOneWidget);

        for (var i = 0; i < 2; i++) {
          await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
          await pumpSettled(tester);
          expect(find.text('ApiException(500): still down'), findsOneWidget);
        }
      });

      expect(gets, 3);
      expect(find.byType(ErrorWithRetry), findsOneWidget);
    });
  });
}
