/// The `ApiClient` credential tier pins `followRedirects = false`, but the
/// connection service posts `POST /token` directly with a candidate base URL
/// that may differ from the committed client (staged login, silent recovery).
/// Its transport guard checks only the *initial* URI, so a redirect-following
/// `http.post` would let a compromised/cleartext backend re-send the username
/// and password on a 307/308 to a public host the guard never inspected.
///
/// These tests pin that both direct credential paths disable redirect following
/// while still sending the credential body intact. All HTTP is hermetic
/// ([FakeHttp]) and credential storage is in-memory; no socket or platform
/// channel is used.
library;

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';
import '../helpers/notify_gate.dart';

class _TestBackendService extends BackendConnectionService {
  final Map<String, String> store = {};

  @override
  Future<void> saveCredentials(String username, String password) async {
    store['username'] = username;
    store['password'] = password;
  }

  @override
  Future<(String?, String?)> loadCredentials() async =>
      (store['username'], store['password']);

  @override
  Future<void> clearCredentials() async => store.clear();
}

const _rootBody = <String, dynamic>{
  'message': 'Cognithor backend',
  'status': 'ok',
  'version': '2.0.0',
  'timestamp': '2026-11-26T00:00:00Z',
};

void main() {
  late FakeHttp fake;
  late _TestBackendService service;

  setUp(() {
    fake = FakeHttp();
    service = _TestBackendService();
    fake.jsonGet('', _rootBody);
    fake.jsonPost('/token', {'access_token': 'jwt'});
    fake.jsonGet('/users/me', {'username': 'admin'});
  });

  http.BaseRequest tokenPost() => fake.requests.firstWhere(
        (r) => r.method == 'POST' && r.url.path == '/token',
      );

  test('the staged login POST /token cannot redirect the credentials away',
      () async {
    await withFakeHttp(fake, () => service.tryConnect('http://localhost:4464'));
    final token = await withFakeHttp(
      fake,
      () => service.login('admin', 's3cret'),
    );
    expect(token, 'jwt');

    final request = tokenPost() as http.Request;
    expect(
      request.followRedirects,
      isFalse,
      reason: 'A 307/308 must not re-send the plaintext password to a host '
          'the credential guard never inspected',
    );
    expect(request.maxRedirects, 0);
    expect(request.method, 'POST');
    expect(request.headers['Content-Type'], 'application/json');
    expect(request.body, contains('s3cret'));
  });

  test('the silent recovery POST /token cannot redirect the credentials away',
      () async {
    await service.saveCredentials('admin', 's3cret');
    await withFakeHttp(fake, () => service.tryConnect('http://localhost:4464'));

    final api = ApiClient();
    api.setBaseUrl('http://localhost:4464');
    // Set the token before attaching the client so the service's cached token
    // stays null and the 401 is treated as a recoverable session loss.
    api.setToken('old-jwt');
    service.setApiClient(api);

    final done = waitForNotifier(
      service,
      () => service.status == ConnectionStatus.connected,
    );
    withFakeHttp(fake, () => api.onUnauthorized!.call('', null));
    await done;

    final request = tokenPost() as http.Request;
    expect(request.followRedirects, isFalse);
    expect(request.maxRedirects, 0);
    expect(request.body, contains('s3cret'));
  });
}
