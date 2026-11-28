/// The transport guard decides which host may receive a plaintext credential by
/// inspecting the *initial* request URI. That decision is worthless if the
/// underlying HTTP client then follows a 3xx and re-sends the POST body to a
/// host the guard never inspected — a compromised LAN backend (or an on-path
/// device on a cleartext LAN link) could redirect `POST /token` to a public host
/// and harvest the username/password.
///
/// These tests pin that credential-bearing verbs disable redirect following on
/// the actual outgoing request, while ordinary authenticated verbs keep the
/// platform default. All HTTP is hermetic ([FakeHttp]); no socket is opened.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
    fake.jsonPost('/token', {'access_token': 'jwt'});
    fake.jsonGet('/plain', const <String, dynamic>{});
  });

  test('postRaw does not allow a redirect to re-send the password', () async {
    await withFakeHttp(
      fake,
      () => client.postRaw('/token', body: {
        'username': 'admin',
        'password': 's3cret',
      }),
    );

    final request = fake.requests.single;
    expect(
      request.followRedirects,
      isFalse,
      reason: 'A redirect could deliver the plaintext password to an '
          'unapproved host that the credential guard never checked',
    );
  });

  test('postForm does not allow a redirect to re-send the password', () async {
    await withFakeHttp(
      fake,
      () => client.postForm('/token', fields: {
        'username': 'admin',
        'password': 's3cret',
      }),
    );

    final request = fake.requests.single;
    expect(request.followRedirects, isFalse);
  });

  test('generic post() to /token does not allow a redirect to re-send the '
      'password', () async {
    // post() is an encryption-excluded tier at /token, so it carries a *plain*
    // username/password just like postRaw/postForm. The initial-URI guard alone
    // is not enough: package:http follows 3xx by default and re-sends the POST
    // body on 307/308, so a redirect could deliver the plaintext credential to
    // a host the guard never inspected. It must use the redirect-pinned sender.
    await withFakeHttp(
      fake,
      () => client.post('/token', body: {
        'username': 'admin',
        'password': 's3cret',
      }),
    );

    final request = fake.requests.single;
    expect(
      request.followRedirects,
      isFalse,
      reason: 'A 307/308 must not re-send the plaintext password to an '
          'unapproved host that the credential guard never checked',
    );
    expect(request.maxRedirects, 0);
  });

  test('the credential body is still sent intact with redirects disabled',
      () async {
    await withFakeHttp(
      fake,
      () => client.postRaw('/token', body: {
        'username': 'admin',
        'password': 's3cret',
      }),
    );

    final request = fake.requests.single as http.Request;
    expect(request.method, 'POST');
    expect(request.url.toString(), 'http://localhost:8000/token');
    expect(request.headers['Content-Type'], 'application/json');
    expect(request.body, contains('s3cret'));
  });

  test('ordinary authenticated verbs keep redirect following enabled',
      () async {
    client.setToken('jwt');
    await withFakeHttp(fake, () => client.get('/plain'));

    final request = fake.requests.single;
    expect(
      request.followRedirects,
      isTrue,
      reason: 'Only the credential tier is hardened; other verbs must not '
          'change their transport behaviour',
    );
  });

  test('a generic post() to a non-credential path keeps redirects enabled',
      () async {
    fake.jsonPost('/plain', const <String, dynamic>{});
    await withFakeHttp(
      fake,
      () => client.post('/plain', body: {'k': 'v'}),
    );

    final request = fake.requests.single;
    expect(
      request.followRedirects,
      isTrue,
      reason: 'Only the credential-bearing /token tier is hardened',
    );
  });
}
