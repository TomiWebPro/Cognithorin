/// Locks the Android platform half of "safe by default" (#358): a release
/// build must actually be able to reach a backend (INTERNET permission) but
/// must never put credentials on a cleartext connection, while debug builds
/// may talk to a local/LAN backend over HTTP for development. The Dart
/// transport guard in `api_client.dart` is the primary credential policy;
/// these platform rules are the last line of defence, so they are asserted
/// here instead of being trusted to a manual review of the XML.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _mainManifest = 'android/app/src/main/AndroidManifest.xml';
const _mainConfig = 'android/app/src/main/res/xml/network_security_config.xml';
const _debugConfig = 'android/app/src/debug/res/xml/network_security_config.xml';
const _gradle = 'android/app/build.gradle.kts';

String _read(String path) => File(path).readAsStringSync();

void main() {
  group('Android network security policy', () {
    test('INTERNET is granted in the main manifest, not only in debug', () {
      final manifest = _read(_mainManifest);
      expect(
        manifest,
        contains('android.permission.INTERNET'),
        reason: 'A release build with no INTERNET permission cannot reach '
            'any backend at all.',
      );
    });

    test('the application opts into a network security config', () {
      expect(
        _read(_mainManifest),
        contains('android:networkSecurityConfig="@xml/network_security_config"'),
      );
    });

    test('release config forbids cleartext traffic', () {
      final config = _read(_mainConfig);
      expect(config, contains('network-security-config'));
      expect(
        config,
        contains('cleartextTrafficPermitted="false"'),
        reason: 'Release must not send credentials or JWTs over plain HTTP.',
      );
    });

    test('only the debug overlay permits cleartext for local development', () {
      expect(
        _read(_debugConfig),
        contains('cleartextTrafficPermitted="true"'),
      );
    });

    test('release signing is documented as not production-ready', () {
      final gradle = _read(_gradle);
      expect(gradle, contains('signingConfigs.getByName("debug")'));
      expect(
        gradle.toLowerCase(),
        contains('security note'),
        reason: 'The debug-signing stopgap must carry an explicit warning.',
      );
    });
  });
}
