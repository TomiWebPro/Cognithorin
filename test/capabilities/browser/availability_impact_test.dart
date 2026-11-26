import 'package:cognithor_frontend/capabilities/browser/availability_impact.dart';
import 'package:cognithor_frontend/capabilities/browser/capability_lifecycle.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AvailabilityImpact', () {
    test('an available flag states what clearing it does to every agent', () {
      const impact = AvailabilityImpact(available: true);

      expect(impact.notice, AvailabilityImpact.withdrawNotice);
      expect(impact.notice, contains('unavailable for every agent'));
      expect(impact.notice, contains('history remain inspectable'));
      expect(impact.notice, contains('cannot be enabled'));
    });

    test('an unavailable flag states that restoring it is not enabling', () {
      const impact = AvailabilityImpact(available: false);

      expect(impact.notice, AvailabilityImpact.restoreNotice);
      expect(impact.notice, contains('installable again'));
      expect(impact.notice, contains('enabling is still a separate action'));
    });

    test('the backend gap reuses the shared lifecycle caveat verbatim', () {
      expect(
        AvailabilityImpact.backendGap,
        CapabilityLifecycle.disabledTabsNotice,
      );
      expect(AvailabilityImpact.backendGap, contains('does not archive open tabs'));
    });

    test('neither notice names an app id or a stored value', () {
      for (final notice in [
        AvailabilityImpact.withdrawNotice,
        AvailabilityImpact.restoreNotice,
      ]) {
        expect(notice, isNot(contains('agent_')));
        expect(notice, isNot(contains('weather')));
        expect(notice, isNot(contains('{')));
      }
    });
  });
}
