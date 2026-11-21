import 'dart:async';
import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/cancel_token.dart';
import 'package:cognithor_frontend/services/encryption_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Builds a raw streamed response so tests can control status, reason phrase
/// and headers (FakeHttp.json always sets a JSON content type).
http.StreamedResponse rawResponse(
  int status,
  Object body, {
  String? reasonPhrase,
  Map<String, String> headers = const {'content-type': 'application/json'},
}) {
  final bytes = utf8.encode(body is String ? body : jsonEncode(body));
  return http.StreamedResponse(
    http.ByteStream.fromBytes(bytes),
    status,
    headers: headers,
    reasonPhrase: reasonPhrase,
  );
}

void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient();
  });

  http.Request lastRequest() => fake.requests.last as http.Request;
  Map<String, dynamic> lastBody() =>
      jsonDecode(lastRequest().body) as Map<String, dynamic>;

  group('URL and query building', () {
    test('get encodes query parameters into the request URL', () async {
      fake.jsonGet('/search', {});

      await withFakeHttp(
        fake,
        () => client.get('/search', queryParams: {
          'q': 'coffee beans',
          'page': '2',
        }),
      );

      final url = fake.requests.single.url;
      expect(url.path, '/search');
      expect(url.queryParameters, {'q': 'coffee beans', 'page': '2'});
    });

    test('getList encodes query parameters too', () async {
      fake.jsonGet('/agents', []);

      await withFakeHttp(
        fake,
        () => client.getList('/agents', queryParams: {'active': 'true'}),
      );

      expect(fake.requests.single.url.queryParameters, {'active': 'true'});
    });

    test('base URL is prefixed to paths without duplicating slashes', () async {
      client.setBaseUrl('http://example.test:4464/');
      fake.jsonGet('/ping', {'ok': true});

      await withFakeHttp(fake, () => client.get('/ping'));

      expect(fake.requests.single.url.toString(),
          'http://example.test:4464/ping');
    });
  });

  group('authentication headers', () {
    test('get/post/put/delete carry the bearer token when set', () async {
      client.setToken('jwt-abc');
      fake.jsonGet('/r', {});
      fake.jsonPost('/r', {});
      fake.jsonPut('/r', {});
      fake.jsonDelete('/r');

      await withFakeHttp(fake, () async {
        await client.get('/r');
        await client.post('/r', body: {});
        await client.put('/r', body: {});
        await client.delete('/r');
      });

      expect(
        fake.requests.map((r) => r.headers['Authorization']).toSet(),
        {'Bearer jwt-abc'},
      );
      expect(fake.requests.length, 4);
    });

    test('no bearer header is sent before a token is set', () async {
      fake.jsonGet('/r', {});

      await withFakeHttp(fake, () => client.get('/r'));

      expect(fake.requests.single.headers.containsKey('Authorization'),
          isFalse);
    });
  });

  group('request body encoding and encryption', () {
    test('post encrypts the body and hides plaintext once a token is set',
        () async {
      client.setToken('jwt-secret');
      fake.jsonPost('/secure', {'ok': true});

      await withFakeHttp(
        fake,
        () => client.post('/secure', body: {'password': 'super-secret'}),
      );

      final sent = lastBody();
      expect(sent.containsKey('iv'), isTrue);
      expect(sent.containsKey('data'), isTrue);
      expect(sent.containsKey('password'), isFalse);
      expect(lastRequest().body, isNot(contains('super-secret')));
    });

    test('put encrypts the body the same way as post', () async {
      client.setToken('jwt-secret');
      fake.jsonPut('/secure', {'ok': true});

      await withFakeHttp(
        fake,
        () => client.put('/secure', body: {'name': 'hidden-name'}),
      );

      expect(lastBody().keys, {'iv', 'data'});
      expect(lastRequest().body, isNot(contains('hidden-name')));
    });

    test('postRaw sends plain JSON with no token and no encryption', () async {
      client.setToken('jwt-secret');
      fake.jsonPost('/raw', {'ok': true});

      await withFakeHttp(
        fake,
        () => client.postRaw('/raw', body: {'password': 'plain-text'}),
      );

      expect(lastRequest().headers.containsKey('Authorization'), isFalse);
      expect(lastBody(), {'password': 'plain-text'});
      expect(lastRequest().headers['Content-Type'], 'application/json');
    });

    test('postForm uses form encoding and still sends the bearer token',
        () async {
      client.setToken('jwt-secret');
      fake.jsonPost('/form', {'ok': true});

      await withFakeHttp(
        fake,
        () => client.postForm('/form', fields: {
          'username': 'admin',
          'password': 'pw',
        }),
      );

      expect(lastRequest().headers['Content-Type'],
          'application/x-www-form-urlencoded');
      expect(lastRequest().headers['Authorization'], 'Bearer jwt-secret');
      expect(lastRequest().body, contains('username=admin'));
      expect(lastRequest().body, contains('password=pw'));
    });
  });

  group('encrypted responses', () {
    test('get decrypts an encrypted response with the derived key', () async {
      client.setToken('jwt-secret');
      final encrypted = EncryptionService.encrypt(
        jsonEncode({'balance': 42, 'name': 'Ada'}),
        client.derivedKey!,
      );
      fake.jsonGet('/secure', encrypted);

      final result = await withFakeHttp(fake, () => client.get('/secure'));

      expect(result, {'balance': 42, 'name': 'Ada'});
    });

    test('getList decrypts an encrypted list response', () async {
      client.setToken('jwt-secret');
      final encrypted = EncryptionService.encrypt(
        jsonEncode([
          {'agent_id': 'a1'},
          {'agent_id': 'a2'},
        ]),
        client.derivedKey!,
      );
      fake.jsonGet('/agents', encrypted);

      final result = await withFakeHttp(fake, () => client.getList('/agents'));

      expect(result, [
        {'agent_id': 'a1'},
        {'agent_id': 'a2'},
      ]);
    });

    test('getList rejects an encrypted single object with a shape error',
        () async {
      client.setToken('jwt-secret');
      final encrypted = EncryptionService.encrypt(
        jsonEncode({'agent_id': 'solo'}),
        client.derivedKey!,
      );
      fake.jsonGet('/one', encrypted);

      // Every list endpoint returns a JSON array: a single object is a
      // backend shape change, so getList raises a clear ApiException naming
      // the path and the runtime type instead of wrapping it in a list.
      await expectLater(
        withFakeHttp(fake, () => client.getList('/one')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 200)
            .having((e) => e.message, 'message',
                contains('Expected a JSON array from /one'))),
      );
    });

    test('a plain response is still read when a key is set', () async {
      client.setToken('jwt-secret');
      fake.jsonGet('/plain', {'plain': true});

      final result = await withFakeHttp(fake, () => client.get('/plain'));

      expect(result, {'plain': true});
    });
  });

  group('response and error handling', () {
    test('an empty success body yields an empty map/list', () async {
      fake.handle(
          'GET',
          '/empty-map',
          (_) async => http.StreamedResponse(
                http.ByteStream.fromBytes(<int>[]),
                200,
              ));
      fake.handle(
          'GET',
          '/empty-list',
          (_) async => http.StreamedResponse(
                http.ByteStream.fromBytes(<int>[]),
                200,
              ));

      expect(await withFakeHttp(fake, () => client.get('/empty-map')), {});
      expect(await withFakeHttp(fake, () => client.getList('/empty-list')), []);
    });

    test('error detail is surfaced in the ApiException message', () async {
      fake.handle(
        'GET',
        '/bad',
        (_) async => rawResponse(400, {'detail': 'Bad request'}),
      );

      await expectLater(
        withFakeHttp(fake, () => client.get('/bad')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 400)
            .having((e) => e.message, 'message', 'Bad request')),
      );
    });

    test('a non-JSON error body falls back to the reason phrase', () async {
      fake.handle(
        'GET',
        '/broken',
        (_) async => rawResponse(
          503,
          'gateway exploded',
          reasonPhrase: 'Service Unavailable',
          headers: const {'content-type': 'text/plain'},
        ),
      );

      await expectLater(
        withFakeHttp(fake, () => client.get('/broken')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 503)
            .having((e) => e.message, 'message', 'Service Unavailable')),
      );
    });

    test('a 401 calls onUnauthorized for both map and list requests',
        () async {
      var unauthorizedCalls = 0;
      client.onUnauthorized = (message, token) => unauthorizedCalls++;
      fake.handle(
        'GET',
        '/map401',
        (_) async => rawResponse(401, {'detail': 'expired'}),
      );
      fake.handle(
        'GET',
        '/list401',
        (_) async => rawResponse(401, {'detail': 'expired'}),
      );

      await expectLater(
        withFakeHttp(fake, () => client.get('/map401')),
        throwsA(isA<ApiException>()),
      );
      await expectLater(
        withFakeHttp(fake, () => client.getList('/list401')),
        throwsA(isA<ApiException>()),
      );

      expect(unauthorizedCalls, 2);
    });
  });

  group('cancellation', () {
    test('an already-cancelled token throws before any I/O', () async {
      final token = CancelToken()..cancel();

      await expectLater(
        withFakeHttp(fake, () => client.get('/x', cancelToken: token)),
        throwsA(isA<CancelledException>()),
      );
      expect(fake.requests, isEmpty);
    });

    test('cancelling an in-flight request throws CancelledException', () async {
      final pending = Completer<http.StreamedResponse>();
      fake.handle('GET', '/slow', (_) => pending.future);
      final token = CancelToken();

      final future =
          withFakeHttp(fake, () => client.get('/slow', cancelToken: token));
      await Future<void>.delayed(Duration.zero);
      token.cancel();

      await expectLater(future, throwsA(isA<CancelledException>()));
    });
  });

  /// The map (`get`) and list (`getList`) error paths are symmetric, but only
  /// the map path's reason-phrase fallbacks were locked. These cases cover the
  /// list fallbacks, plus the cancellation wrapper's behaviour when a token is
  /// present but never fired — a request that fails at the transport layer must
  /// surface its *original* error (not a cancellation), and a healthy request
  /// must pass through untouched. All stay hermetic via [FakeHttp].
  group('list error fallbacks and cancellation edges', () {
    test('getList uses the reason phrase when the error body has no detail',
        () async {
      fake.handle(
        'GET',
        '/list-no-detail',
        (_) async => rawResponse(
          502,
          {'message': 'upstream failed'},
          reasonPhrase: 'Bad Gateway',
        ),
      );

      await expectLater(
        withFakeHttp(fake, () => client.getList('/list-no-detail')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 502)
            .having((e) => e.message, 'message', 'Bad Gateway')),
      );
    });

    test('getList uses the reason phrase for a non-JSON error body', () async {
      fake.handle(
        'GET',
        '/list-plain',
        (_) async => rawResponse(
          504,
          '<html>gateway timeout</html>',
          reasonPhrase: 'Gateway Timeout',
          headers: const {'content-type': 'text/html'},
        ),
      );

      await expectLater(
        withFakeHttp(fake, () => client.getList('/list-plain')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 504)
            .having((e) => e.message, 'message', 'Gateway Timeout')),
      );
    });

    test('a transport failure with a live cancel token keeps its original '
        'error', () async {
      final token = CancelToken();
      fake.handle('GET', '/network-down', (_) async {
        throw StateError('socket closed');
      });

      await expectLater(
        withFakeHttp(
          fake,
          () => client.get('/network-down', cancelToken: token),
        ),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', 'socket closed'),
        ),
      );
      expect(token.isCancelled, isFalse);
    });

    test('a cancel token that never fires lets a success response through',
        () async {
      final token = CancelToken();
      fake.jsonGet('/ok-with-token', {'ok': true});

      final result = await withFakeHttp(
        fake,
        () => client.get('/ok-with-token', cancelToken: token),
      );

      expect(result, {'ok': true});
      expect(token.isCancelled, isFalse);
    });
  });

  /// Every request is wrapped in `.timeout(_timeout)` using the value supplied
  /// to the constructor. That bound was never exercised: lock it with a fake
  /// handler that never completes, so a stalled backend surfaces a
  /// TimeoutException instead of hanging callers forever. Duration.zero makes
  /// the check immediate and deterministic — no real waiting, no sockets.
  group('configured request timeout', () {
    test('a stalled request is cut off by the configured timeout', () async {
      final stalled = ApiClient(timeout: Duration.zero);
      fake.handle(
        'GET',
        '/stalled',
        (_) => Completer<http.StreamedResponse>().future,
      );

      await expectLater(
        withFakeHttp(fake, () => stalled.get('/stalled')),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('the timeout applies to post calls as well as get', () async {
      final stalled = ApiClient(timeout: Duration.zero);
      fake.handle(
        'POST',
        '/stalled',
        (_) => Completer<http.StreamedResponse>().future,
      );

      await expectLater(
        withFakeHttp(fake, () => stalled.post('/stalled', body: {'x': 1})),
        throwsA(isA<TimeoutException>()),
      );
    });

    /// The remaining verbs each wrap their request in the same `.timeout`.
    /// A stalled backend must surface a TimeoutException for every one of
    /// them, not just get/post — otherwise a hung write/list call would hold
    /// its caller open forever.
    Future<void> expectStalledRequest(
      String method,
      String path,
      Future<dynamic> Function(ApiClient client) run,
    ) async {
      final stalled = ApiClient(timeout: Duration.zero);
      fake.handle(
        method,
        path,
        (_) => Completer<http.StreamedResponse>().future,
      );

      await expectLater(
        withFakeHttp(fake, () => run(stalled)),
        throwsA(isA<TimeoutException>()),
      );
    }

    test('the timeout applies to getList calls', () async {
      await expectStalledRequest(
        'GET',
        '/stalled-list',
        (c) => c.getList('/stalled-list'),
      );
    });

    test('the timeout applies to put calls', () async {
      await expectStalledRequest(
        'PUT',
        '/stalled-put',
        (c) => c.put('/stalled-put', body: {'x': 1}),
      );
    });

    test('the timeout applies to delete calls', () async {
      await expectStalledRequest(
        'DELETE',
        '/stalled-delete',
        (c) => c.delete('/stalled-delete'),
      );
    });

    test('the timeout applies to postForm calls', () async {
      await expectStalledRequest(
        'POST',
        '/stalled-form',
        (c) => c.postForm('/stalled-form', fields: {'a': 'b'}),
      );
    });

    test('the timeout applies to postRaw calls', () async {
      await expectStalledRequest(
        'POST',
        '/stalled-raw',
        (c) => c.postRaw('/stalled-raw', body: {'x': 1}),
      );
    });
  });
}
