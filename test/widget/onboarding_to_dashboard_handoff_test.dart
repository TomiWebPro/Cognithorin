/// Behavior-level coverage for the onboarding → dashboard seam. Every screen
/// is covered in isolation, but no test drives the two together: that a
/// successful, credentialed connect leaves the shared [ApiClient] pointed at
/// the connected backend with its token installed, and that the dashboard
/// mounted afterwards actually fetches and renders through that reconfigured
/// client (encrypted responses, bearer header, connected host/port). The
/// mirror case — a refused connect — must hand nothing off at all.
///
/// Hermetic by construction: the backend service is a hand fake, all HTTP is
/// in-memory via [FakeHttp], and encrypted responses are produced with the
/// client's own derived key. No socket, plugin, real timer or widget snapshot.
library;

import 'dart:convert';

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

const _connectedUrl = 'http://192.168.1.10:4464';
const _connectedToken = 'connected.jwt.token';

class _HandoffBackend extends BackendConnectionService {
  bool connectSucceeds = true;
  String? errorOverride;
  BackendInfo? infoOverride;

  final savedUrls = <String>[];
  final savedCredentials = <(String, String)>[];

  static final _info = BackendInfo(
    message: 'Cognithor',
    status: 'ok',
    version: '1.2.3',
    timestamp: '2026-01-01T00:00:00Z',
  );

  _HandoffBackend() : infoOverride = _info;

  @override
  Future<String?> autoDetect() async => null;

  @override
  Future<bool> tryConnect(
    String url, {
    String? username,
    String? password,
  }) async {
    if (connectSucceeds) {
      infoOverride = _info;
      errorOverride = null;
      _tokenOverride = _connectedToken;
    } else {
      infoOverride = null;
      errorOverride = 'Server returned status 500';
    }
    return connectSucceeds;
  }

  @override
  Future<String?> login(String username, String password) async =>
      _connectedToken;

  @override
  Future<void> saveUrl(String url) async => savedUrls.add(url);

  @override
  Future<void> saveCredentials(String username, String password) async =>
      savedCredentials.add((username, password));

  @override
  void setToken(String? token) => _tokenOverride = token;

  String? _tokenOverride;

  @override
  String? get token => _tokenOverride;

  @override
  BackendInfo? get backendInfo => infoOverride;

  @override
  String? get error => errorOverride;
}

Map<String, dynamic> _runtimeJson() => {
      'agent': {
        'agent_id': 'a1',
        'name': 'Alpha',
        'status': 'active',
        'context_window': 8192,
      },
      'notes_count': 0,
      'diary_count': 0,
      'alarms_count': 0,
      'installed_apps_count': 0,
      'enabled_apps_count': 0,
    };

String _passkey({
  required String host,
  required int port,
  required String username,
  required String password,
}) =>
    base64.encode(utf8.encode(jsonEncode({
          'host': host,
          'port': port,
          'username': username,
          'password': password,
        })));

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late _HandoffBackend backend;
  late String initialBaseUrl;
  late int connectedCalls;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    initialBaseUrl = apiClient.baseUrl;
    backend = _HandoffBackend();
    connectedCalls = 0;
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Finder fieldByLabel(String label) => find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == label,
      );

  /// Mounts the real connect screen in manual-entry mode and applies a
  /// passkey, which triggers the credentialed Test Connection path.
  /// `autoReconnect` is off so the saved URL is pre-filled but never probed:
  /// the merged screen reconnects automatically by default.
  Future<void> connectViaPasskey(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectContent(
            backendService: backend,
            apiClient: apiClient,
            onConnected: () => connectedCalls++,
            initialUrl: _connectedUrl,
            autoReconnect: false,
          ),
        ),
      ),
    );
    await pumpSettled(tester);

    await tester.tap(find.widgetWithText(TextButton, 'Paste Passkey'));
    await pumpSettled(tester);
    await tester.enterText(
      fieldByLabel('Paste passkey here'),
      _passkey(
        host: '192.168.1.10',
        port: 4464,
        username: 'admin',
        password: 's3cret',
      ),
    );
    final apply = find.widgetWithText(OutlinedButton, 'Apply Passkey');
    await tester.ensureVisible(apply);
    await pumpSettled(tester);
    await tester.tap(apply);
    await pumpSettled(tester);
  }

  group('onboarding → dashboard hand-off', () {
    testWidgets('a credentialed connect reconfigures the client and the '
        'dashboard fetches through it', (tester) async {
      await withFakeHttp(fake, () async {
        await connectViaPasskey(tester);
      });

      // The connect screen itself committed the session to the shared client.
      expect(backend.savedUrls, [_connectedUrl]);
      expect(backend.savedCredentials, [('admin', 's3cret')]);
      expect(apiClient.baseUrl, _connectedUrl);
      expect(apiClient.token, _connectedToken);
      expect(apiClient.derivedKey, isNotNull);
      expect(connectedCalls, 1);

      // Serve encrypted responses, as a real backend does once a token is set.
      Map<String, String> enc(Object value) => EncryptionService.encrypt(
            jsonEncode(value),
            apiClient.derivedKey!,
          );
      fake.handle('GET', '/agents/runtime',
          (_) async => FakeHttp.json(200, enc([_runtimeJson()])));
      fake.jsonGet('/providers', enc(<dynamic>[]));
      fake.jsonGet('/agents', enc(<dynamic>[]));
      fake.jsonGet('/apps/all', enc(<dynamic>[]));

      final requestStart = fake.requests.length;
      await withFakeHttp(fake, () async {
        // Navigating away from onboarding unmounts it; the dashboard is then
        // mounted over the same ApiClient instance the app root shares.
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpSettled(tester);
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
      });

      // Live backend data renders (not a shimmer, not the empty state).
      expect(find.byType(DashboardShimmer), findsNothing);
      expect(find.text('Alpha'), findsOneWidget);
      expect(fake.callCount('GET', '/agents/runtime'), 1);

      // Every dashboard request leaves for the connected backend carrying the
      // token installed during onboarding.
      final dashboardRequests = fake.requests.skip(requestStart).toList();
      expect(dashboardRequests, isNotEmpty);
      for (final request in dashboardRequests) {
        expect(request.url.host, '192.168.1.10',
            reason: '${request.url} did not use the connected host');
        expect(request.url.port, 4464);
        expect(request.headers['Authorization'], 'Bearer $_connectedToken');
      }
    });

    testWidgets('a refused connect leaves the client untouched and hands off '
        'nothing', (tester) async {
      backend.connectSucceeds = false;

      await withFakeHttp(fake, () async {
        await connectViaPasskey(tester);
      });

      // No session was committed, so the client stays at its launch defaults
      // and the app root would never switch to the dashboard.
      expect(connectedCalls, 0);
      expect(apiClient.baseUrl, initialBaseUrl);
      expect(apiClient.token, isNull);
      expect(apiClient.derivedKey, isNull);
      expect(backend.savedUrls, isEmpty);
      expect(backend.savedCredentials, isEmpty);
      expect(find.text('Server returned status 500'), findsOneWidget);
      expect(find.text('Backend Found'), findsNothing);
      expect(fake.requests, isEmpty);
    });
  });
}
