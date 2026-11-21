/// Hermetic wire-contract edges for [AppService] install/config requests that
/// the CRUD tests stop short of asserting. `service_crud_test.dart` checks the
/// happy install path with a supplied config and a flat `setAppConfig` value,
/// but never pins the exact JSON the app sends for the other real call shapes:
///   * an omitted config is serialised as an explicit JSON `null` (the key is
///     always present, not dropped);
///   * an empty config string is sent verbatim — distinct from null/omitted;
///   * a minimal server echo still yields a usable `AgentAppRecord` with the
///     documented defaults, which the AppsTab install flow relies on;
///   * `setAppConfig` wraps a nested config map verbatim under `config`;
///   * `AuthService.login` posts the exact credential JSON with no bearer;
///   * `StatsService` percent-encodes reserved characters in query values.
///
/// All traffic goes through [FakeHttp] in an `http.runWithClient` zone, so no
/// socket, plugin channel or real timer is touched.
library;

import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/app_service.dart';
import 'package:cognithor_frontend/services/api_service/auth_service.dart';
import 'package:cognithor_frontend/services/api_service/stats_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient client;
  late AppService service;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
    service = AppService(client);
  });

  /// Decoded JSON body of the only request the fake saw.
  Map<String, dynamic> onlyBody() =>
      jsonDecode((fake.requests.single as http.Request).body)
          as Map<String, dynamic>;

  group('AppService.installApp config serialization', () {
    test('an omitted config is sent as an explicit JSON null', () async {
      fake.jsonPost('/agents/a1/apps', {
        'id': 1,
        'agent_id': 'a1',
        'app_id': 'notes',
        'is_enabled': true,
      });

      final row = await withFakeHttp(
        fake,
        () => service.installApp('a1', 'notes'),
      );

      expect(fake.requests.single.method, 'POST');
      expect(fake.requests.single.url.path, '/agents/a1/apps');
      // The backend always receives both keys; `config` is an explicit null
      // rather than an omitted field, which is a distinct wire value.
      expect(onlyBody(), {'app_id': 'notes', 'config': null});
      expect(row.id, 1);
      expect(row.appId, 'notes');
      expect(row.isEnabled, isTrue);
    });

    test(
      'an empty config string is sent verbatim, not omitted or nulled',
      () async {
        fake.jsonPost('/agents/a1/apps', {'agent_id': 'a1', 'app_id': 'notes'});

        await withFakeHttp(
          fake,
          () => service.installApp('a1', 'notes', config: ''),
        );

        expect(onlyBody(), {'app_id': 'notes', 'config': ''});
      },
    );

    test(
      'a minimal server echo is parsed with AgentAppRecord defaults',
      () async {
        // The backend may echo only the two identifiers. The service must still
        // return a usable record: is_enabled defaults true, and id/config/
        // timestamps stay null — the contract AppsTab's install flow relies on.
        fake.jsonPost('/agents/a1/apps', {'agent_id': 'a1', 'app_id': 'notes'});

        final row = await withFakeHttp(
          fake,
          () => service.installApp('a1', 'notes', config: '{"tz":"UTC"}'),
        );

        expect(row.id, isNull);
        expect(row.agentId, 'a1');
        expect(row.appId, 'notes');
        expect(row.isEnabled, isTrue);
        expect(row.config, isNull);
        expect(row.installedAt, isNull);
        expect(row.updatedAt, isNull);
      },
    );
  });

  group('AppService.setAppConfig body wrapping', () {
    test(
      'a nested config map is wrapped verbatim under the config key',
      () async {
        const config = <String, dynamic>{
          'retries': 3,
          'verbose': true,
          'headers': {'X-Key': 'abc'},
        };
        fake.jsonPut('/agents/a1/apps/notes/config', {
          'agent_id': 'a1',
          'app_id': 'notes',
          'config': jsonEncode(config),
        });

        final row = await withFakeHttp(
          fake,
          () => service.setAppConfig('a1', 'notes', config),
        );

        expect(fake.requests.single.method, 'PUT');
        expect(fake.requests.single.url.path, '/agents/a1/apps/notes/config');
        final body = onlyBody();
        expect(body.keys, {'config'});
        expect(body['config'], config);
        expect(row.appId, 'notes');
      },
    );
  });

  group('AuthService login request body', () {
    test('posts credentials as exact JSON with no bearer header', () async {
      fake.jsonPost('/token', {'access_token': 'jwt-ok'});
      final auth = AuthService(client);

      final ok = await withFakeHttp(fake, () => auth.login('admin', 'pw'));

      expect(ok, isTrue);
      final request = fake.requests.single as http.Request;
      expect(request.method, 'POST');
      expect(request.url.path, '/token');
      // The existing URL test only checks that no Authorization header is
      // present; pin the actual body so a form-encoding regression is caught.
      expect(jsonDecode(request.body), {'username': 'admin', 'password': 'pw'});
      expect(request.headers['Content-Type'], 'application/json');
      expect(request.headers.containsKey('Authorization'), isFalse);
    });
  });

  group('StatsService query value encoding', () {
    test(
      'reserved characters in periods and agent ids are percent-encoded',
      () async {
        fake.jsonGet('/stats/tokens', {});
        final stats = StatsService(client);

        await withFakeHttp(
          fake,
          () => stats.getTokenUsage(periods: ['1h', '24 h'], agentId: 'a/b c'),
        );

        final url = fake.requests.single.url;
        expect(url.path, '/stats/tokens');
        // Logical values round-trip unchanged for the backend...
        expect(url.queryParameters, {
          'periods': '1h,24 h',
          'agent_id': 'a/b c',
        });
        // ...and the wire form is properly escaped (commas, slashes and spaces).
        expect(url.toString(), contains('periods=1h%2C24+h'));
        expect(url.toString(), contains('agent_id=a%2Fb+c'));
      },
    );
  });
}
