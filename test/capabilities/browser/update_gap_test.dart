/// The capability API asks for an `updating` state and a reconcile flow, but
/// this backend has no migration, descriptor revision or revalidation. These
/// tests pin the honest observation the browser renders instead: a count of
/// installations with stored settings, a verdict-free summary, and an
/// explanation of why no Update/Reconcile action is offered. No value is echoed.
library;

import 'package:cognithor_frontend/capabilities/browser/update_gap.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AgentAppRecord installation({String? config}) => AgentAppRecord(
        agentId: 'a1',
        appId: 'weather',
        config: config,
      );

  group('inspectUpdateGap', () {
    test('counts only installations that carry a stored configuration', () {
      final gap = inspectUpdateGap([
        installation(config: '{"key":"value"}'),
        installation(config: '{}'),
        installation(config: ''),
        installation(),
      ]);

      // An empty string is not a stored configuration; the secret value is
      // never part of the result.
      expect(gap.installationsWithConfig, 2);
      expect(gap.hasStoredSettings, isTrue);
      expect(gap.summary, isNot(contains('value')));
    });

    test('no stored settings is stated without claiming an update happened', () {
      final gap = inspectUpdateGap([installation(), installation(config: '')]);

      expect(gap.installationsWithConfig, 0);
      expect(gap.hasStoredSettings, isFalse);
      expect(gap.summary, contains('No stored settings are in scope'));
      expect(gap.summary, isNot(contains('up to date')));
    });

    test('summary is singular for one installation and plural for many', () {
      final one = inspectUpdateGap([installation(config: '{"k":1}')]);
      final many = inspectUpdateGap([
        installation(config: '{"k":1}'),
        installation(config: '{"k":2}'),
      ]);

      expect(one.summary, contains('1 installed capability has'));
      expect(many.summary, contains('2 installed capabilities have'));
      expect(one.summary, contains('leave unreconciled'));
    });

    test('explanation names the backend gap instead of a dead control', () {
      expect(UpdateGap.label, contains('not reconciled'));
      expect(UpdateGap.explanation, contains('does not migrate stored settings'));
      expect(UpdateGap.explanation, contains('no Update or Reconcile control'));
    });

    test('an empty installation set is handled', () {
      final gap = inspectUpdateGap(const <AgentAppRecord>[]);

      expect(gap.installationsWithConfig, 0);
      expect(gap.summary, contains('No stored settings are in scope'));
    });
  });
}
