import 'package:cognithor_frontend/capabilities/browser/capability_lifecycle.dart';
import 'package:cognithor_frontend/capabilities/browser/missing_sources.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AppRecord catalogApp(String id, {bool available = true}) =>
      AppRecord(appId: id, name: id, isAvailable: available);

  AgentAppRecord install(String agentId, String appId,
          {bool enabled = false, String? config}) =>
      AgentAppRecord(
        agentId: agentId,
        appId: appId,
        isEnabled: enabled,
        config: config,
      );

  group('findMissingSourceInstallations', () {
    test('an installation with no catalog row is surfaced as source missing', () {
      final found = findMissingSourceInstallations(
        [catalogApp('weather')],
        {'a1': [install('a1', 'gone')]},
      );

      expect(found, hasLength(1));
      expect(found.single.agentId, 'a1');
      expect(found.single.installation.appId, 'gone');
      expect(found.single.lifecycle.state,
          CapabilityLifecycleState.unavailable);
      expect(found.single.lifecycle.label, 'Unavailable');
    });

    test('a catalog row with is_available=false is not treated as missing', () {
      final found = findMissingSourceInstallations(
        [catalogApp('weather', available: false)],
        {'a1': [install('a1', 'weather')]},
      );

      // The normal catalog lifecycle renders unavailable registry rows; only
      // rows absent from the catalog belong in this view.
      expect(found, isEmpty);
    });

    test('known catalog rows are ignored across every agent', () {
      final found = findMissingSourceInstallations(
        [catalogApp('weather'), catalogApp('notes')],
        {
          'a1': [install('a1', 'weather'), install('a1', 'gone')],
          'a2': [install('a2', 'notes')],
        },
      );

      expect(found, hasLength(1));
      expect(found.single.agentId, 'a1');
      expect(found.single.installation.appId, 'gone');
    });
  });

  group('CapabilityLifecycle.sourceMissing', () {
    test('enable and configure are withheld but uninstall still works', () {
      final life = CapabilityLifecycle.sourceMissing(install('a1', 'gone'));

      expect(life.state, CapabilityLifecycleState.unavailable);
      expect(life.available, isFalse);
      expect(life.canInstall, isFalse);
      expect(life.canEnable, isFalse);
      expect(life.canDisable, isFalse);
      expect(life.canToggle, isFalse);
      expect(life.canConfigure, isFalse);
      expect(life.canUninstall, isTrue);
      expect(life.settingsInspectable, isFalse);
      expect(life.reason, contains('cannot be enabled or configured'));
      expect(life.reason, contains('settings cannot be inspected'));
    });

    test('an installed-but-enabled missing source may still be disabled', () {
      final life = CapabilityLifecycle.sourceMissing(
        install('a1', 'gone', enabled: true),
      );

      expect(life.enabled, isTrue);
      expect(life.canDisable, isTrue);
      expect(life.canToggle, isTrue);
      expect(life.canEnable, isFalse);
    });

    test('stored config presence is read truthfully, values are never exposed',
        () {
      final withConfig = MissingSourceInstallation(
        agentId: 'a1',
        installation: AgentAppRecord(
          agentId: 'a1',
          appId: 'gone',
          config: '{"api_key":"secret"}',
        ),
        lifecycle: CapabilityLifecycle.sourceMissing(
          AgentAppRecord(agentId: 'a1', appId: 'gone'),
        ),
      );
      final withoutConfig = MissingSourceInstallation(
        agentId: 'a1',
        installation: AgentAppRecord(agentId: 'a1', appId: 'gone'),
        lifecycle: CapabilityLifecycle.sourceMissing(
          AgentAppRecord(agentId: 'a1', appId: 'gone'),
        ),
      );

      expect(withConfig.hasStoredConfig, isTrue);
      expect(withoutConfig.hasStoredConfig, isFalse);
      // The only config text a client may show is the honest notice, never the
      // stored value itself.
      expect(MissingSourceInstallation.configNotice,
          isNot(contains('secret')));
    });
  });
}
