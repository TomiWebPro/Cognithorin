import 'dart:async';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/settings_service.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/settings/tabs/security_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Hand fake for [SettingsService]. SecurityTab only reads/writes through this
/// service plus [ApiClient], so no network, secure storage or shared prefs is
/// ever touched.
class FakeSettingsService extends SettingsService {
  FakeSettingsService(this.apiClient) : super(apiClient);

  final ApiClient apiClient;

  Map<String, dynamic> security = <String, dynamic>{
    'access_token_expire_minutes': 10,
    'database_encryption_enabled': false,
    'database_encryption_available': true,
    'keyring_available': true,
  };

  bool throwOnLoad = false;
  bool throwOnUpdate = false;
  bool throwOnRefresh = false;
  Map<String, dynamic>? refreshResult;

  /// When set, [updateSecuritySettings] waits on this future before applying
  /// the write, letting tests hold the tab in its in-flight toggle state.
  Future<void>? updateGate;

  /// When set, [refreshToken] waits on this future, letting tests hold the
  /// Refresh button in its in-flight "Refreshing..." state.
  Future<void>? refreshGate;

  int loadCalls = 0;
  int refreshCalls = 0;
  final List<Map<String, String>> updateCalls = [];

  @override
  Future<Map<String, dynamic>> getSecuritySettings() async {
    loadCalls++;
    if (throwOnLoad) throw StateError('load failed');
    return Map<String, dynamic>.from(security);
  }

  @override
  Future<Map<String, dynamic>> updateSecuritySettings(
      Map<String, String> values) async {
    updateCalls.add(Map<String, String>.from(values));
    if (updateGate != null) await updateGate!;
    if (throwOnUpdate) throw StateError('update failed');
    final expiry = values['access_token_expire_minutes'];
    if (expiry != null) security['access_token_expire_minutes'] = double.parse(expiry);
    final enc = values['database_encryption_enabled'];
    if (enc != null) security['database_encryption_enabled'] = enc == 'true';
    return <String, dynamic>{'updated': true};
  }

  @override
  Future<Map<String, dynamic>> refreshToken({String? password}) async {
    refreshCalls++;
    if (refreshGate != null) await refreshGate!;
    if (throwOnRefresh) throw StateError('refresh failed');
    final result = refreshResult ?? <String, dynamic>{'access_token': 'fresh-jwt'};
    if (result['access_token'] is String) apiClient.installSession(result);
    return result;
  }
}

void main() {
  late FakeSettingsService settings;
  late ApiClient apiClient;

  setUp(() {
    apiClient = ApiClient();
    apiClient.setToken('old-jwt');
    settings = FakeSettingsService(apiClient);
  });

  Finder expiryField() => find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Expiry (minutes)',
      );

  /// Reads the value Text of a `_statusRow` (a label/value pair inside a
  /// spaceBetween Row). The caller must first scroll the row into view — the
  /// tab's ListView builds children lazily.
  String statusValue(WidgetTester tester, String label) {
    final row = find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate(
        (w) => w is Row && w.mainAxisAlignment == MainAxisAlignment.spaceBetween,
      ),
    );
    return tester
        .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
        .last
        .data!;
  }

  Future<void> pumpFrames(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
  }

  Future<void> pumpSecurity(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SecurityTab(
            settingsService: settings,
            apiClient: apiClient,
            backendService: BackendConnectionService(),
          ),
        ),
      ),
    );
    await pumpFrames(tester);
  }

  Future<void> tapSaveExpiry(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpFrames(tester);
  }

  group('SecurityTab loading', () {
    testWidgets('renders statuses and prefilled expiry from the service',
        (tester) async {
      await pumpSecurity(tester);

      expect(settings.loadCalls, 1);
      expect(find.text('Token Refresh Time'), findsOneWidget);
      expect(find.text('Force Token Refresh'), findsOneWidget);
      expect(find.text('Payload Encryption'), findsOneWidget);
      expect(find.text('Database Encryption'), findsOneWidget);

      expect(
        tester.widget<TextField>(expiryField()).controller!.text,
        '10',
      );
      expect(find.text('Enabled'), findsOneWidget); // token present
      expect(find.text('AES-256-GCM'), findsOneWidget);
      expect(find.text('SHA-256(JWT)'), findsOneWidget);

      // The keyring card is the last (offscreen) ListView child; scroll it in.
      await tester.scrollUntilVisible(
        find.text('Keyring Management'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await pumpFrames(tester);
      expect(find.text('Cognithor'), findsOneWidget); // default service name
      expect(find.text('db_key'), findsOneWidget); // default key name
    });

    testWidgets('shows encryption disabled when there is no token',
        (tester) async {
      apiClient.setToken(null);

      await pumpSecurity(tester);

      expect(find.text('Disabled (no token)'), findsOneWidget);
      expect(find.text('Enabled'), findsNothing);
    });

    /// `_loadSecuritySettings` rethrows on failure but `initState` absorbs it
    /// with `.catchError`, leaving `_securityData == {}` and the expiry
    /// controller untouched. The tab must still settle out of the spinner and
    /// render its fallback statuses instead of hanging forever. No test set
    /// `throwOnLoad` before, so this branch had zero assertions.
    testWidgets('a failed settings load still renders the form with fallback statuses',
        (tester) async {
      settings.throwOnLoad = true;

      await pumpSecurity(tester);

      expect(settings.loadCalls, 1);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Token Refresh Time'), findsOneWidget);
      expect(find.text('Force Token Refresh'), findsOneWidget);
      // The expiry controller is only populated on a successful load, so it
      // stays empty rather than showing the '10' fallback used by that path.
      expect(tester.widget<TextField>(expiryField()).controller!.text, '');
      expect(find.text('Enabled'), findsOneWidget); // setUp's token is still set

      await tester.scrollUntilVisible(
        find.text('Keyring Management'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await pumpFrames(tester);
      expect(find.text('Keyring Available'), findsOneWidget);
      expect(statusValue(tester, 'Keyring Available'), 'No');
      expect(statusValue(tester, 'Service Name'), 'Cognithor');
      expect(statusValue(tester, 'Key Name'), 'db_key');

      await tester.scrollUntilVisible(
        find.text('Cipher Available'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await pumpFrames(tester);
      expect(find.text('Cipher Available'), findsOneWidget);
      expect(statusValue(tester, 'Cipher Available'), 'No');

      // The rethrow is swallowed by initState's catchError, not surfaced as
      // an unhandled test exception.
      expect(tester.takeException(), isNull);
    });
  });

  group('SecurityTab token expiry', () {
    testWidgets('rejects an out-of-range value without calling the service',
        (tester) async {
      await pumpSecurity(tester);
      await tester.enterText(expiryField(), '99');

      await tapSaveExpiry(tester);

      expect(
        find.text('Between 0.5 and 10 minutes'),
        findsOneWidget,
      );
      expect(settings.updateCalls, isEmpty);
    });

    testWidgets('rejects a value below 0.5 without calling the service',
        (tester) async {
      await pumpSecurity(tester);
      await tester.enterText(expiryField(), '0.4');

      await tapSaveExpiry(tester);

      expect(
        find.text('Between 0.5 and 10 minutes'),
        findsOneWidget,
      );
      expect(settings.updateCalls, isEmpty);
    });

    testWidgets('rejects a non-numeric value without calling the service',
        (tester) async {
      await pumpSecurity(tester);
      await tester.enterText(expiryField(), 'abc');

      await tapSaveExpiry(tester);

      expect(
        find.text('Enter a number of minutes'),
        findsOneWidget,
      );
      expect(settings.updateCalls, isEmpty);
    });

    testWidgets('accepts the inclusive 0.5 and 10 minute boundaries',
        (tester) async {
      await pumpSecurity(tester);

      await tester.enterText(expiryField(), '0.5');
      await tapSaveExpiry(tester);
      expect(settings.updateCalls, [
        {'access_token_expire_minutes': '0.5'}
      ]);

      await tester.enterText(expiryField(), '10');
      await tapSaveExpiry(tester);
      expect(settings.updateCalls, [
        {'access_token_expire_minutes': '0.5'},
        {'access_token_expire_minutes': '10.0'},
      ]);
    });

    testWidgets('saves a valid value and confirms via snackbar',
        (tester) async {
      await pumpSecurity(tester);
      await tester.enterText(expiryField(), '5');

      await tapSaveExpiry(tester);

      expect(settings.updateCalls, [
        {'access_token_expire_minutes': '5.0'}
      ]);
      expect(find.text('Token expiry saved'), findsOneWidget);
    });

    testWidgets('a failed save surfaces an error, not a success snackbar',
        (tester) async {
      settings.throwOnUpdate = true;
      await pumpSecurity(tester);
      await tester.enterText(expiryField(), '5');

      await tapSaveExpiry(tester);

      // The write is attempted exactly once and the failure is surfaced; the
      // "saved" confirmation must not appear for a rejected update.
      expect(settings.updateCalls, [
        {'access_token_expire_minutes': '5.0'}
      ]);
      expect(find.text('Token expiry saved'), findsNothing);
      expect(find.textContaining('Failed to save'), findsOneWidget);
    });

    testWidgets('Save is disabled with a spinner while the write is pending',
        (tester) async {
      final gate = Completer<void>();
      settings.updateGate = gate.future;
      await pumpSecurity(tester);
      await tester.enterText(expiryField(), '5');

      await tester.tap(find.byType(FilledButton));
      await pumpFrames(tester);

      expect(settings.updateCalls, [
        {'access_token_expire_minutes': '5.0'},
      ]);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Token expiry saved'), findsNothing);

      // A disabled Save cannot issue a second write while the first is open.
      await tester.tap(find.byType(FilledButton));
      await pumpFrames(tester);
      expect(settings.updateCalls, hasLength(1));

      gate.complete();
      await pumpFrames(tester);
      expect(find.text('Token expiry saved'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
    });
  });

  group('SecurityTab token refresh', () {
    testWidgets('a successful refresh installs the new token',
        (tester) async {
      settings.refreshResult = {'access_token': 'brand-new-jwt'};
      await pumpSecurity(tester);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Refresh Token Now'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Current password'), 'test-password');
      await tester.tap(find.widgetWithText(FilledButton, 'Refresh token'));
      await pumpFrames(tester);

      expect(settings.refreshCalls, 1);
      expect(apiClient.token, 'brand-new-jwt');
      expect(find.text('Token refreshed successfully'), findsOneWidget);
    });

    testWidgets('a successful response with no token surfaces an error',
        (tester) async {
      // The fake returns {} verbatim, so the tab's `result['access_token']`
      // is null. The merged contract treats a token-less 200 as a failure
      // with feedback: no swap, busy state cleared, error shown.
      settings.refreshResult = <String, dynamic>{};
      await pumpSecurity(tester);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Refresh Token Now'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Current password'), 'test-password');
      await tester.tap(find.widgetWithText(FilledButton, 'Refresh token'));
      await pumpFrames(tester);

      expect(settings.refreshCalls, 1);
      expect(apiClient.token, 'old-jwt');
      expect(find.text('Token refreshed successfully'), findsNothing);
      expect(
        find.textContaining(
          'Failed to refresh token: Exception: Refresh response did not '
          'contain an access token',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a failed refresh surfaces an error and keeps the old token',
        (tester) async {
      settings.throwOnRefresh = true;
      await pumpSecurity(tester);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Refresh Token Now'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Current password'), 'test-password');
      await tester.tap(find.widgetWithText(FilledButton, 'Refresh token'));
      await pumpFrames(tester);

      expect(settings.refreshCalls, 1);
      expect(apiClient.token, 'old-jwt');
      expect(
        find.textContaining('Failed to refresh token'),
        findsOneWidget,
      );
    });

    testWidgets('the button is relabelled and disabled while the refresh is '
        'pending, and the token swaps only on success', (tester) async {
      settings.refreshResult = {'access_token': 'brand-new-jwt'};
      final gate = Completer<void>();
      settings.refreshGate = gate.future;
      await pumpSecurity(tester);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Refresh Token Now'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Current password'), 'test-password');
      await tester.tap(find.widgetWithText(FilledButton, 'Refresh token'));
      await pumpFrames(tester);

      expect(settings.refreshCalls, 1);
      expect(find.text('Refreshing...'), findsOneWidget);
      expect(find.text('Refresh Token Now'), findsNothing);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Refreshing...'),
            )
            .onPressed,
        isNull,
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(apiClient.token, 'old-jwt');

      // The disabled button ignores re-taps while the refresh is in flight.
      await tester.tap(find.widgetWithText(OutlinedButton, 'Refreshing...'));
      await pumpFrames(tester);
      expect(settings.refreshCalls, 1);

      gate.complete();
      await pumpFrames(tester);
      expect(apiClient.token, 'brand-new-jwt');
      expect(find.text('Refreshing...'), findsNothing);
      expect(find.text('Token refreshed successfully'), findsOneWidget);
    });
  });

  group('SecurityTab database encryption', () {
    testWidgets('cancelling the confirmation dialog changes nothing',
        (tester) async {
      await pumpSecurity(tester);
      final toggle = find.byType(Switch);
      expect(tester.widget<Switch>(toggle).value, isFalse);

      await tester.tap(toggle);
      await pumpFrames(tester);
      expect(find.text('Change Database Encryption'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await pumpFrames(tester);

      expect(settings.updateCalls, isEmpty);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    });

    testWidgets('confirming enables encryption, persists and reloads',
        (tester) async {
      await pumpSecurity(tester);

      await tester.tap(find.byType(Switch));
      await pumpFrames(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await pumpFrames(tester);

      expect(settings.updateCalls, [
        {'database_encryption_enabled': 'true'}
      ]);
      expect(settings.loadCalls, 2); // reloaded after the update
      expect(find.text('Database encryption enabled'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    });

    /// `_toggleDbEncryption` wraps its confirmation GET in `try { … } catch
    /// (_) {}`. A write that succeeds but whose follow-up reload fails is
    /// therefore reported as a success: the optimistic in-memory flag stays
    /// true and the green snackbar is enqueued anyway, even though the server
    /// state was never confirmed. Lock that real (misleading) contract here;
    /// see UX-REVIEW.md "A failed post-toggle encryption reload still reports
    /// success" for the app bug.
    testWidgets('a failed post-toggle reload is swallowed yet still reports '
        'success', (tester) async {
      await pumpSecurity(tester); // initial load succeeds (loadCalls == 1)
      settings.throwOnLoad = true; // only the confirmation GET will fail

      await tester.tap(find.byType(Switch));
      await pumpFrames(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await pumpFrames(tester);

      // The PUT landed and the confirmation GET was attempted.
      expect(settings.updateCalls, [
        {'database_encryption_enabled': 'true'}
      ]);
      expect(settings.loadCalls, 2);

      // The reload's rethrow is swallowed: no error snackbar, no unhandled
      // exception, and the optimistic flag + success confirmation still show
      // even though the server state was never confirmed.
      expect(find.textContaining('Failed to change encryption'), findsNothing);
      expect(find.text('Database encryption enabled'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a failed toggle rolls back to off and surfaces an error',
        (tester) async {
      settings.throwOnUpdate = true;
      await pumpSecurity(tester);

      await tester.tap(find.byType(Switch));
      await pumpFrames(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await pumpFrames(tester);

      // The update is attempted once but the in-memory flag is only advanced
      // after a successful write, so the switch stays off and no reload occurs.
      expect(settings.updateCalls, [
        {'database_encryption_enabled': 'true'}
      ]);
      expect(settings.loadCalls, 1); // no reload after a failed write
      expect(find.textContaining('Failed to change encryption'), findsOneWidget);
      expect(find.text('Database encryption enabled'), findsNothing);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    });

    testWidgets('toggle is disabled when the cipher is unavailable',
        (tester) async {
      settings.security['database_encryption_available'] = false;
      await pumpSecurity(tester);

      expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
      await tester.tap(find.byType(Switch));
      await pumpFrames(tester);

      expect(find.text('Change Database Encryption'), findsNothing);
      expect(settings.updateCalls, isEmpty);
    });

    // The toggle's in-flight state was previously unreachable: every other
    // test resolves the fake write immediately, so the progress indicator and
    // the `!_togglingEncryption` switch guard were never observed. Holding the
    // write open with a Completer locks that real UX state.
    testWidgets('a pending toggle shows a spinner, blocks re-toggling, then '
        'settles on success', (tester) async {
      final gate = Completer<void>();
      settings.updateGate = gate.future;
      await pumpSecurity(tester);

      await tester.tap(find.byType(Switch));
      await pumpFrames(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await pumpFrames(tester);

      // Write dispatched, but not yet acknowledged: no reload, spinner shown
      // and the switch cannot be tapped again while the toggle is in flight.
      expect(settings.updateCalls, [
        {'database_encryption_enabled': 'true'}
      ]);
      expect(settings.loadCalls, 1);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
      expect(find.text('Database encryption enabled'), findsNothing);

      gate.complete();
      await pumpFrames(tester);

      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(settings.loadCalls, 2); // reloaded once the write landed
      expect(find.text('Database encryption enabled'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNotNull);
    });

    testWidgets('a failed pending toggle clears the spinner and rolls back',
        (tester) async {
      final gate = Completer<void>();
      settings.updateGate = gate.future;
      settings.throwOnUpdate = true;
      await pumpSecurity(tester);

      await tester.tap(find.byType(Switch));
      await pumpFrames(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await pumpFrames(tester);

      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      gate.complete();
      await pumpFrames(tester);

      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(settings.updateCalls, [
        {'database_encryption_enabled': 'true'}
      ]);
      expect(settings.loadCalls, 1); // no reload after a failed write
      expect(find.textContaining('Failed to change encryption'), findsOneWidget);
      expect(find.text('Database encryption enabled'), findsNothing);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNotNull);
    });
  });

  /// Every test above seeds `database_encryption_enabled: false` and only ever
  /// toggles ON, so the destructive disable/decrypt direction had zero coverage.
  /// These lock the real "turn encryption off" path: the decrypt-specific
  /// warning, the `'false'` wire payload, the confirmation snackbar and the
  /// rollback when the backend rejects the write.
  group('SecurityTab database encryption — disable/decrypt direction', () {
    Future<void> pumpEncrypted(WidgetTester tester) async {
      settings.security['database_encryption_enabled'] = true;
      await pumpSecurity(tester);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    }

    testWidgets('the confirmation warns about decryption, not encryption',
        (tester) async {
      await pumpEncrypted(tester);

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
    });

    testWidgets('cancelling the decrypt dialog leaves encryption on',
        (tester) async {
      await pumpEncrypted(tester);

      await tester.tap(find.byType(Switch));
      await pumpFrames(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await pumpFrames(tester);

      expect(settings.updateCalls, isEmpty);
      expect(settings.loadCalls, 1);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    });

    testWidgets('confirming disables encryption, persists false and reloads',
        (tester) async {
      await pumpEncrypted(tester);

      await tester.tap(find.byType(Switch));
      await pumpFrames(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await pumpFrames(tester);

      expect(settings.updateCalls, [
        {'database_encryption_enabled': 'false'}
      ]);
      expect(settings.loadCalls, 2); // reloaded after the update
      expect(find.text('Database encryption disabled'), findsOneWidget);
      expect(find.text('Database encryption enabled'), findsNothing);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    });

    testWidgets('a failed decrypt surfaces an error and stays enabled',
        (tester) async {
      settings.throwOnUpdate = true;
      await pumpEncrypted(tester);

      await tester.tap(find.byType(Switch));
      await pumpFrames(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await pumpFrames(tester);

      // The `'false'` write is attempted, but the in-memory flag only advances
      // after a successful write — so the switch must stay ON and no reload or
      // success snackbar may appear.
      expect(settings.updateCalls, [
        {'database_encryption_enabled': 'false'}
      ]);
      expect(settings.loadCalls, 1); // no reload after a failed write
      expect(find.textContaining('Failed to change encryption'), findsOneWidget);
      expect(find.text('Database encryption disabled'), findsNothing);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    });
  });
}
