import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

import '../encryption_service.dart';
import '../cancel_token.dart';

class ApiException implements Exception {
  final int statusCode;
  final String message;

  ApiException(this.statusCode, this.message);

  @override
  String toString() => 'ApiException($statusCode): $message';
}

/// A response *was* an AES-256-GCM `{"iv","data"}` envelope but could not be
/// decrypted with the current JWT-derived key (token rotated or superseded
/// mid-flight).
///
/// This is deliberately a distinct subtype of [ApiException]: it is **not** an
/// auth rejection (the HTTP status of the response is 2xx), it is a client-side
/// integrity failure. Callers that legitimately collapse auth rejections to
/// `null` — e.g. `AuthService.getUserInfo()` — can rethrow this type instead of
/// swallowing the integrity guard and reporting "no user" for a key mismatch.
class ApiIntegrityException extends ApiException {
  ApiIntegrityException(super.statusCode, super.message);

  @override
  String toString() => 'ApiIntegrityException($statusCode): $message';
}

class ApiClient {
  String _baseUrl;
  String? _token;
  Uint8List? _derivedKey;
  final Duration _timeout;

  /// Fired on an authenticated 401. [message] is the backend `detail`, so the
  /// connection layer can tell an expired/invalid token ("Could not validate
  /// credentials" — safe to silently re-login) from a single-session
  /// supersession ("Token superseded by another login" — re-logging in would
  /// bump `token_version` and kick the other session out, causing a ping-pong).
  void Function(String message)? onUnauthorized;

  /// Notified every time [setToken] installs or clears the JWT.
  ///
  /// Rotations do not only happen through the login form:
  /// `SettingsService.refreshToken()` mints a brand-new JWT through this client,
  /// and session recovery installs one too. The connection layer caches the
  /// current JWT for its `/users/me` health probes, so it must observe those
  /// rotations as well — otherwise it keeps probing with the stale token, gets
  /// a 401 once that token expires, and fires a full re-login that bumps the
  /// backend's `token_version`, superseding the freshly refreshed token.
  void Function(String? token)? onTokenChanged;

  ApiClient({this._baseUrl = 'http://localhost:8000', Duration? timeout})
    : _timeout = timeout ?? const Duration(seconds: 60);

  String get baseUrl => _baseUrl;

  void setBaseUrl(String url) {
    // Endpoint paths are concatenated as '$_baseUrl$path'; any trailing slash
    // would turn '/token', '/health', etc. into '//token', '//health', which the
    // backend 404s on. Strip them all (and stray whitespace) once, here.
    _baseUrl = url.trim().replaceFirst(RegExp(r'/+$'), '');
  }

  bool _usesEndpointAad = false;

  void installSession(Map<String, dynamic> data) {
    final token = data['access_token'] as String;
    final encoded = data['transport_key'] as String?;
    final key = encoded == null ? null : base64Decode(encoded);
    if (key != null && key.length != 32) {
      throw const FormatException('Invalid session transport key');
    }
    _token = token;
    _derivedKey = key ?? EncryptionService.deriveKey(token);
    _usesEndpointAad = key != null;
    onTokenChanged?.call(token);
  }

  void setToken(String? token) {
    if (token == _token) return;
    _token = token;
    _derivedKey = token != null ? EncryptionService.deriveKey(token) : null;
    _usesEndpointAad = false;
    onTokenChanged?.call(token);
  }

  Uint8List? _aad(String method, Uri uri) => _usesEndpointAad
      ? Uint8List.fromList(
          utf8.encode('$method:${Uri.decodeComponent(uri.path)}'),
        )
      : null;

  String? get token => _token;
  Uint8List? get derivedKey => _derivedKey;

  Map<String, String> get _headers {
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (_token != null) {
      headers['Authorization'] = 'Bearer $_token';
    }
    return headers;
  }

  /// Paths the backend excludes from the AES-256-GCM encryption middleware.
  ///
  /// Mirrors `EXACT_EXCLUDED` and `EXCLUDED_PREFIXES` in the backend's
  /// `api_service/middleware.py`. Responses from these routes stay plain JSON
  /// even when a JWT (and therefore an AES key) is installed on this client, so
  /// the generic [get]/[getList] must never try to decrypt them. Deciding this
  /// up front enforces the three-tier model at the transport layer instead of
  /// relying on the decrypt-failure fallback (which only happened to work and
  /// could silently mis-handle a plain body that looked like an envelope).
  static const Set<String> _encryptionExcludedExact = {
    '/',
    '/health',
    '/token',
    '/docs',
    '/docs/oauth2-redirect',
    '/openapi.json',
    '/redoc',
  };
  static const String _encryptionExcludedPrefix = '/onboarding';

  bool _isEncryptionExcluded(String path) {
    if (_encryptionExcludedExact.contains(path)) return true;
    // Mirror the backend's `_is_excluded` prefix check exactly: it matches
    // `/onboarding/...` (and the legacy `?` spelling), but NOT the bare
    // `/onboarding` prefix itself. Treating the bare path as plain here would
    // send an unencrypted request to a future authenticated route mounted
    // exactly at `/onboarding`, which the backend would try to decrypt.
    return path.startsWith('$_encryptionExcludedPrefix/') ||
        path.startsWith('$_encryptionExcludedPrefix?');
  }

  Map<String, dynamic> _encryptBody(
    Map<String, dynamic> body,
    Uint8List? key,
    Uint8List? aad,
  ) => key == null
      ? body
      : EncryptionService.encrypt(jsonEncode(body), key, aad: aad);

  /// True when [body] decodes to an AES-256-GCM `{"iv","data"}` envelope.
  ///
  /// Used to tell a genuine encrypted response apart from the plain JSON the
  /// backend returns for 4xx errors and for encryption-excluded routes (see
  /// the `EXCLUDED_PREFIXES` tier). Only the latter may fall back to plain
  /// status handling when no key is available.
  bool _isEnvelope(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> &&
          decoded.containsKey('iv') &&
          decoded.containsKey('data');
    } catch (_) {
      return false;
    }
  }

  http.Response _decodeEnvelope(
    http.Response response,
    Uint8List? key,
    Uint8List? aad,
  ) {
    if (!_isEnvelope(response.body)) {
      if (aad != null &&
          response.body.isNotEmpty &&
          response.statusCode >= 200 &&
          response.statusCode < 300) {
        throw ApiIntegrityException(
          response.statusCode,
          'Expected an encrypted authenticated response',
        );
      }
      return response;
    }
    try {
      final plaintext = EncryptionService.decrypt(
        jsonDecode(response.body) as Map<String, dynamic>,
        key!,
        aad: aad,
      );
      return http.Response.bytes(
        utf8.encode(plaintext),
        response.statusCode,
        headers: {'content-type': 'application/json; charset=utf-8'},
        reasonPhrase: response.reasonPhrase,
      );
    } catch (_) {
      throw ApiIntegrityException(
        response.statusCode,
        'Failed to decrypt authenticated response',
      );
    }
  }

  Future<Map<String, dynamic>> postRaw(
    String path, {
    Map<String, dynamic>? body,
    CancelToken? cancelToken,
  }) async {
    final uri = Uri.parse('$_baseUrl$path');
    final headers = <String, String>{'Content-Type': 'application/json'};
    final response = await _httpWithCancel(
      () => http
          .post(
            uri,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(_timeout),
      cancelToken,
    );
    // `postRaw` is the plain **login** tier (`POST /token`). A 401 here means
    // "bad credentials", not an expired/superseded session — firing
    // `onUnauthorized` would kick off BackendConnectionService's recovery flow,
    // which silently re-logs-in with the *stored* credentials and can flip the
    // connection state back to connected while the login form reports failure.
    // It also burns an extra attempt against the backend's login rate limiter.
    return _handleResponse(response, notifyUnauthorized: false);
  }

  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
    bool notifyUnauthorized = true,
  }) async {
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (_token != null) {
      headers['Authorization'] = 'Bearer $_token';
    }
    final uri = Uri.parse(
      '$_baseUrl$path',
    ).replace(queryParameters: queryParams);
    final key = _derivedKey;
    final token = _token;
    final aad = _aad('GET', uri);
    final response = await _httpWithCancel(
      () => http.get(uri, headers: headers).timeout(_timeout),
      cancelToken,
    );
    // Encryption-excluded routes (e.g. /onboarding/*) answer in plain JSON
    // even though this request carries a Bearer token and an AES key. Skip
    // decryption for them so a caller that reaches this generic method gets
    // the plain-authenticated tier, not a decrypt attempt plus fallback.
    if (_isEncryptionExcluded(path)) return _handleResponse(response);
    return _handleResponse(
      _decodeEnvelope(response, key, aad),
      notifyUnauthorized: notifyUnauthorized && token == _token,
    );
  }

  /// Authenticated GET returning a plain JSON response without attempting
  /// AES-256-GCM decryption.
  ///
  /// Use this for endpoints that require a JWT Bearer token but are excluded
  /// from the encryption middleware (e.g. `/onboarding/passkey`), whose bodies
  /// are plain JSON rather than an `{"iv","data"}` envelope. [ApiClient.get]
  /// already short-circuits excluded paths via [_isEncryptionExcluded] and
  /// returns their plain body; this method makes the plain-authenticated tier
  /// explicit at the call site so a caller cannot accidentally route such a
  /// response through a decrypt path in a future refactor.
  Future<Map<String, dynamic>> getPlain(
    String path, {
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async {
    final uri = Uri.parse(
      '$_baseUrl$path',
    ).replace(queryParameters: queryParams);
    final response = await _httpWithCancel(
      () => http.get(uri, headers: _headers).timeout(_timeout),
      cancelToken,
    );
    return _handleResponse(response);
  }

  /// Authenticated GET returning raw response bytes without attempting
  /// AES-256-GCM decryption of the body.
  ///
  /// Required for endpoints the backend excludes from the encryption
  /// middleware (e.g. `/onboarding/passkey.qr`, which returns a PNG image
  /// rather than a JSON envelope). The JWT Bearer header is still sent so the
  /// backend's `get_current_user` dependency is satisfied.
  Future<Uint8List> getBytes(
    String path, {
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async {
    final uri = Uri.parse(
      '$_baseUrl$path',
    ).replace(queryParameters: queryParams);
    final response = await _httpWithCancel(
      () => http.get(uri, headers: _headers).timeout(_timeout),
      cancelToken,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      // Throws ApiException (and fires onUnauthorized on 401).
      _handleResponse(response);
    }
    return response.bodyBytes;
  }

  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
    bool notifyUnauthorized = true,
  }) async {
    final uri = Uri.parse(
      '$_baseUrl$path',
    ).replace(queryParameters: queryParams);
    // The backend skips the AES middleware for the excluded paths (see
    // [_isEncryptionExcluded]). Send those bodies plain and read their response
    // plain, mirroring [get]/[getList], so the three-tier model is enforced for
    // every verb rather than only for reads.
    final excluded = _isEncryptionExcluded(path);
    final key = _derivedKey;
    final token = _token;
    final aad = _aad('POST', uri);
    final requestBody = body != null
        ? (excluded ? body : _encryptBody(body, key, aad))
        : null;
    final response = await _httpWithCancel(
      () => http
          .post(
            uri,
            headers: _headers,
            body: requestBody != null ? jsonEncode(requestBody) : null,
          )
          .timeout(_timeout),
      cancelToken,
    );
    return excluded
        ? _handleResponse(response)
        : _handleResponse(
            _decodeEnvelope(response, key, aad),
            notifyUnauthorized: notifyUnauthorized && token == _token,
          );
  }

  Future<Map<String, dynamic>> postForm(
    String path, {
    required Map<String, String> fields,
    CancelToken? cancelToken,
  }) async {
    final uri = Uri.parse('$_baseUrl$path');
    final headers = <String, String>{
      'Content-Type': 'application/x-www-form-urlencoded',
    };
    if (_token != null) {
      headers['Authorization'] = 'Bearer $_token';
    }
    final key = _derivedKey;
    final token = _token;
    final aad = _aad('POST', uri);
    final response = await _httpWithCancel(
      () => http.post(uri, headers: headers, body: fields).timeout(_timeout),
      cancelToken,
    );
    // Form posts are never AES-wrapped on the request side; read an excluded
    // path's response plain just like the other verbs.
    return _isEncryptionExcluded(path)
        ? _handleResponse(response)
        : _handleResponse(
            _decodeEnvelope(response, key, aad),
            notifyUnauthorized: token == _token,
          );
  }

  Future<Map<String, dynamic>> put(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async {
    final uri = Uri.parse(
      '$_baseUrl$path',
    ).replace(queryParameters: queryParams);
    final excluded = _isEncryptionExcluded(path);
    final key = _derivedKey;
    final token = _token;
    final aad = _aad('PUT', uri);
    final requestBody = body != null
        ? (excluded ? body : _encryptBody(body, key, aad))
        : null;
    final response = await _httpWithCancel(
      () => http
          .put(
            uri,
            headers: _headers,
            body: requestBody != null ? jsonEncode(requestBody) : null,
          )
          .timeout(_timeout),
      cancelToken,
    );
    return excluded
        ? _handleResponse(response)
        : _handleResponse(
            _decodeEnvelope(response, key, aad),
            notifyUnauthorized: token == _token,
          );
  }

  /// PATCH with encrypted body + decrypted response (authenticated tier).
  ///
  /// Encryption-excluded paths are sent/read plain like the other verbs.
  Future<Map<String, dynamic>> patch(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async {
    final uri = Uri.parse(
      '$_baseUrl$path',
    ).replace(queryParameters: queryParams);
    final excluded = _isEncryptionExcluded(path);
    final key = _derivedKey;
    final token = _token;
    final aad = _aad('PATCH', uri);
    final requestBody = body != null
        ? (excluded ? body : _encryptBody(body, key, aad))
        : null;
    final response = await _httpWithCancel(
      () => http
          .patch(
            uri,
            headers: _headers,
            body: requestBody != null ? jsonEncode(requestBody) : null,
          )
          .timeout(_timeout),
      cancelToken,
    );
    return excluded
        ? _handleResponse(response)
        : _handleResponse(
            _decodeEnvelope(response, key, aad),
            notifyUnauthorized: token == _token,
          );
  }

  Future<Map<String, dynamic>> delete(
    String path, {
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async {
    final uri = Uri.parse(
      '$_baseUrl$path',
    ).replace(queryParameters: queryParams);
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (_token != null) {
      headers['Authorization'] = 'Bearer $_token';
    }
    final key = _derivedKey;
    final token = _token;
    final aad = _aad('DELETE', uri);
    final response = await _httpWithCancel(
      () => http.delete(uri, headers: headers).timeout(_timeout),
      cancelToken,
    );
    return _isEncryptionExcluded(path)
        ? _handleResponse(response)
        : _handleResponse(
            _decodeEnvelope(response, key, aad),
            notifyUnauthorized: token == _token,
          );
  }

  Stream<Map<String, dynamic>> eventStream(
    String path, {
    required int afterSeq,
    required http.Client client,
  }) async* {
    final uri = Uri.parse(
      '$_baseUrl$path',
    ).replace(queryParameters: {'after_seq': '$afterSeq', 'follow': 'true'});
    final token = _token;
    final key = _derivedKey;
    final aad = _aad('GET', uri);
    final request = http.Request('GET', uri)
      ..headers.addAll(_headers)
      ..headers['Accept'] = 'text/event-stream';
    final response = await client.send(request).timeout(_timeout);
    if (response.statusCode != 200) {
      final body = await http.Response.fromStream(response);
      _handleResponse(
        _decodeEnvelope(body, key, aad),
        notifyUnauthorized: token == _token,
      );
      return;
    }
    if (!(response.headers['content-type'] ?? '').startsWith(
      'text/event-stream',
    )) {
      throw ApiException(response.statusCode, 'Run event stream unavailable');
    }
    await for (final line
        in response.stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      if (token != _token) {
        throw ApiException(409, 'Session changed during event replay');
      }
      if (!line.startsWith('data: ')) continue;
      final data = jsonDecode(line.substring(6)) as Map<String, dynamic>;
      if (key == null || !data.containsKey('iv') || !data.containsKey('data')) {
        throw ApiIntegrityException(200, 'Expected encrypted run event');
      }
      yield jsonDecode(EncryptionService.decrypt(data, key, aad: aad))
          as Map<String, dynamic>;
    }
  }

  Future<http.Response> _httpWithCancel(
    Future<http.Response> Function() request,
    CancelToken? cancelToken,
  ) async {
    if (cancelToken == null) return request();
    if (cancelToken.isCancelled) throw CancelledException();
    final completer = Completer<http.Response>();
    cancelToken.addCancelCallback(() {
      if (!completer.isCompleted) {
        completer.completeError(CancelledException());
      }
    });
    request()
        .then((r) {
          if (!completer.isCompleted) completer.complete(r);
        })
        .catchError((e) {
          if (!completer.isCompleted) completer.completeError(e);
        });
    return completer.future;
  }

  /// Extract a human-readable error message from a backend error body.
  ///
  /// FastAPI uses a plain string for explicitly raised `detail`s (e.g. 401
  /// "Incorrect username or password", 422 "Field 'name' is required") but a
  /// **list** of `{loc, msg, type}` objects for automatic request-validation
  /// errors. Casting `detail` straight to `String?` throws a `TypeError` on the
  /// list form, so callers never see the `ApiException` they rely on to surface
  /// endpoint errors. Handle both shapes (and the plain-text fallback) here so
  /// every error path produces a useful message.
  String _errorMessage(http.Response response) {
    try {
      final body = jsonDecode(response.body);
      final detail = body is Map<String, dynamic> ? body['detail'] : null;
      if (detail is String && detail.isNotEmpty) return detail;
      if (detail is List && detail.isNotEmpty) {
        final parts = detail
            .whereType<Map<String, dynamic>>()
            .map((e) => e['msg'] as String? ?? '')
            .where((s) => s.isNotEmpty)
            .toList();
        if (parts.isNotEmpty) return parts.join('; ');
        return detail.toString();
      }
      if (detail != null) return detail.toString();
    } catch (_) {
      // Non-JSON error bodies fall through to the reason phrase below.
    }
    return response.reasonPhrase ?? 'Unknown error';
  }

  Map<String, dynamic> _handleResponse(
    http.Response response, {
    bool notifyUnauthorized = true,
  }) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.body.isEmpty) return {};
      final decoded = jsonDecode(response.body);
      // Single-object counterparts of the list guard in
      // _handleListResponse()/getList() and the decrypted path in
      // _decryptResponse(). This is the plain-tier choke point: /, /health,
      // /token, the /onboarding/* routes and every decrypt fallback land here.
      // Without the guard a backend shape change (object -> array/scalar) on a
      // 2xx plain body throws an opaque TypeError from the `as` cast, so the
      // caller never sees the clear ApiException the other tiers now raise.
      if (decoded is! Map<String, dynamic>) {
        throw ApiException(
          response.statusCode,
          'Expected a JSON object but got ${decoded.runtimeType}',
        );
      }
      return decoded;
    }

    // Only the authenticated tier means "session lost". The login tier
    // (`postRaw`) calls this with [notifyUnauthorized] = false so a rejected
    // credential pair does not trigger session recovery (see postRaw).
    if (response.statusCode == 401 && notifyUnauthorized) {
      onUnauthorized?.call(_errorMessage(response));
    }

    throw ApiException(response.statusCode, _errorMessage(response));
  }

  Future<List<dynamic>> getList(
    String path, {
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async {
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (_token != null) {
      headers['Authorization'] = 'Bearer $_token';
    }
    final uri = Uri.parse(
      '$_baseUrl$path',
    ).replace(queryParameters: queryParams);
    final key = _derivedKey;
    final token = _token;
    final aad = _aad('GET', uri);
    final response = await _httpWithCancel(
      () => http.get(uri, headers: headers).timeout(_timeout),
      cancelToken,
    );

    return _handleListResponse(
      _isEncryptionExcluded(path)
          ? response
          : _decodeEnvelope(response, key, aad),
      notifyUnauthorized: token == _token,
    );
  }

  List<dynamic> _handleListResponse(
    http.Response response, {
    required bool notifyUnauthorized,
  }) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.body.isEmpty) return [];
      final decoded = jsonDecode(response.body);
      // Every list endpoint returns a JSON array. getList() has the same guard
      // on the decrypted path, but plain/excluded routes and the no-key path
      // also land here — an `as List<dynamic>` cast on an object body would
      // throw an opaque TypeError (or leak the object to model parsers). Keep
      // the shape check at this single choke point so every list response is
      // validated consistently, regardless of which tier it came through.
      if (decoded is! List) {
        throw ApiException(
          response.statusCode,
          'Expected a JSON array but got ${decoded.runtimeType}',
        );
      }
      return decoded;
    }

    if (notifyUnauthorized && response.statusCode == 401) {
      onUnauthorized?.call(_errorMessage(response));
    }

    throw ApiException(response.statusCode, _errorMessage(response));
  }
}
