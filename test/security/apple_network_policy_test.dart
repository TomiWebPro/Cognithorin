/// Locks the Apple platform half of "safe by default" (#358). The Dart
/// transport guard in `api_client.dart` is the primary credential policy; these
/// OS-level settings are the last line of defence and are asserted here instead
/// of being trusted to a manual review of the plist/entitlement XML.
///
/// iOS keeps App Transport Security enforced for the internet (no
/// `NSAllowsArbitraryLoads`) and grants only a scoped local-network exception
/// so a developer can reach a local/LAN backend. iOS 14+ separately requires a
/// purpose string for that local-network access, or the system prompt has
/// nothing to show and the LAN backend is unreachable. macOS grants the sandboxed app
/// the outbound `network.client` entitlement it needs to reach any backend at
/// all in both debug and release, without granting extra server privileges.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _iosPlist = 'ios/Runner/Info.plist';
const _macosDebug = 'macos/Runner/DebugProfile.entitlements';
const _macosRelease = 'macos/Runner/Release.entitlements';

String _read(String path) => File(path).readAsStringSync();

/// True when [key] is immediately followed by `<true/>` in property-list XML.
/// Key/value adjacency (rather than a bare `contains`) stops a commented-out
/// or documentation-only mention from satisfying the assertion.
bool _keyIsTrue(String content, String key) =>
    RegExp('<key>$key</key>\\s*<true\\s*/>').hasMatch(content);

/// The `<string>` value immediately following [key] in property-list XML, or
/// `null` when the key is absent. Requires the value to be adjacent so a
/// comment mentioning the key cannot satisfy the assertion.
String? _stringFor(String content, String key) => RegExp(
      '<key>$key</key>\\s*<string>([^<]*)</string>',
    ).firstMatch(content)?.group(1);

void main() {
  group('iOS App Transport Security', () {
    late String plist;

    setUp(() => plist = _read(_iosPlist));

    test('an explicit ATS policy is declared', () {
      expect(
        plist,
        contains('<key>NSAppTransportSecurity</key>'),
        reason: 'The transport boundary must be an explicit, reviewable '
            'policy rather than an implicit default.',
      );
    });

    test('cleartext to the local network is permitted for development', () {
      expect(
        _keyIsTrue(plist, 'NSAllowsLocalNetworking'),
        isTrue,
        reason: 'A developer must be able to reach a loopback/LAN backend '
            'over HTTP while ATS stays on for the internet.',
      );
    });

    test('local network access has a real purpose string for the iOS prompt',
        () {
      final description = _stringFor(plist, 'NSLocalNetworkUsageDescription');
      expect(
        description,
        isNotNull,
        reason: 'iOS 14+ requires a purpose string before an app may access '
            'devices on the local network. Without it the system prompt has '
            'no text and access to a LAN backend can be denied, making the '
            'in-app cleartext opt-in unusable.',
      );
      final text = description!.toLowerCase();
      expect(text.trim(), isNotEmpty);
      expect(text, contains('local network'));
      expect(text, contains('backend'));
    });

    test('ATS is never globally disabled for arbitrary hosts', () {
      expect(
        _keyIsTrue(plist, 'NSAllowsArbitraryLoads'),
        isFalse,
        reason: 'Allowing arbitrary loads would let credentials travel over '
            'cleartext HTTP to any public host, defeating the Dart guard.',
      );
      expect(
        plist,
        isNot(contains('<key>NSAllowsArbitraryLoads</key>')),
        reason: 'Do not even declare the global opt-out: leave ATS enforced.',
      );
    });
  });

  group('macOS network entitlements', () {
    test('the sandboxed release app can make outbound connections', () {
      final release = _read(_macosRelease);
      expect(_keyIsTrue(release, 'com.apple.security.app-sandbox'), isTrue);
      expect(
        _keyIsTrue(release, 'com.apple.security.network.client'),
        isTrue,
        reason: 'Without network.client the sandboxed release build cannot '
            'reach the backend at all (the macOS counterpart of INTERNET).',
      );
    });

    test('debug/profile builds can also reach a local backend', () {
      expect(
        _keyIsTrue(_read(_macosDebug), 'com.apple.security.network.client'),
        isTrue,
      );
    });

    test('no variant is granted the unnecessary server entitlement gratuitously',
        () {
      // The release build only connects outward; it must not listen. Debug may
      // keep the pre-existing server entitlement for local tooling, so only
      // assert that release does not add it.
      expect(
        _keyIsTrue(_read(_macosRelease), 'com.apple.security.network.server'),
        isFalse,
      );
    });
  });
}
