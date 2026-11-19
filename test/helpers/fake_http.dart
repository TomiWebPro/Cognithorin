import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// A hermetic, in-memory [http.BaseClient] that dispatches requests to
/// handlers registered by `"METHOD /path"`. No socket is ever opened, so
/// widget tests that exercise real [ApiClient]-backed services stay fast and
/// deterministic without touching `lib/**`.
class FakeHttp extends http.BaseClient {
  final Map<String, Future<http.StreamedResponse> Function(http.BaseRequest)>
      _routes = {};
  final List<http.BaseRequest> requests = [];

  void jsonGet(String path, Object body, {int statusCode = 200}) =>
      _routes['GET $path'] = (_) async => json(statusCode, body);

  void jsonPost(String path, Object body, {int statusCode = 200}) =>
      _routes['POST $path'] = (_) async => json(statusCode, body);

  void jsonPut(String path, Object body, {int statusCode = 200}) =>
      _routes['PUT $path'] = (_) async => json(statusCode, body);

  void jsonDelete(String path, {Object? body, int statusCode = 200}) =>
      _routes['DELETE $path'] =
          (_) async => json(statusCode, body ?? <String, dynamic>{});

  /// Register a custom handler, e.g. one that fails the first call and then
  /// succeeds, to exercise retry/error paths.
  void handle(
    String method,
    String path,
    Future<http.StreamedResponse> Function(http.BaseRequest) handler,
  ) =>
      _routes['$method $path'] = handler;

  bool wasCalled(String method, String path) => callCount(method, path) > 0;

  int callCount(String method, String path) => requests
      .where((r) => r.method == method && r.url.path == path)
      .length;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    final handler = _routes['${request.method} ${request.url.path}'];
    if (handler == null) {
      return json(404, {
        'detail': 'No fake route for ${request.method} ${request.url.path}',
      });
    }
    return handler(request);
  }

  /// Top-level `http.*` functions close the client after every call. Our fake
  /// is reused across calls, so closing must be a no-op.
  @override
  void close() {}

  static http.StreamedResponse json(int statusCode, Object body) {
    final bytes = utf8.encode(body is String ? body : jsonEncode(body));
    return http.StreamedResponse(
      http.ByteStream.fromBytes(bytes),
      statusCode,
      headers: const {'content-type': 'application/json'},
    );
  }
}

/// Runs [body] in a zone where all top-level `http.*` calls resolve to
/// [client]. Because the whole async body runs in the zone, futures spawned
/// by widget `initState` (services built from `ApiClient`) use the fake too.
T withFakeHttp<T>(FakeHttp client, T Function() body) =>
    http.runWithClient(body, () => client);

/// Advances a few frames to let immediate fake responses settle. Deliberately
/// avoids [WidgetTester.pumpAndSettle]: the dashboard shimmer uses an infinite
/// repeating animation that would never settle while it is visible.
Future<void> pumpSettled(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump();
  await tester.pump();
}
