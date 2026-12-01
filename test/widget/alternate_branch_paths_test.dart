import 'dart:convert';

import 'package:cognithor_frontend/dashboard/dashboard_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/settings_service.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/services/cache_service.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:cognithor_frontend/settings/tabs/security_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Locks three flows that existing tests only drive in one direction:
///   * dashboard agent RESUME (pause alone was covered),
///   * disabling DB encryption (enabling alone was covered), and
///   * a token refresh response that carries no `access_token`.
///
/// These are real user-facing branches with previously zero coverage. All I/O
/// is in-memory ([FakeHttp]) or through a hand fake service — no network, no
/// plugin channels, no timers, and no widget snapshots.
class _FakeBackend extends BackendConnectionService {}

class _FakeSettingsService extends SettingsService {
  _FakeSettingsService(this.apiClient) : super(apiClient);

  final ApiClient apiClient;

  Map<String, dynamic> security = <String, dynamic>{
    'access_token_expire_minutes': 10,
    'database_encryption_enabled': false,
    'database_encryption_available': true,
    'keyring_available': true,
  };
  Map<String, dynamic> refreshResult = <String, dynamic>{
    'access_token': 'fresh-jwt'
  };
  bool throwOnUpdate = false;
  final List<Map<String, String>> updateCalls = <Map<String, String>>[];
  int refreshCalls = 0;
  int loadCalls = 0;

  @override
  Future<Map<String, dynamic>> getSecuritySettings() async {
    loadCalls++;
    return Map<String, dynamic>.from(security);
  }

  @override
  Future<Map<String, dynamic>> updateSecuritySettings(
      Map<String, String> values) async {
    updateCalls.add(Map<String, String>.from(values));
    if (throwOnUpdate) throw StateError('update failed');
    final enc = values['database_encryption_enabled'];
    if (enc != null) {
      security['database_encryption_enabled'] = enc == 'true';
    }
    return <String, dynamic>{'updated': true};
  }

  @override
  Future<Map<String, dynamic>> refreshToken({String? password}) async {
    refreshCalls++;
    return Map<String, dynamic>.from(refreshResult);
  }
}

void main() {
  late FakeHttp fake;
  late ApiClient apiClient;
  late _FakeSettingsService settings;

  setUp(() {
    fake = FakeHttp();
    apiClient = ApiClient();
    // The merged dashboard treats a missing token as no committed session
    // and drops the runtime fetch as stale; authenticate so data loads.
    apiClient.setToken('test-jwt');
    settings = _FakeSettingsService(apiClient);
    DataCache.instance.invalidateAll();
  });

  tearDown(() => DataCache.instance.invalidateAll());

  Map<String, dynamic> runtimeJson(String id, String name, String status) => {
        'agent': {
          'agent_id': id,
          'name': name,
          'status': status,
          'context_window': 8192,
        },
      };

  Future<void> startDashboard(WidgetTester tester) async {
    // The screen prefetches settings data in the background; give those
    // calls harmless responses so no test depends on a missing-route 404.
    fake.jsonGet('/providers', <dynamic>[]);
    fake.jsonGet('/agents', <dynamic>[]);
    fake.jsonGet('/apps', <dynamic>[]);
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

  Future<void> pumpSecurity(WidgetTester tester) async {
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
  }

  Future<void> pumpFrames(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
  }

  /// The card's binary pause/resume button became a status menu: tap the menu
  /// button for the current status, then pick the target status item.
  Future<void> selectStatus(
    WidgetTester tester,
    String current,
    String target,
  ) async {
    await tester.tap(find.byTooltip('Change status ($current)'));
    await pumpSettled(tester);
    await tester.tap(find.widgetWithText(PopupMenuItem<String>, target));
    await pumpSettled(tester);
    // Let the menu's pop transition finish so its items leave the tree
    // before badge-text assertions run (well under the SnackBar lifetime).
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// The confirmation dialog is already open; just confirm it.
  Future<void> confirmToggle(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await pumpFrames(tester);
  }

  group('DashboardScreen agent resume', () {
    testWidgets('resume writes status=active and confirms via snackbar',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        runtimeJson('a1', 'Alpha', 'paused')
      ]);
      fake.jsonPut('/agents/a1', <String, dynamic>{});

      await withFakeHttp(fake, () async {
        await startDashboard(tester);

        expect(find.text('Paused'), findsOneWidget);
        await selectStatus(tester, 'Paused', 'Active');

        expect(fake.callCount('PUT', '/agents/a1'), 1);
        // Authenticated writes go over the wire encrypted; decrypt before
        // asserting on the payload the backend would apply.
        final body = jsonDecode(
          EncryptionService.decrypt(
            jsonDecode(
              (fake.requests.lastWhere(
                    (r) => r.method == 'PUT' && r.url.path == '/agents/a1',
                  ) as http.Request)
                  .body,
            ) as Map<String, dynamic>,
            apiClient.derivedKey!,
          ),
        ) as Map<String, dynamic>;
        expect(body, {'status': 'active'});
        expect(find.text('Active'), findsOneWidget);
        expect(find.text('Agent resumed'), findsOneWidget);
        expect(find.text('Agent paused'), findsNothing);
      });
    });

    testWidgets('a failed resume rolls the status back to paused',
        (tester) async {
      fake.jsonGet('/agents/runtime', <dynamic>[
        runtimeJson('a1', 'Alpha', 'paused')
      ]);
      fake.jsonPut('/agents/a1', {'detail': 'cannot resume'}, statusCode: 500);

      await withFakeHttp(fake, () async {
        await startDashboard(tester);

        await selectStatus(tester, 'Paused', 'Active');
      });

      expect(fake.callCount('PUT', '/agents/a1'), 1);
      expect(find.text('Paused'), findsOneWidget); // rolled back
      expect(find.text('Operation Failed'), findsOneWidget);
      expect(find.textContaining('ApiException(500)'), findsOneWidget);
      expect(find.text('Agent resumed'), findsNothing);
    });
  });

  group('SecurityTab token refresh without a token', () {
    testWidgets('a response with no access_token installs nothing and shows no success',
        (tester) async {
      apiClient.setToken('old-jwt');
      settings.refreshResult = {'detail': ' refused'};
      await pumpSecurity(tester);

      await tester.tap(
        find.widgetWithText(OutlinedButton, 'Refresh Token Now'),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Current password'), 'test-password');
      await tester.tap(find.widgetWithText(FilledButton, 'Refresh token'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();

      expect(settings.refreshCalls, 1);
      expect(apiClient.token, 'old-jwt'); // unchanged
      expect(find.text('Token refreshed successfully'), findsNothing);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Refresh Token Now'),
            )
            .onPressed,
        isNotNull, // the button is re-enabled after the refresh settles
      );
    });
  });

  group('SecurityTab disabling database encryption', () {
    testWidgets('confirming disable sends "false", decrypts copy and reloads',
        (tester) async {
      apiClient.setToken('jwt');
      settings.security['database_encryption_enabled'] = true;
      await pumpSecurity(tester);

      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

      await tester.tap(find.byType(Switch));
      await pumpFrames(tester);

      expect(find.text('Change Database Encryption'), findsOneWidget);
      expect(
        find.textContaining('This will decrypt all existing database files'),
        findsOneWidget,
      );
      expect(
        find.textContaining('This will encrypt all existing database files'),
        findsNothing,
      );

      await confirmToggle(tester);

      expect(settings.updateCalls, [
        {'database_encryption_enabled': 'false'}
      ]);
      expect(settings.loadCalls, 2); // reloaded after the update
      expect(find.text('Database encryption disabled'), findsOneWidget);
      expect(find.text('Database encryption enabled'), findsNothing);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    });

    testWidgets('a failed disable keeps encryption enabled and surfaces an error',
        (tester) async {
      settings.security['database_encryption_enabled'] = true;
      settings.throwOnUpdate = true;
      await pumpSecurity(tester);

      await tester.tap(find.byType(Switch));
      await pumpFrames(tester);
      await confirmToggle(tester);

      expect(settings.updateCalls, [
        {'database_encryption_enabled': 'false'}
      ]);
      expect(find.textContaining('Failed to change encryption'), findsOneWidget);
      expect(find.text('Database encryption disabled'), findsNothing);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    });
  });
}
