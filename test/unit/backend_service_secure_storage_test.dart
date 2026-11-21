/// Locks the *concrete* credential persistence layer of
/// [BackendConnectionService].
///
/// Every connection/startup test injects a hand fake that overrides
/// `saveCredentials` / `loadCredentials` / `clearCredentials`, so the real,
/// FlutterSecureStorage-backed implementations had zero coverage — including
/// the storage keys the app relies on to restore a session after a restart
/// (seeded directly by app_startup_test.dart).
///
/// The JWT itself is deliberately NOT persisted: it stays in memory only (see
/// `BackendConnectionService.login`) and is cleared on disconnect, so there is
/// no secure-storage token contract to lock — only the in-memory setter.
///
/// The plugin's method channel is faked in-process, so no secure storage,
/// socket or shared preference is touched. These are fast pure unit tests.
library;

import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The secure-storage plugin talks over a method channel, so the test binding
  // (and its default binary messenger) must exist before setUp registers the
  // fake handler. Plain `test()` does not initialise it for us.
  TestWidgetsFlutterBinding.ensureInitialized();

  final Map<String, String> secureStore = <String, String>{};
  const channel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  setUp(() {
    secureStore.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map<dynamic, dynamic>? ?? const {};
      final key = args['key'] as String?;
      switch (call.method) {
        case 'read':
          return key == null ? null : secureStore[key];
        case 'write':
          if (key != null) secureStore[key] = args['value'] as String;
          return null;
        case 'containsKey':
          return key != null && secureStore.containsKey(key);
        case 'delete':
          if (key != null) secureStore.remove(key);
          return null;
        case 'deleteAll':
          secureStore.clear();
          return null;
        case 'readAll':
          return Map<String, String>.from(secureStore);
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('secure credential persistence', () {
    test('saveCredentials/loadCredentials round-trip through secure storage',
        () async {
      final service = BackendConnectionService();

      await service.saveCredentials('admin', 'pw');

      // The key names are part of the restore contract: a fresh instance must
      // see the same values, proving they went through the channel rather than
      // being held only in the service's memory.
      expect(secureStore, {
        'secure_username': 'admin',
        'secure_password': 'pw',
      });
      expect(await BackendConnectionService().loadCredentials(), ('admin', 'pw'));
    });

    test('loadCredentials returns (null, null) when nothing was saved', () async {
      expect(await BackendConnectionService().loadCredentials(), (null, null));
      expect(secureStore, isEmpty);
    });

    test('saveCredentials overwrites previously stored credentials', () async {
      final service = BackendConnectionService();
      await service.saveCredentials('old-user', 'old-pw');
      await service.saveCredentials('new-user', 'new-pw');

      expect(await BackendConnectionService().loadCredentials(),
          ('new-user', 'new-pw'));
    });
  });

  group('in-memory token state', () {
    test('setToken installs the JWT in memory without touching secure storage',
        () async {
      final service = BackendConnectionService();

      service.setToken('jwt-abc');

      expect(service.token, 'jwt-abc');
      expect(secureStore, isEmpty);
    });

    test('setToken(null) clears the in-memory JWT', () async {
      final service = BackendConnectionService();
      service.setToken('jwt-abc');

      service.setToken(null);

      expect(service.token, isNull);
      expect(secureStore, isEmpty);
    });

    test('token starts null', () async {
      expect(BackendConnectionService().token, isNull);
    });
  });

  group('clearCredentials', () {
    test('wipes username and password from secure storage', () async {
      final service = BackendConnectionService();
      await service.saveCredentials('admin', 'pw');

      await service.clearCredentials();

      // disconnect() clears the in-memory JWT separately; clearCredentials
      // only owns the secure-storage keys.
      expect(secureStore, isEmpty);
      expect(await BackendConnectionService().loadCredentials(), (null, null));
    });

    test('is a no-op when nothing is stored', () async {
      await BackendConnectionService().clearCredentials();
      expect(secureStore, isEmpty);
    });
  });
}
