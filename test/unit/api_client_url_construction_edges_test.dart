import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_http.dart';

/// URL-construction corners the existing wire tests do not reach.
/// `api_client_test.dart` locks the single-trailing-slash case and
/// `api_client_wire_test.dart` locks "base with one trailing slash + leading
/// slash path = no duplicated slash". These lock the malformed-but-real inputs
/// around those edges, so a change to the string concatenation is forced to
/// update an assertion rather than silently altering which URL is hit.
void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
  });

  group('setBaseUrl trailing-slash normalization', () {
    test('strips exactly one trailing slash', () {
      client.setBaseUrl('http://backend.test:4464//');

      expect(client.baseUrl, 'http://backend.test:4464/');
    });

    test('a doubled slash in the base survives into the request path', () async {
      client.setBaseUrl('http://backend.test//');
      fake.jsonGet('//ping', {'ok': true});

      await withFakeHttp(fake, () => client.get('/ping'));

      // Only one slash is stripped, so the remaining one becomes part of the
      // path. The client really requests `http://backend.test//ping`.
      expect(fake.requests.single.url.toString(),
          'http://backend.test//ping');
      expect(fake.requests.single.url.path, '//ping');
    });
  });

  group('paths without a leading slash', () {
    test('on a port-bearing base, Uri.parse rejects the merged authority',
        () async {
      client.setBaseUrl('http://backend.test:4464');

      // `'$_baseUrl$path'` becomes `http://backend.test:4464agents`, which is
      // not a valid URI: the digits-and-letters suffix is an invalid port.
      await expectLater(
        withFakeHttp(fake, () => client.get('agents')),
        throwsA(isA<FormatException>()),
      );
    });

    test('on a portless base, the path is absorbed into the host', () async {
      client.setBaseUrl('http://backend.test');
      fake.jsonGet('', {'ok': true});

      await withFakeHttp(fake, () => client.get('agents'));

      // No slash to delimit the path, so `agents` is parsed as part of the
      // host and the request goes to a different (silently wrong) authority.
      expect(fake.requests.single.url.toString(),
          'http://backend.testagents');
      expect(fake.requests.single.url.host, 'backend.testagents');
      expect(fake.requests.single.url.path, '');
    });
  });
}
