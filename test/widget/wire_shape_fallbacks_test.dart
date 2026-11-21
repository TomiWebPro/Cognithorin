import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/dashboard/stats_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/settings_service.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/settings/tabs/security_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// Behaviour locks for defensive fallbacks that fire on real backend payload
/// variations. Coverage reported every line in these widgets as hit, but the
/// specific *inputs* that select the fallback branches were never supplied:
///
///  * a per-agent stats row with no `_name` (the backend omits it for agents
///    created before the display-name field existed) — StatsScreen must show
///    the raw agent id, mirroring `AgentTokenSummary.fromJson`;
///  * an ISO-8601 `last_updated` carrying fractional seconds (SQLite/Python
///    `datetime.isoformat()` emits microseconds) — the context dialog strips
///    everything from the first `.` onward;
///  * a security config with no `access_token_expire_minutes` — SecurityTab
///    seeds the expiry field with the documented default of `10`.
///
/// These are hermetic, offline assertions of what the app does today, so a
/// regression in any fallback is caught without a network or a real clock.
class _FakeBackend extends BackendConnectionService {}

/// A [SettingsService] whose security payload deliberately omits the expiry
/// key, exercising SecurityTab's `?? '10'` fallback. No network is touched.
class _NoExpirySettings extends SettingsService {
  _NoExpirySettings(super.apiClient);

  @override
  Future<Map<String, dynamic>> getSecuritySettings() async => {
        'database_encryption_enabled': false,
        'database_encryption_available': true,
        'keyring_available': true,
        // `access_token_expire_minutes` intentionally absent.
      };
}

Map<String, dynamic> _tokens(int input, int output) => {
      'input_tokens': input,
      'output_tokens': output,
      'cost': 0.1,
      'runs': 1,
    };

void main() {
  setUp(() => DataCache.instance.invalidateAll());
  tearDown(() => DataCache.instance.invalidateAll());

  group('StatsScreen per-agent name fallback', () {
    late FakeHttp fake;
    late ApiClient apiClient;

    setUp(() {
      fake = FakeHttp();
      apiClient = ApiClient();
      // The merged screens guard every fetch with a committed-session check
      // that requires an authenticated client (JWT is in-memory only).
      apiClient.setToken('test-jwt');
    });

    testWidgets('an agent row with no _name renders its raw id', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      fake.jsonGet('/stats/tokens', {
        'periods': {'24h': _tokens(10, 5)},
      });
      fake.jsonGet('/stats/timing', {
        'periods': {
          '24h': {
            'generating_ms': 1,
            'harness_ms': 1,
            'wait_requested_ms': 1,
            'total_ms': 3,
            'runs': 1,
          }
        },
      });
      // The single agent has no `_name`: the tile label must fall back to the
      // map key ('ghost-7'), not the empty string or a cast error.
      fake.jsonGet('/stats/tokens/by-agent', {
        'agents': {
          'ghost-7': {'24h': _tokens(10, 5)},
        },
      });

      await withFakeHttp(fake, () async {
        await tester.pumpWidget(
          MaterialApp(
              home: StatsScreen(
                  apiClient: apiClient, backendService: _FakeBackend())),
        );
        // Three sequential awaits settle over a handful of frames; the loading
        // spinner animates indefinitely so pumpAndSettle is not usable here.
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      });

      expect(find.byType(ExpansionTile), findsOneWidget);
      expect(find.text('ghost-7'), findsOneWidget);
    });
  });

  group('DashboardScreen context dialog timestamp formatting', () {
    late FakeHttp fake;
    late ApiClient apiClient;
    late _FakeBackend backend;

    setUp(() {
      fake = FakeHttp();
      apiClient = ApiClient();
      // The merged dashboard guards every fetch with a committed-session
      // check that requires an authenticated client (JWT is in-memory only).
      apiClient.setToken('test-jwt');
      backend = _FakeBackend();
      // Harmless responses for the screen's background settings prefetch.
      fake.jsonGet('/providers', <dynamic>[]);
      fake.jsonGet('/agents', <dynamic>[]);
      fake.jsonGet('/apps', <dynamic>[]);
    });

    testWidgets('fractional seconds are stripped from last_updated',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        {
          'agent': {'agent_id': 'a1', 'name': 'Alpha'},
        },
      ]);
      // datetime.isoformat() style payload: microseconds before the Z.
      fake.jsonGet('/agents/a1/context', {
        'context': 'Remember the milk',
        'last_updated': '2026-02-03T10:15:30.123456Z',
      });

      await withFakeHttp(fake, () async {
        await tester.pumpWidget(
          MaterialApp(
            home: DashboardScreen(
              apiClient: apiClient,
              backendService: backend,
              onDisconnect: () {},
            ),
          ),
        );
        await pumpSettled(tester);

        await tester.tap(find.byIcon(Icons.visibility_outlined));
        await pumpSettled(tester);

        expect(find.text('Context — Alpha'), findsOneWidget);
        // Fractional seconds are stripped but the zone is kept and labelled,
        // so a UTC instant never reads as local time.
        expect(
          find.text('Last updated: 2026-02-03 10:15:30 UTC'),
          findsOneWidget,
        );
        // No raw ISO junk (the '.123456Z' tail) leaked into the label.
        expect(find.textContaining('123456'), findsNothing);
      });
    });
  });

  group('SecurityTab missing expiry default', () {
    late ApiClient apiClient;
    late _NoExpirySettings settings;

    setUp(() {
      apiClient = ApiClient();
      apiClient.setToken('old-jwt');
      settings = _NoExpirySettings(apiClient);
    });

    Finder expiryField() => find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              widget.decoration?.labelText == 'Expiry (minutes)',
        );

    testWidgets('an omitted access_token_expire_minutes shows the default 10',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SecurityTab(
              settingsService: settings,
              apiClient: apiClient,
              backendService: _FakeBackend(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();

      expect(
        tester.widget<TextField>(expiryField()).controller!.text,
        '10',
      );
    });
  });
}
