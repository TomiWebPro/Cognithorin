/// Locks the two backend-provided keyring identity fields on [SecurityTab].
/// `keyring_service_name` and `keyring_key_name` are the only response keys in
/// the settings area that no existing test ever supplies — the suite only ever
/// asserts the hardcoded 'Cognithor' / 'db_key' fallbacks. This batch asserts
/// the real values are surfaced verbatim, and that each `??` fallback is
/// evaluated independently when only one key is present.
///
/// A hand fake stands in for SettingsService, so no HTTP, storage or platform
/// channel is touched.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/settings_service.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:cognithor_frontend/settings/tabs/security_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _KeyringSettingsService extends SettingsService {
  _KeyringSettingsService(super.client, this.payload);

  final Map<String, dynamic> payload;

  @override
  Future<Map<String, dynamic>> getSecuritySettings() async =>
      Map<String, dynamic>.from(payload);
}

void main() {
  late ApiClient apiClient;

  setUp(() {
    apiClient = ApiClient();
    apiClient.setToken('jwt');
  });

  String statusValue(WidgetTester tester, String label) {
    final row = find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate(
        (w) => w is Row && w.mainAxisAlignment == MainAxisAlignment.spaceBetween,
      ),
    );
    return tester
        .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
        .last
        .data!;
  }

  Future<void> pumpKeyringCard(
    WidgetTester tester, {
    required Map<String, dynamic> payload,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SecurityTab(
            settingsService: _KeyringSettingsService(apiClient, payload),
            apiClient: apiClient,
            backendService: BackendConnectionService(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('Keyring Management'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
  }

  testWidgets('backend keyring service and key names are shown verbatim',
      (tester) async {
    await pumpKeyringCard(
      tester,
      payload: <String, dynamic>{
        'keyring_available': true,
        'keyring_service_name': 'vault-svc',
        'keyring_key_name': 'db-master',
      },
    );

    expect(statusValue(tester, 'Keyring Available'), 'Yes');
    expect(statusValue(tester, 'Service Name'), 'vault-svc');
    expect(statusValue(tester, 'Key Name'), 'db-master');
    expect(find.text('Cognithor'), findsNothing);
    expect(find.text('db_key'), findsNothing);
  });

  testWidgets('each name falls back independently when the backend omits it',
      (tester) async {
    await pumpKeyringCard(
      tester,
      payload: <String, dynamic>{
        'keyring_available': true,
        'keyring_service_name': '' // present but empty is used as-is
      },
    );

    expect(statusValue(tester, 'Service Name'), '');
    // Only the missing key uses its fallback.
    expect(statusValue(tester, 'Key Name'), 'db_key');
  });
}
