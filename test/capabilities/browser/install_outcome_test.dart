import 'package:cognithor_frontend/capabilities/browser/install_outcome.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('InstallOutcome.fromRecord', () {
    AgentAppRecord record({required bool enabled}) => AgentAppRecord(
          agentId: 'a1',
          appId: 'weather',
          isEnabled: enabled,
        );

    test('an install response reporting enabled exposes the backend gap', () {
      final outcome = InstallOutcome.fromRecord(record(enabled: true));

      expect(outcome.autoEnabled, isTrue);
      expect(outcome.notice, InstallOutcome.autoEnableNotice);
      expect(outcome.notice, contains('enabled'));
      expect(outcome.notice, contains('install'));
    });

    test('an install response reporting disabled stays quiet', () {
      final outcome = InstallOutcome.fromRecord(record(enabled: false));

      expect(outcome.autoEnabled, isFalse);
      expect(outcome.notice, isNull);
    });

    test('the gap notice names no app id or stored value', () {
      final outcome = InstallOutcome.fromRecord(record(enabled: true));

      expect(outcome.notice, isNot(contains('weather')));
      expect(outcome.notice, isNot(contains('a1')));
    });
  });
}
