import 'package:cognithor_frontend/capabilities/browser/uninstall_impact.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AgentAppRecord installation({String? config}) => AgentAppRecord(
        agentId: 'a1',
        appId: 'weather',
        config: config,
      );

  TabRecord tab(String appId, String id) =>
      TabRecord(tabId: id, appId: appId);

  group('describeUninstallImpact', () {
    test('counts only tabs belonging to the uninstalled app', () {
      final impact = describeUninstallImpact(
        'weather',
        installation(),
        tabs: [
          tab('weather', 't1'),
          tab('other', 't2'),
          tab('weather', 't3'),
        ],
      );

      expect(impact.tabsRead, isTrue);
      expect(impact.tabCount, 2);
      expect(impact.hasOpenTabs, isTrue);
      expect(impact.summary, contains('2 open tabs for this app'));
    });

    test('reads the stored configuration defensively', () {
      final withConfig = describeUninstallImpact(
        'weather',
        installation(config: '{"api_key":"x"}'),
        tabs: const <TabRecord>[],
      );
      final emptyConfig = describeUninstallImpact(
        'weather',
        installation(config: ''),
        tabs: const <TabRecord>[],
      );

      expect(withConfig.hasConfiguration, isTrue);
      expect(withConfig.summary, contains('configuration will be removed'));
      expect(emptyConfig.hasConfiguration, isFalse);
      expect(emptyConfig.summary, contains('no configuration is stored'));
    });

    test('a failed tab read reports an unknown count, never a false zero', () {
      final impact = describeUninstallImpact(
        'weather',
        installation(),
        tabs: null,
      );

      expect(impact.tabsRead, isFalse);
      expect(impact.hasOpenTabs, isFalse);
      expect(impact.summary, contains('could not be checked'));
      expect(impact.summary, isNot(contains('No open tabs')));
    });

    test('one tab is described in the singular and zero tabs explicitly', () {
      final one = describeUninstallImpact(
        'weather',
        installation(),
        tabs: [tab('weather', 't1')],
      );
      final none = describeUninstallImpact(
        'weather',
        installation(),
        tabs: const <TabRecord>[],
      );

      expect(one.summary, contains('1 open tab for this app'));
      expect(one.summary, isNot(contains('2 open tabs')));
      expect(none.summary, contains('No open tabs for this app'));
      expect(none.hasOpenTabs, isFalse);
    });

    test('retention notice states the backend gap instead of offering a dead '
        'choice', () {
      expect(UninstallImpact.retentionNotice, contains('no retention choice'));
      expect(UninstallImpact.retentionNotice, contains('cannot be kept'));
    });
  });
}
