import 'dart:async';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/cancel_token.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Locks cancel-token propagation across every [ApiClient] verb.
///
/// Cancellation on [ApiClient.get] is already covered in
/// `api_client_wire_test.dart`, but each other verb also accepts a
/// `cancelToken` and is responsible for threading it into `_httpWithCancel`.
/// Dropping that argument at a single call site would silently let requests
/// outlive the widget that started them, with no existing test to catch it.
/// Every case runs through [FakeHttp], so no socket is opened and the suite
/// stays fast and hermetic.
typedef _Invoke = Future<Object?> Function(ApiClient client, CancelToken token);

Future<Object?> _postRaw(ApiClient c, CancelToken t) =>
    c.postRaw('/cancel-post-raw', body: {'x': 1}, cancelToken: t);

Future<Object?> _post(ApiClient c, CancelToken t) =>
    c.post('/cancel-post', body: {'x': 1}, cancelToken: t);

Future<Object?> _postForm(ApiClient c, CancelToken t) => c.postForm(
      '/cancel-post-form',
      fields: {'grant_type': 'password'},
      cancelToken: t,
    );

Future<Object?> _put(ApiClient c, CancelToken t) =>
    c.put('/cancel-put', body: {'x': 1}, cancelToken: t);

Future<Object?> _delete(ApiClient c, CancelToken t) =>
    c.delete('/cancel-delete', cancelToken: t);

Future<Object?> _getList(ApiClient c, CancelToken t) =>
    c.getList('/cancel-list', cancelToken: t);

class _Verb {
  final String name;
  final String method;
  final String path;
  final _Invoke invoke;
  final Object successBody;
  final Object expected;

  const _Verb({
    required this.name,
    required this.method,
    required this.path,
    required this.invoke,
    required this.successBody,
    required this.expected,
  });
}

const _mapBody = <String, dynamic>{'ok': true};
// getList casts its decoded body to a list, so its success body differs.
const _listBody = <Object>[<String, dynamic>{'ok': true}];

/// The six verbs that take a [CancelToken] but had no cancellation coverage.
final List<_Verb> _verbs = [
  _Verb(
    name: 'postRaw',
    method: 'POST',
    path: '/cancel-post-raw',
    invoke: _postRaw,
    successBody: _mapBody,
    expected: _mapBody,
  ),
  _Verb(
    name: 'post',
    method: 'POST',
    path: '/cancel-post',
    invoke: _post,
    successBody: _mapBody,
    expected: _mapBody,
  ),
  _Verb(
    name: 'postForm',
    method: 'POST',
    path: '/cancel-post-form',
    invoke: _postForm,
    successBody: _mapBody,
    expected: _mapBody,
  ),
  _Verb(
    name: 'put',
    method: 'PUT',
    path: '/cancel-put',
    invoke: _put,
    successBody: _mapBody,
    expected: _mapBody,
  ),
  _Verb(
    name: 'delete',
    method: 'DELETE',
    path: '/cancel-delete',
    invoke: _delete,
    successBody: _mapBody,
    expected: _mapBody,
  ),
  _Verb(
    name: 'getList',
    method: 'GET',
    path: '/cancel-list',
    invoke: _getList,
    successBody: _listBody,
    expected: _listBody,
  ),
];

void main() {
  late FakeHttp fake;
  late ApiClient client;

  setUp(() {
    fake = FakeHttp();
    client = ApiClient(baseUrl: 'http://localhost:4464');
  });

  for (final verb in _verbs) {
    group('${verb.name} cancellation', () {
      test('an already-cancelled token throws before any I/O', () async {
        final token = CancelToken()..cancel();

        await expectLater(
          withFakeHttp(fake, () => verb.invoke(client, token)),
          throwsA(isA<CancelledException>()),
        );
        expect(fake.requests, isEmpty,
            reason: '${verb.name} must not dispatch I/O for a pre-cancelled '
                'token');
      });

      test('cancelling an in-flight request throws CancelledException',
          () async {
        final pending = Completer<http.StreamedResponse>();
        fake.handle(verb.method, verb.path, (_) => pending.future);
        final token = CancelToken();

        final future = withFakeHttp(fake, () => verb.invoke(client, token));
        // Let the verb reach _httpWithCancel and register its cancel callback.
        await Future<void>.delayed(Duration.zero);

        expect(fake.requests, hasLength(1));
        expect(fake.requests.single.method, verb.method);
        expect(fake.requests.single.url.path, verb.path);

        token.cancel();

        await expectLater(future, throwsA(isA<CancelledException>()));
        expect(token.isCancelled, isTrue);

        // Resolve the suspended transport so its configured timeout timer is
        // released; the cancellation already settled the caller's future.
        if (!pending.isCompleted) {
          pending.complete(FakeHttp.json(200, verb.successBody));
        }
      });

      test('a live token that never fires lets the response through', () async {
        fake.handle(
          verb.method,
          verb.path,
          (_) async => FakeHttp.json(200, verb.successBody),
        );
        final token = CancelToken();

        final result =
            await withFakeHttp(fake, () => verb.invoke(client, token));

        expect(result, verb.expected);
        expect(token.isCancelled, isFalse);
        expect(fake.requests, hasLength(1));
      });
    });
  }
}
