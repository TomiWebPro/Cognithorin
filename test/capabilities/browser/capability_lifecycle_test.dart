import 'package:cognithor_frontend/capabilities/browser/capability_lifecycle.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AppRecord app({bool available = true}) =>
      AppRecord(appId: 'weather', name: 'Weather', isAvailable: available);

  AgentAppRecord installation({bool enabled = false}) =>
      AgentAppRecord(agentId: 'a1', appId: 'weather', isEnabled: enabled);

  group('resolveCapabilityLifecycle', () {
    test('a catalog app with no installation is available and not installable '
        'actions stay hidden', () {
      final life = resolveCapabilityLifecycle(app(), null);

      expect(life.state, CapabilityLifecycleState.available);
      expect(life.label, 'Available');
      expect(life.canInstall, isTrue);
      expect(life.canEnable, isFalse);
      expect(life.canDisable, isFalse);
      expect(life.canConfigure, isFalse);
      expect(life.canUninstall, isFalse);
      expect(life.settingsInspectable, isFalse);
      expect(life.canToggle, isFalse);
    });

    test(
      'a disabled installation is installed-disabled and can be enabled',
      () {
        final life = resolveCapabilityLifecycle(app(), installation());

        expect(life.state, CapabilityLifecycleState.installedDisabled);
        expect(life.label, 'Installed, disabled');
        expect(life.canEnable, isTrue);
        expect(life.canDisable, isFalse);
        expect(life.canToggle, isTrue);
        expect(life.canConfigure, isTrue);
        expect(life.canUninstall, isTrue);
        expect(life.settingsInspectable, isTrue);
      },
    );

    test('installed-disabled explains what this backend really does to tabs', () {
      final life = resolveCapabilityLifecycle(app(), installation());

      // The capability API wants tabs archived on disable, but this backend
      // does not do that. The state must say so rather than claim the app is
      // wholly absent from the agent's context.
      expect(life.reason, contains(CapabilityLifecycle.disabledTabsNotice));
      expect(life.reason, contains('does not archive'));
      expect(life.reason, isNot(contains("absent from the agent's context")));
      // Settings remain readable in this state.
      expect(life.settingsInspectable, isTrue);
      expect(life.reason, contains('Settings stay inspectable'));
    });

    test('an enabled installation is enabled and can be disabled', () {
      final life = resolveCapabilityLifecycle(
        app(),
        installation(enabled: true),
      );

      expect(life.state, CapabilityLifecycleState.enabled);
      expect(life.label, 'Enabled');
      expect(life.canEnable, isFalse);
      expect(life.canDisable, isTrue);
      expect(life.canToggle, isTrue);
    });

    test(
      'an unavailable installation cannot be enabled but stays inspectable',
      () {
        final life = resolveCapabilityLifecycle(
          app(available: false),
          installation(),
        );

        expect(life.state, CapabilityLifecycleState.unavailable);
        expect(life.label, 'Unavailable');
        expect(life.reason, contains('cannot be enabled'));
        expect(life.installed, isTrue);
        expect(life.canInstall, isFalse);
        expect(life.canEnable, isFalse);
        expect(life.canToggle, isFalse);
        // Settings and history remain visible and actionable while unavailable.
        expect(life.canConfigure, isTrue);
        expect(life.canUninstall, isTrue);
        expect(life.settingsInspectable, isTrue);
      },
    );

    test('an already-enabled but unavailable app may only be disabled', () {
      final life = resolveCapabilityLifecycle(
        app(available: false),
        installation(enabled: true),
      );

      expect(life.state, CapabilityLifecycleState.unavailable);
      expect(life.enabled, isTrue);
      expect(life.canEnable, isFalse);
      expect(life.canDisable, isTrue);
      expect(life.canToggle, isTrue);
    });

    test('an unavailable catalog app cannot be installed', () {
      final life = resolveCapabilityLifecycle(app(available: false), null);

      expect(life.state, CapabilityLifecycleState.unavailable);
      expect(life.installed, isFalse);
      expect(life.canInstall, isFalse);
      expect(life.reason, contains('cannot be installed'));
      expect(life.settingsInspectable, isFalse);
    });
  });
}
