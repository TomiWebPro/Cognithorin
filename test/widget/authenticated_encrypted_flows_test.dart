/// Every dashboard/stats widget test to date builds its `ApiClient` without a
/// token, so the whole screen runs on plaintext JSON. In production those
/// screens are only reachable *after* login: a token is installed, `ApiClient`
/// encrypts every request body and decrypts every response before the widgets
/// ever see it. That composition had unit coverage (service + authenticated
/// client) but zero widget coverage.
///
/// These tests drive the real screens through that authenticated path using an
/// in-memory [FakeHttp]: the fake returns `{"iv": ..., "data": ...}` envelopes,
/// the client decrypts them, and the assertions target what the user sees plus
/// what actually went over the wire. No sockets, no plugin channels, no timers
/// and no widget snapshots.
library;

import 'dart:convert';

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/dashboard/stats_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/error_with_retry.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

class _FakeBackend extends BackendConnectionService {}

const _token = 'post.login.jwt';

Map<String, dynamic> _runtimeJson(String id, String name, String status) => {
      'agent': {
        'agent_id': id,
        'name': name,
        'status': status,
        'context_window': 8192,
      },
      'notes_count': 0,
      'diary_count': 0,
      'alarms_count': 0,
      'installed_apps_count': 0,
      'enabled_apps_count': 0,
    };

Map<String, dynamic> _tokens(int input, int output, double cost, int runs) => {
      'input_tokens': input,
      'output_tokens': output,
      'cost': cost,
      'runs': runs,
    };

Map<String, dynamic> _timing(
  double gen,
  double harness,
  double wait,
  double total,
  int runs,
) =>
    {
      'generating_ms': gen,
      'harness_ms': harness,
      'wait_requested_ms': wait,
      'total_ms': total,
      'runs': runs,
    };

void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
    client.setToken(_token);
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  /// The envelope an authenticated backend returns for [value].
  Map<String, String> enc(Object value) =>
      EncryptionService.encrypt(jsonEncode(value), client.derivedKey!);

  /// Screen init prefetches settings through `getList`; with a token set those
  /// endpoints must answer with encrypted lists or the client throws.
  void registerEncryptedPrefetch() {
    fake.jsonGet('/providers', enc(<dynamic>[]));
    fake.jsonGet('/agents', enc(<dynamic>[]));
    fake.jsonGet('/apps', enc(<dynamic>[]));
    fake.jsonGet('/apps/all', enc(<dynamic>[]));
  }

  http.Request requestWith(String method, String path) => fake.requests
      .where((r) => r.method == method && r.url.path == path)
      .cast<http.Request>()
      .single;

  Future<void> pumpDashboard(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: DashboardScreen(
            apiClient: client,
            backendService: _FakeBackend(),
            onDisconnect: () {},
          ),
        ),
      );
      await pumpSettled(tester);
    });
  }

  group('authenticated dashboard', () {
    testWidgets('renders runtime cards from encrypted responses with a bearer '
        'token on the wire', (tester) async {
      registerEncryptedPrefetch();
      fake.jsonGet('/agents/runtime', enc([
        _runtimeJson('a1', 'Alpha', 'active'),
        _runtimeJson('a2', 'Bravo', 'paused'),
      ]));

      await pumpDashboard(tester);

      // The screen decrypted both records before building cards.
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Bravo'), findsOneWidget);
      expect(find.text('Paused'), findsOneWidget);

      final runtime = requestWith('GET', '/agents/runtime');
      expect(runtime.headers['Authorization'], 'Bearer $_token');
      // The GET has no request body; the ciphertext lives in the fake's
      // response, which the client decrypted to produce the cards above.
      expect(runtime.body, isEmpty);
      // Every authenticated prefetch also carried the token.
      for (final path in ['/providers', '/agents', '/apps/all']) {
        expect(requestWith('GET', path).headers['Authorization'],
            'Bearer $_token');
      }
    });

    testWidgets('a pause writes an encrypted body and rolls back no status',
        (tester) async {
      registerEncryptedPrefetch();
      fake.jsonGet('/agents/runtime', enc([
        _runtimeJson('a1', 'Alpha', 'active'),
      ]));
      // updateAgent receives an agent record (not a runtime row) back.
      fake.jsonPut('/agents/a1', enc({
        'agent_id': 'a1',
        'name': 'Alpha',
        'status': 'paused',
        'context_window': 8192,
      }));

      await pumpDashboard(tester);

      await withFakeHttp(fake, () async {
        await tester.tap(find.byTooltip('Change status (Active)'));
        await pumpSettled(tester);
        await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Paused'));
        await pumpSettled(tester);
        await tester.pump(const Duration(milliseconds: 300));
      });

      final put = requestWith('PUT', '/agents/a1');
      expect(put.headers['Authorization'], 'Bearer $_token');
      // The plaintext status never appears on the wire: only iv/data do.
      final wire = jsonDecode(put.body) as Map<String, dynamic>;
      expect(wire.keys, {'iv', 'data'});
      expect(put.body, isNot(contains('paused')));
      expect(jsonDecode(EncryptionService.decrypt(wire, client.derivedKey!)),
          {'status': 'paused'});

      expect(find.text('Paused'), findsOneWidget);
      expect(find.text('Agent paused'), findsOneWidget);
    });

    testWidgets('a failed runtime fetch shows ErrorWithRetry and Retry '
        'refetches encrypted data', (tester) async {
      registerEncryptedPrefetch();
      var runtimeCalls = 0;
      fake.handle('GET', '/agents/runtime', (_) async {
        runtimeCalls++;
        if (runtimeCalls == 1) {
          return FakeHttp.json(500, {'detail': 'backend exploded'});
        }
        return FakeHttp.json(200, enc([_runtimeJson('a1', 'Alpha', 'active')]));
      });

      await withFakeHttp(fake, () async {
        await tester.pumpWidget(
          MaterialApp(
            home: DashboardScreen(
              apiClient: client,
              backendService: _FakeBackend(),
              onDisconnect: () {},
            ),
          ),
        );
        await pumpSettled(tester);

        // With a token set, getList decrypts before checking status, so a
        // plaintext 500 cannot surface the server's detail — it still lands in
        // the error state. (Matches the documented authenticated-getList
        // quirk in UX-REVIEW.md.) Retry must issue a genuine second request.
        expect(find.byType(ErrorWithRetry), findsOneWidget);
        expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);

        await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
        await pumpSettled(tester);
      });

      expect(runtimeCalls, 2);
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.byType(ErrorWithRetry), findsNothing);
    });
  });

  group('authenticated stats', () {
    testWidgets('renders period data decrypted from the three stats endpoints',
        (tester) async {
      const periods = ['1h', '3h', '12h', '24h', '7d', 'all'];
      fake.jsonGet('/stats/tokens', enc({
        'periods': {
          for (final p in periods)
            p: p == '24h'
                ? _tokens(1500, 500, 0.1234, 7)
                : p == '7d'
                    ? _tokens(2500000, 500000, 1.5, 30)
                    : _tokens(0, 0, 0, 0),
        },
      }));
      fake.jsonGet('/stats/timing', enc({
        'periods': {
          for (final p in periods)
            p: p == '24h'
                ? _timing(200, 100, 300, 1000, 7)
                : _timing(0, 0, 0, 0, 0),
        },
      }));
      fake.jsonGet('/stats/tokens/by-agent', enc({'agents': {}}));

      await withFakeHttp(fake, () async {
        await tester.binding.setSurfaceSize(const Size(1200, 2400));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(home: StatsScreen(apiClient: client, backendService: _FakeBackend())),
        );
        await pumpSettled(tester);

        expect(find.text('Token Usage'), findsOneWidget);
        expect(find.text('1.5K'), findsOneWidget); // 24h input tokens

        await tester.tap(find.widgetWithText(FilterChip, '7D'));
        await pumpSettled(tester);
        expect(find.text('2.5M'), findsOneWidget);
      });

      // Switching an already-loaded period is local, so still four calls —
      // all authenticated and all decrypted before rendering.
      expect(fake.requests, hasLength(4));
      for (final request in fake.requests) {
        expect((request as http.Request).headers['Authorization'],
            'Bearer $_token');
      }
    });
  });
}
