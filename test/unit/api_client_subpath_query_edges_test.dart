/// URL-construction rules the existing wire/edge tests do not reach:
///   * a base URL with a path prefix (subpath / reverse-proxy deployment) —
///     every URL test so far uses a bare host[:port];
///   * reserved-character and multibyte query values on a direct client call —
///     escaping is otherwise only asserted indirectly through StatsService;
///   * a query already embedded in the path is replaced, not merged, by
///     `Uri.replace(queryParameters:)`, which is the construction the client
///     actually uses.
///
/// All of these lock real, intentional behaviour of the string-to-Uri pipeline.
/// No socket is opened (FakeHttp), so the tests stay fast and hermetic.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
  });

  group('a path-prefixed base URL', () {
    test('strips one trailing slash and prefixes every verb path', () async {
      client.setBaseUrl('http://host.test:4464/api/v1/');
      expect(client.baseUrl, 'http://host.test:4464/api/v1');

      fake.jsonGet('/api/v1/agents', []);
      await withFakeHttp(fake, () => client.getList('/agents'));

      final url = fake.requests.single.url;
      expect(url.path, '/api/v1/agents');
      expect(url.toString(), 'http://host.test:4464/api/v1/agents');
    });

    test('is preserved when query parameters are attached', () async {
      client.setBaseUrl('http://host.test:4464/api/v1');
      fake.jsonGet('/api/v1/agents', []);

      await withFakeHttp(
          fake, () => client.getList('/agents', queryParams: {'limit': '5'}));

      final url = fake.requests.single.url;
      expect(url.path, '/api/v1/agents');
      expect(url.queryParameters, {'limit': '5'});
    });
  });

  group('direct-client query parameter encoding', () {
    test('reserved characters are escaped and round-trip via queryParameters',
        () async {
      fake.jsonGet('/search', {'ok': true});

      await withFakeHttp(fake, () => client.get('/search', queryParams: {
        'q': 'a&b=c#d%e',
        'u': '漢字',
      }));

      final url = fake.requests.single.url;
      expect(url.queryParameters, {'q': 'a&b=c#d%e', 'u': '漢字'});
      expect(url.toString(), contains('q=a%26b%3Dc%23d%25e'));
      expect(url.toString(), contains('u=%E6%BC%A2%E5%AD%97'));
    });

    test('getList uses the same query encoding', () async {
      fake.jsonGet('/search', []);
      await withFakeHttp(fake, () => client.getList('/search', queryParams: {
        'tag': 'a&b',
      }));

      expect(fake.requests.single.url.queryParameters, {'tag': 'a&b'});
    });

    test('a query already in the path is replaced, not merged', () async {
      fake.jsonGet('/search', {'ok': true});

      await withFakeHttp(
          fake, () => client.get('/search?x=1', queryParams: {'y': '2'}));

      final url = fake.requests.single.url;
      expect(url.path, '/search');
      expect(url.queryParameters, {'y': '2'});
    });
  });
}
