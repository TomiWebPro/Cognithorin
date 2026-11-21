import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Locks the *real* URL-persistence layer of [BackendConnectionService].
///
/// The onboarding/connection widget tests all inject a hand fake for
/// `saveUrl`, so the concrete SharedPreferences-backed implementation — and
/// the "remember the URL across disconnect/restart" behaviour it enables —
/// had zero coverage. Here SharedPreferences is backed by an in-memory store
/// and secure storage is overridden with a map, so no platform channel or
/// socket is touched.
class PersistenceTestService extends BackendConnectionService {
  final Map<String, String> store = {};

  @override
  Future<void> saveCredentials(String username, String password) async {
    store['username'] = username;
    store['password'] = password;
  }

  @override
  Future<(String?, String?)> loadCredentials() async =>
      (store['username'], store['password']);

  @override
  Future<void> saveToken(String token) async => store['token'] = token;

  @override
  Future<String?> loadToken() async => store['token'];

  @override
  Future<void> clearCredentials() async {
    store.remove('username');
    store.remove('password');
    store.remove('token');
  }
}

void main() {
  const url = 'http://10.0.0.5:4464';

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('saveUrl / loadSavedUrl', () {
    test('saveUrl updates both getters and writes through to SharedPreferences',
        () async {
      final service = PersistenceTestService();

      expect(service.savedUrl, isNull);
      expect(service.currentUrl, isNull);

      await service.saveUrl(url);

      expect(service.savedUrl, url);
      expect(service.currentUrl, url);

      // A fresh instance proves the value was really persisted, not just held
      // in the service's in-memory fields.
      final restarted = PersistenceTestService();
      await restarted.loadSavedUrl();
      expect(restarted.savedUrl, url);
      // loadSavedUrl only hydrates `savedUrl`; it does not connect or set the
      // current URL — main.dart does that explicitly.
      expect(restarted.currentUrl, isNull);
    });

    test('loadSavedUrl leaves savedUrl null when nothing was persisted',
        () async {
      final service = PersistenceTestService();

      await service.loadSavedUrl();

      expect(service.savedUrl, isNull);
    });

    test('saveUrl overwrites a previously persisted URL', () async {
      final service = PersistenceTestService();
      await service.saveUrl('http://old.test:8000');

      await service.saveUrl(url);
      final restarted = PersistenceTestService();
      await restarted.loadSavedUrl();

      expect(restarted.savedUrl, url);
    });
  });

  group('clearSavedUrl', () {
    test('removes the persisted value and clears savedUrl but keeps currentUrl',
        () async {
      final service = PersistenceTestService();
      await service.saveUrl(url);

      await service.clearSavedUrl();

      expect(service.savedUrl, isNull);
      // Clearing the remembered URL does not tear down the live connection.
      expect(service.currentUrl, url);

      final restarted = PersistenceTestService();
      await restarted.loadSavedUrl();
      expect(restarted.savedUrl, isNull);
    });
  });

  group('disconnect persistence contract', () {
    test('clears credentials and connection state but retains the saved URL',
        () async {
      final service = PersistenceTestService();
      await service.saveCredentials('admin', 'pw');
      await service.saveUrl(url);
      service.setToken('jwt');
      expect(service.isConnected, isFalse); // never connected via HTTP here

      service.disconnect();

      expect(service.status, ConnectionStatus.disconnected);
      expect(service.currentUrl, isNull);
      expect(service.token, isNull);
      expect(service.backendInfo, isNull);
      expect(service.error, isNull);
      expect(service.store, isEmpty);
      // The URL is deliberately *not* cleared, so a restart can still find
      // the backend and attempt an anonymous reconnect.
      expect(service.savedUrl, url);

      final restarted = PersistenceTestService();
      await restarted.loadSavedUrl();
      expect(restarted.savedUrl, url);
    });
  });
}
