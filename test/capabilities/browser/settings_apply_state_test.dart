/// A disabled capability's settings are stored and editable but do not apply.
/// The backend exposes only `is_enabled` — no per-field apply timing — so the
/// browser may state that one truth and must name the gap instead of inventing
/// an apply verdict. These tests pin that line: no app-specific rule, no stored
/// value read or echoed, and no claim about fields the backend cannot report.
library;

import 'package:cognithor_frontend/capabilities/browser/capability_lifecycle.dart';
import 'package:cognithor_frontend/capabilities/browser/settings_apply_state.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AppRecord app({bool available = true}) =>
      AppRecord(appId: 'weather', name: 'Weather', isAvailable: available);

  AgentAppRecord installation({bool enabled = false, String? config}) =>
      AgentAppRecord(
        agentId: 'a1',
        appId: 'weather',
        isEnabled: enabled,
        config: config,
      );

  group('inspectSettingsApplyState', () {
    test('an installed-disabled capability has inactive settings with its '
        'lifecycle reason', () {
      final life = resolveCapabilityLifecycle(app(), installation());
      final state = inspectSettingsApplyState(life);

      expect(state.inactive, isTrue);
      expect(state.reason, life.reason);
      expect(state.reason, contains('disabled'));
      expect(state.canEnable, isTrue);
      expect(state.notice, SettingsApplyState.inactiveNotice);
      // Stored values are never part of the observation.
      expect(state.reason, isNot(contains('api_key')));
    });

    test('an enabled capability is not inactive', () {
      final state = inspectSettingsApplyState(
        resolveCapabilityLifecycle(app(), installation(enabled: true)),
      );

      expect(state.inactive, isFalse);
      expect(state.reason, isEmpty);
    });

    test('an available (not installed) capability is not inactive', () {
      final state = inspectSettingsApplyState(
        resolveCapabilityLifecycle(app(), null),
      );

      expect(state.inactive, isFalse);
    });

    test('an unavailable disabled row is inactive and never suggests enable', () {
      final state = inspectSettingsApplyState(
        resolveCapabilityLifecycle(app(available: false), installation()),
      );

      expect(state.inactive, isTrue);
      expect(state.canEnable, isFalse);
      expect(state.notice, SettingsApplyState.cannotEnableNotice);
      expect(state.notice, isNot(contains('Enable it')));
    });

    test('an unavailable capability with a stale enabled flag is inactive and '
        'never claims its settings apply', () {
      // The backend's enabled list filters only on is_enabled, so an app whose
      // registry flag was turned off can still be returned as enabled. Its
      // Configure form must say the settings are kept but do not apply.
      final life = resolveCapabilityLifecycle(
        app(available: false),
        installation(enabled: true),
      );
      final state = inspectSettingsApplyState(life);

      expect(life.state, CapabilityLifecycleState.unavailable);
      expect(life.enabled, isTrue);
      expect(state.inactive, isTrue);
      expect(state.unavailableWhileEnabled, isTrue);
      expect(state.reason, life.reason);
      expect(state.canEnable, isFalse);
      expect(state.notice, SettingsApplyState.unavailableNotice);
      expect(state.notice, isNot(contains('Enable it')));
    });

    test('a source-missing installation carries its real cause, not an enable '
        'hint', () {
      // No source means no manifest and no live state to reason about; the
      // browser does not offer Configure here, but the pure observation must
      // still avoid suggesting an enable that cannot work.
      final state = inspectSettingsApplyState(
        CapabilityLifecycle.sourceMissing(installation()),
      );

      expect(state.inactive, isTrue);
      expect(state.reason, contains('source is missing'));
      expect(state.canEnable, isFalse);
      expect(state.notice, isNot(contains('Enable it')));
    });

    test('the notice wording names the gap instead of a fake apply timing', () {
      expect(SettingsApplyState.inactiveNotice, contains('stored and editable'));
      expect(SettingsApplyState.inactiveNotice, contains('do not apply'));
      expect(SettingsApplyState.applyTimingGap,
          contains('does not declare per-field apply timing'));
      expect(SettingsApplyState.active.inactive, isFalse);
    });
  });
}
