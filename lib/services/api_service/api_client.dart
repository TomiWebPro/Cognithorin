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

/// Where a backend URL lives, for the purpose of deciding whether credentials
/// may travel to it over an unencrypted (HTTP) connection.
///
/// Hostnames are classified conservatively: only literal loopback addresses,
/// `localhost`/`*.localhost` names, and literal private/link-local IP ranges
/// count as local. A DNS name such as `backend.test` can resolve anywhere, so
/// it is [publicNetwork] even when it happens to point at a machine on the LAN.
enum NetworkZone { loopback, localNetwork, publicNetwork, invalid }

/// Transport policy for credential-bearing requests (`POST /token`).
///
/// Implements the vision's "Safe by default" rule at the transport boundary:
/// credentials never leave the device over cleartext HTTP unless the target is
/// loopback, or the caller has made an explicit, narrowly scoped local-network
/// development opt-in. Public hosts are *never* eligible for cleartext
/// credentials — the opt-in is scoped to loopback/LAN and cannot be widened
/// into a general "allow plaintext on the internet" switch. HTTPS is always
/// allowed. Classification is pure string parsing (no `dart:io`), so the same
/// policy holds on web.
class TransportSecurity {
  TransportSecurity._();

  /// The network zone of [url]'s host, independent of its scheme.
  static NetworkZone hostZone(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return NetworkZone.invalid;
    return _zoneOfHost(uri.host.toLowerCase());
  }

  /// Whether credentials may be sent to [url] over its configured scheme.
  ///
  /// [allowLocalNetworkCleartext] is the explicit development opt-in. It only
  /// extends permission to RFC1918/link-local IP targets; it deliberately has
  /// no effect on public hosts or on malformed URLs.
  static bool allowsCredentials(
    String url, {
    bool allowLocalNetworkCleartext = false,
  }) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https') return true;
    if (scheme != 'http') return false;
    switch (_zoneOfHost(uri.host.toLowerCase())) {
      case NetworkZone.loopback:
        return true;
      case NetworkZone.localNetwork:
        return allowLocalNetworkCleartext;
      case NetworkZone.publicNetwork:
      case NetworkZone.invalid:
        return false;
    }
  }

  static NetworkZone _zoneOfHost(String host) {
    // RFC 6761: `localhost` and any `*.localhost` name resolve to loopback.
    // `localhost.localdomain` is NOT in that set: it is an ordinary /etc/hosts
    // alias whose DNS entry can point anywhere, so treating it as loopback
    // would let a public host receive cleartext credentials with no opt-in.
    if (host == 'localhost' || host.endsWith('.localhost')) {
      return NetworkZone.loopback;
    }
    final v4 = _parseIpv4(host);
    if (v4 != null) {
      if (v4[0] == 127) return NetworkZone.loopback;
      if (v4[0] == 10 ||
          (v4[0] == 172 && v4[1] >= 16 && v4[1] <= 31) ||
          (v4[0] == 192 && v4[1] == 168) ||
          (v4[0] == 169 && v4[1] == 254)) {
        return NetworkZone.localNetwork;
      }
      return NetworkZone.publicNetwork;
    }
    // Every remaining local form is an IPv6 *literal*. A DNS name can never
    // contain a colon (a colon in a URL authority denotes a port), so gate all
    // literal checks on that. Without this gate, a public hostname beginning
    // with the ULA/link-local hex prefixes — e.g. `fccdn.example.com`,
    // `fd-backend.test`, `fe8relay.example` — matches the prefix checks below
    // and is misclassified as localNetwork. That would (a) show the visible
    // "local backend" cleartext opt-in for a public host and (b) let that
    // opt-in authorize a plaintext username/password to it. Fail closed by
    // treating every non-literal host as public.
    if (!host.contains(':')) return NetworkZone.publicNetwork;
    // IPv6: loopback, unique-local (fc00::/7) and link-local (fe80::/10) are
    // local. An IPv4-mapped address inherits the embedded IPv4's zone.
    if (host.startsWith('::ffff:')) {
      final mapped = _parseIpv4(host.substring(7));
      if (mapped != null) return _zoneOfIpv4(mapped);
    }
    if (host == '::1') return NetworkZone.loopback;
    if (host.startsWith('fc') || host.startsWith('fd')) {
      return NetworkZone.localNetwork;
    }
    if (RegExp(r'^fe[89ab]').hasMatch(host)) return NetworkZone.localNetwork;
    // Anything else (including an unparseable IPv6 literal) is treated as
    // public so an ambiguous target can never silently receive a cleartext
    // credential.
    return NetworkZone.publicNetwork;
  }

  static NetworkZone _zoneOfIpv4(List<int> v4) {
    if (v4[0] == 127) return NetworkZone.loopback;
    if (v4[0] == 10 ||
        (v4[0] == 172 && v4[1] >= 16 && v4[1] <= 31) ||
        (v4[0] == 192 && v4[1] == 168) ||
        (v4[0] == 169 && v4[1] == 254)) {
      return NetworkZone.localNetwork;
    }
    return NetworkZone.publicNetwork;
  }

  static List<int>? _parseIpv4(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return null;
    final bytes = <int>[];
    for (final part in parts) {
      if (part.isEmpty || part.length > 3) return null;
      // Reject zero-padded octets: they are ambiguous (some parsers read them
      // as octal) and must not slip past the policy in a different spelling.
      if (part.length > 1 && part.startsWith('0')) return null;
      final value = int.tryParse(part);
      if (value == null || value < 0 || value > 255) return null;
      bytes.add(value);
    }
    return bytes;
  }
}

/// Raised *before* a credential-bearing request is issued when its target is
/// not eligible for cleartext credentials under [TransportSecurity].
///
/// A subtype of [ApiException] so typed callers (e.g. `AuthService`) keep their
/// existing "transport/auth failure → null/false" contract rather than seeing
/// a new unhandled exception; callers that inspect the type can tell a local
/// security refusal from a remote HTTP rejection.
class CleartextCredentialsBlocked extends ApiException {
  final String url;
  final NetworkZone zone;

  CleartextCredentialsBlocked(this.url, this.zone)
      : super(
          0,
          'Refusing to send credentials over cleartext HTTP to ${zone.name} '
          'address "$url". Use HTTPS, or enable the explicit local-network '
          'development opt-in.',
        );

  @override
  String toString() => 'CleartextCredentialsBlocked: $message';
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
  void Function(String message, String? token)? onUnauthorized;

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

  /// Explicit, narrowly scoped development opt-in for cleartext credentials.
  ///
  /// Off by default. When on, credentials may be sent over plain HTTP only to
  /// [NetworkZone.localNetwork] targets (RFC1918/link-local IPs and loopback);
  /// [TransportSecurity] still refuses public hosts and malformed URLs. This is
  /// deliberately a property of the transport, not a global static, so each
  /// client can be opted in independently and a test never inherits another
  /// client's permission.
  bool _allowLocalNetworkCleartextCredentials = false;

  /// Whether a real caller (onboarding, or the connection service restoring a
  /// persisted decision) has actually configured the cleartext policy.
  ///
  /// Mirrors `BackendConnectionService`'s nullable policy: until it is set,
  /// programmatic callers keep their historical behaviour and the authenticated
  /// verbs below do not refuse a JWT to a cleartext host. Once onboarding has
  /// made the visible decision, it governs *every* credential-bearing request,
  /// not only the username/password login tier — the Bearer JWT is itself a
  /// credential (and the source of the AES key), so letting it travel to a
  /// public cleartext host would defeat the login guard.
  bool _transportPolicyConfigured = false;

  bool get allowLocalNetworkCleartextCredentials =>
      _allowLocalNetworkCleartextCredentials;

  void setAllowLocalNetworkCleartextCredentials(bool enabled) {
    _allowLocalNetworkCleartextCredentials = enabled;
    _transportPolicyConfigured = true;
  }

  /// Fail closed for the JWT-bearing tier once the transport decision is set.
  ///
  /// [path] is judged exactly like the login tier's [_guardCredentialTransport]:
  /// a path that rewrites the authority cannot hide the real destination. An
  /// unconfigured client is left alone so direct programmatic callers (unit
  /// tests, non-UI callers) keep their contract.
  ///
  /// The visible opt-in itself is enforced where the *password* is sent (the
  /// login tier and `BackendConnectionService`): a JWT can only exist after
  /// that tier approved the target, so a local-network session is already
  /// consented to here. This tier adds the absolute rule that never relaxes:
  /// a Bearer JWT — the source of the AES key and the credential on every
  /// authenticated endpoint — must never reach a public cleartext host, even
  /// if a token was restored onto one out of band. Loopback and HTTPS are
  /// always eligible; a cleartext LAN target is eligible because its opt-in
  /// was already checked when the password was posted.
  void _guardAuthenticatedTransport(String path) {
    if (!_transportPolicyConfigured || _token == null) return;
    final target = Uri.tryParse('$_baseUrl$path');
    final base = Uri.tryParse(_baseUrl);
    final authorityChanged = base == null ||
        target == null ||
        target.scheme != base.scheme ||
        target.host != base.host ||
        target.port != base.port ||
        target.userInfo != base.userInfo;
    final checked =
        authorityChanged ? (target?.toString() ?? _baseUrl) : _baseUrl;
    if (TransportSecurity.allowsCredentials(
      checked,
      // The LAN decision was made at the password tier; only the public
      // "never" rule is enforced again here.
      allowLocalNetworkCleartext: true,
    )) {
      return;
    }
    throw CleartextCredentialsBlocked(checked, TransportSecurity.hostZone(checked));
  }

  /// Fail closed before any bytes leave the device. See [TransportSecurity].
  ///
  /// [path] is the endpoint path appended to [_baseUrl] for a credential-bearing
  /// request. The guard must judge the *exact* URI that carries the credentials,
  /// not just the base: `Uri.parse('$_baseUrl$path')` lets a path beginning with
  /// `@` rewrite the authority (userinfo before the real host). Checking only
  /// the base would let a plaintext password be posted to an unapproved host.
  /// Ordinary paths keep the base URL in the refusal details.
  void _guardCredentialTransport(String path) {
    final base = Uri.tryParse(_baseUrl);
    final target = Uri.tryParse('$_baseUrl$path');
    final authorityChanged = base == null ||
        target == null ||
        target.scheme != base.scheme ||
        target.host != base.host ||
        target.port != base.port ||
        target.userInfo != base.userInfo;
    final checked = authorityChanged ? (target?.toString() ?? _baseUrl) : _baseUrl;
    if (TransportSecurity.allowsCredentials(
      checked,
      allowLocalNetworkCleartext: _allowLocalNetworkCleartextCredentials,
    )) {
      return;
    }
    throw CleartextCredentialsBlocked(checked, TransportSecurity.hostZone(checked));
  }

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
    final headers = <String, String>{
      'Content-Type': 'application/json',
    };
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

  /// The endpoint a request targets, with query/fragment and trailing slashes
  /// removed. Endpoint paths are appended to a base that may itself carry a
  /// path prefix, so callers must be judged by both their own [path] and the
  /// resolved URI path.
  static String _endpointPath(String path) {
    var clean = path;
    // `Uri.path` decodes percent-escapes of *unreserved* characters (so
    // `/%74oken` already arrives as `/token`) but keeps reserved ones encoded
    // (`/token%2F` stays `/token%2F`). The backend decodes the path again when
    // routing, so such a spelling still reaches the login endpoint. Without
    // decoding here, _isCredentialPost classified it as an ordinary POST, the
    // authenticated guard skipped (no JWT installed), and the plain
    // username/password was posted to whatever host the base URL named — with
    // no opt-in. Decode for classification only; the actual request URI is left
    // untouched. Malformed escapes are left as-is so a bad path keeps its
    // historical (guarded-by-zone) handling rather than throwing here.
    try {
      clean = Uri.decodeComponent(clean);
    } catch (_) {
      // Keep the original spelling when the escape sequence is invalid.
    }
    clean = clean.split(RegExp(r'[?#]')).first;
    // `Uri.parse` normalises '.'/'..' segments but keeps duplicate leading
    // slashes: '//token' stays '//token', not '/token'. Without collapsing them
    // a post() to '//token' was classified as an ordinary (unauthenticated)
    // POST, skipped _guardCredentialTransport, and sent the same plain
    // username/password as /token to whatever host the base URL named — with
    // no opt-in. Collapse leading duplicate slashes so the endpoint is judged
    // by its canonical spelling. This only affects classification; the actual
    // request URI is left untouched.
    clean = clean.replaceFirst(RegExp(r'^/+'), '/');
    clean = clean.replaceFirst(RegExp(r'/+$'), '');
    return clean.isEmpty ? '/' : clean;
  }

  /// Whether a POST carries plaintext credentials that need [_guardCredentialTransport].
  ///
  /// `post()` sends an encryption-excluded body as **plain JSON** — the same
  /// username/password shape as `postRaw`/`postForm` — and `/token` is the only
  /// excluded route that accepts a body. The guard must follow the *endpoint*,
  /// not one exact string: a trailing slash (`/token/`), an inline query, or a
  /// base-URL path prefix used to leave the body plain but skip the guard,
  /// letting a plaintext password reach a public cleartext host with no opt-in.
  bool _isCredentialPost(String path, Uri uri) {
    return _endpointPath(path) == '/token' ||
        _endpointPath(uri.path) == '/token' ||
        _isEncryptionExcluded(path) ||
        _isEncryptionExcluded(uri.path);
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
        request: response.request,
      );
    } catch (_) {
      throw ApiIntegrityException(
        response.statusCode,
        'Failed to decrypt authenticated response',
      );
    }
  }

  http.Response decodeIdentityResponse(http.Response response, Uri uri) =>
      _usesEndpointAad
          ? _decodeEnvelope(response, _derivedKey, _aad('GET', uri))
          : response;

  Future<Map<String, dynamic>> _decryptResponse(http.Response response) async {
    if (_derivedKey == null || response.body.isEmpty) {
      // An authenticated request can be in flight when the JWT is cleared
      // mid-flight (logout, or supersession handling calling setToken(null)).
      // The backend still answers that request with an AES envelope keyed to
      // the token that was valid when it was sent, but with no key installed we
      // cannot decrypt it. Plain/excluded routes and plain error bodies
      // legitimately have no key, so they fall back to status handling — but an
      // envelope must NOT: returning the raw {"iv","data"} map as a success
      // would let every model parser read absent fields and silently produce
      // empty/default records. Fail loudly, exactly as the decrypt-failure
      // catch below does. (The list path's no-key branch cannot leak an
      // envelope: _handleListResponse's `decoded is! List` guard rejects it.)
      if (response.body.isNotEmpty && _isEnvelope(response.body)) {
        throw ApiIntegrityException(
          response.statusCode,
          'No key available to decrypt encrypted response — token cleared mid-flight',
        );
      }
      return _handleResponse(response);
    }
    // Keep the decrypted payload's runtime type until after the status/shape
    // gates below. Casting it to `Map<String, dynamic>` inside the try made a
    // *successfully* decrypted non-object body (e.g. a backend shape change to
    // an array, or a 3xx whose encrypted body is a JSON scalar) land in the
    // catch, where the raw body still looks like an envelope — so it was
    // misreported as an ApiIntegrityException (token/key mismatch). That is a
    // client-side integrity failure that callers like `getUserInfo()`
    // deliberately rethrow, so a backend contract change must never be dressed
    // up as one. Decrypt and status handling first, then validate the shape.
    // Only the AES decryption belongs in this try. A successful decrypt proves
    // the JWT-derived key matched, so any failure here is a genuine token/key
    // mismatch. Parsing the plaintext is a separate step below: a `jsonDecode`
    // FormatException falling into this catch used to mislabel a non-JSON body
    // (plain text, redirect body, shape change) as an ApiIntegrityException,
    // which callers like getUserInfo() deliberately rethrow instead of
    // treating as a clean parse error.
    final String plaintext;
    try {
      final encPayload = jsonDecode(response.body) as Map<String, dynamic>;
      plaintext = EncryptionService.decrypt(encPayload, _derivedKey!);
    } catch (_) {
      // A plain (non-envelope) body is an expected fallback: error responses
      // and encryption-excluded endpoints are never wrapped by the backend.
      // But if the body *is* an envelope and decryption fails, the JWT-derived
      // key no longer matches the one the server used (token rotated or
      // superseded mid-flight). Returning that raw envelope here would let
      // every model parser read it as a valid payload and silently produce
      // empty/default fields. Fail loudly: the typed exception cannot be
      // mistaken for an auth rejection by callers that handle 401s.
      if (_isEnvelope(response.body)) {
        throw ApiIntegrityException(
          response.statusCode,
          'Failed to decrypt encrypted response — token/key mismatch',
        );
      }
      return _handleResponse(response);
    }
    // Decrypting successfully does not make the response a success. The backend
    // wraps every 2xx **and 3xx** body in the AES envelope, so a redirect (or
    // any other non-2xx body that happened to be encrypted) must still go
    // through status handling — otherwise a model parser would consume an
    // error/redirect payload as if it were a valid entity, and a 401 would
    // never fire onUnauthorized to trigger session recovery.
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return _handleResponse(response);
    }
    // Parse the decrypted plaintext on its own. A non-JSON body is a backend
    // shape/content change, not a client-side integrity failure — surface a
    // plain ApiException instead of the rethrown ApiIntegrityException.
    final Object? decrypted;
    try {
      decrypted = jsonDecode(plaintext);
    } catch (_) {
      throw ApiException(
        response.statusCode,
        'Decrypted response is not valid JSON',
      );
    }
    // Every single-object endpoint returns a JSON object. If a backend change
    // made one answer with an array/scalar, an `as Map` cast here would throw an
    // opaque TypeError and the parser would never see the real shape. Fail with
    // a clear ApiException instead — the single-object counterpart of the list
    // shape guard in getList()/_handleListResponse().
    if (decrypted is! Map<String, dynamic>) {
      throw ApiException(
        response.statusCode,
        'Expected a JSON object but got ${decrypted.runtimeType}',
      );
    }
    return decrypted;
  }

  /// Send a credential-bearing POST without following redirects.
  ///
  /// [_guardCredentialTransport] authorizes the *initial* request URI. Dart's
  /// HTTP client follows 3xx responses by default and re-sends the body on
  /// 307/308, which would deliver a plaintext password to whatever host a
  /// redirect names — a host the guard never inspected. Building the request
  /// explicitly lets us pin `followRedirects = false`, so a redirect surfaces
  /// as a non-2xx response (a failed login) instead of an exfiltration. The
  /// body encoding mirrors `http.post`: a String body goes through `body`, a
  /// form map through `bodyFields` (which applies x-www-form-urlencoding).
  Future<http.Response> _sendCredentialPost(
    Uri uri, {
    required Map<String, String> headers,
    String? body,
    Map<String, String>? bodyFields,
  }) async {
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..maxRedirects = 0;
    request.headers.addAll(headers);
    if (bodyFields != null) {
      request.bodyFields = bodyFields;
    } else if (body != null) {
      request.body = body;
    }
    final streamed = await request.send();
    return http.Response.fromStream(streamed);
  }

  Future<Map<String, dynamic>> postRaw(
    String path, {
    Map<String, dynamic>? body,
    CancelToken? cancelToken,
  }) async {
    // `postRaw` is the credential-bearing tier (`POST /token` with the user's
    // username/password in a plain JSON body). Refuse unsafe targets before
    // constructing the request: no socket is opened, no credential is encoded
    // into a body, and AuthService sees an ApiException it already reduces to
    // a failed login. All other verbs carry a JWT, not a plaintext password,
    // and are governed by the AES/JWT layer rather than this guard.
    _guardCredentialTransport(path);
    final uri = Uri.parse('$_baseUrl$path');
    final headers = <String, String>{
      'Content-Type': 'application/json',
    };
    final response = await _httpWithCancel(
      () => _sendCredentialPost(
        uri,
        headers: headers,
        body: body != null ? jsonEncode(body) : null,
      ).timeout(_timeout),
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
  }) async {
    // The Bearer JWT travels in the request headers; judge the same target the
    // login tier guards once onboarding has configured the cleartext policy.
    _guardAuthenticatedTransport(path);
    final headers = <String, String>{
      'Content-Type': 'application/json',
    };
    if (_token != null) {
      headers['Authorization'] = 'Bearer $_token';
    }
    final uri =
        Uri.parse('$_baseUrl$path').replace(queryParameters: queryParams);
    final key = _derivedKey;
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
    if (aad != null && !_isEncryptionExcluded(path)) {
      return _handleResponse(_decodeEnvelope(response, key, aad));
    }
    return _decryptResponse(response);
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
    _guardAuthenticatedTransport(path);
    final uri =
        Uri.parse('$_baseUrl$path').replace(queryParameters: queryParams);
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
    _guardAuthenticatedTransport(path);
    final uri =
        Uri.parse('$_baseUrl$path').replace(queryParameters: queryParams);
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
  }) async {
    final uri =
        Uri.parse('$_baseUrl$path').replace(queryParameters: queryParams);
    // `/token` is encryption-excluded, so a *generic* post() to it carries a
    // plain username/password exactly like postRaw/postForm. The credential
    // guard historically lived only on those two verbs, which left a hole: a
    // caller that routed the login through post() (a natural refactor, since
    // post() already handles excluded paths) could send the password over
    // cleartext to any host with no opt-in. Judge the *effective* request path
    // so a path that rewrites the authority is caught by the same guard.
    //
    // Judge the *endpoint*, not one exact string: [_isCredentialPost] also
    // covers `/token/`, inline query spellings, and any encryption-excluded
    // path whose body is sent plain. A base URL carrying a path prefix (e.g.
    // `http://host/api`) is handled by checking both [path] and `uri.path`.
    // Ordinary paths keep the base URL in the refusal details (see
    // [_guardCredentialTransport]). The credential tier also pins
    // `followRedirects = false` below so a 307/308 cannot re-send the plain
    // password to a host the guard never inspected.
    final excluded = _isEncryptionExcluded(path);
    final credentialPost = _isCredentialPost(path, uri);
    // A body goes out as **plain JSON** whenever no JWT-derived AES key is
    // installed ([_encryptBody] returns the body untouched without a key), not
    // only when the path spells `/token`. An unauthenticated post() to any
    // other path — a login routed through `/auth/login`, say — therefore carries
    // the same plaintext username/password as postRaw. Guarding only the
    // /token-shaped paths left that plain body unguarded: with no JWT,
    // [_guardAuthenticatedTransport] returns immediately and the credential
    // reached whatever host the base URL named, with no visible opt-in (#360).
    // Judge the actual body, not just the endpoint spelling. JWT-bearing posts
    // keep the authenticated-tier rule; excluded paths (which are always plain)
    // remain covered by [credentialPost] as before.
    final plainBody = body != null && (excluded || _derivedKey == null);
    if (credentialPost || plainBody) {
      _guardCredentialTransport(path);
    } else {
      _guardAuthenticatedTransport(path);
    }
    // The backend skips the AES middleware for the excluded paths (see
    // [_isEncryptionExcluded]). Send those bodies plain and read their response
    // plain, mirroring [get]/[getList], so the three-tier model is enforced for
    // every verb rather than only for reads.
    final key = _derivedKey;
    final aad = _aad('POST', uri);
    final requestBody = body != null
        ? (excluded ? body : _encryptBody(body, key, aad))
        : null;
    final encodedBody = requestBody != null ? jsonEncode(requestBody) : null;
    final response = await _httpWithCancel(
      // The initial-URI guard above is worthless if package:http then follows
      // a 3xx and re-sends this body on a 307/308: a compromised/cleartext
      // backend could redirect a plain /token POST to a public host the guard
      // never inspected and harvest the password. Route the credential tier
      // through the redirect-pinned sender (as postRaw/postForm already do);
      // ordinary authenticated posts keep the platform default.
      () => credentialPost
          ? _sendCredentialPost(
              uri,
              headers: _headers,
              body: encodedBody,
            ).timeout(_timeout)
          : http
              .post(
                uri,
                headers: _headers,
                body: encodedBody,
              )
              .timeout(_timeout),
      cancelToken,
    );
    if (aad != null && !excluded) {
      return _handleResponse(_decodeEnvelope(response, key, aad), notifyUnauthorized: uri.path != '/settings/token/refresh');
    }
    return excluded ? _handleResponse(response) : _decryptResponse(response);
  }

  Future<Map<String, dynamic>> postForm(
    String path, {
    required Map<String, String> fields,
    CancelToken? cancelToken,
  }) async {
    // `postForm` is a credential-bearing tier too: form fields are the classic
    // OAuth2 password-grant shape (`username`/`password` in an
    // x-www-form-urlencoded body), and this client already sends a Bearer JWT
    // with them. It must fail closed for the same targets as `postRaw` — guard
    // before constructing the URI so no form body is encoded and no socket is
    // opened for a public or (unopted-in) local-network cleartext target.
    _guardCredentialTransport(path);
    final uri = Uri.parse('$_baseUrl$path');
    final headers = <String, String>{
      'Content-Type': 'application/x-www-form-urlencoded',
    };
    if (_token != null) {
      headers['Authorization'] = 'Bearer $_token';
    }
    final key = _derivedKey;
    final aad = _aad('POST', uri);
    final response = await _httpWithCancel(
      () => _sendCredentialPost(
        uri,
        headers: headers,
        bodyFields: fields,
      ).timeout(_timeout),
      cancelToken,
    );
    // Form posts are never AES-wrapped on the request side; read an excluded
    // path's response plain just like the other verbs.
    if (aad != null && !_isEncryptionExcluded(path)) {
      return _handleResponse(_decodeEnvelope(response, key, aad));
    }
    return _isEncryptionExcluded(path)
        ? _handleResponse(response)
        : _decryptResponse(response);
  }

  Future<Map<String, dynamic>> put(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async {
    _guardAuthenticatedTransport(path);
    final uri =
        Uri.parse('$_baseUrl$path').replace(queryParameters: queryParams);
    final excluded = _isEncryptionExcluded(path);
    final key = _derivedKey;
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
    if (aad != null && !excluded) {
      return _handleResponse(_decodeEnvelope(response, key, aad));
    }
    return excluded ? _handleResponse(response) : _decryptResponse(response);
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
    _guardAuthenticatedTransport(path);
    final uri =
        Uri.parse('$_baseUrl$path').replace(queryParameters: queryParams);
    final excluded = _isEncryptionExcluded(path);
    final key = _derivedKey;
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
    if (aad != null && !excluded) {
      return _handleResponse(_decodeEnvelope(response, key, aad));
    }
    return excluded ? _handleResponse(response) : _decryptResponse(response);
  }

  Future<Map<String, dynamic>> delete(
    String path, {
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async {
    _guardAuthenticatedTransport(path);
    final uri =
        Uri.parse('$_baseUrl$path').replace(queryParameters: queryParams);
    final headers = <String, String>{
      'Content-Type': 'application/json',
    };
    if (_token != null) {
      headers['Authorization'] = 'Bearer $_token';
    }
    final key = _derivedKey;
    final aad = _aad('DELETE', uri);
    final response = await _httpWithCancel(
      () => http.delete(uri, headers: headers).timeout(_timeout),
      cancelToken,
    );
    if (aad != null && !_isEncryptionExcluded(path)) {
      return _handleResponse(_decodeEnvelope(response, key, aad));
    }
    return _isEncryptionExcluded(path)
        ? _handleResponse(response)
        : _decryptResponse(response);
  }

  Stream<Map<String, dynamic>> eventStream(
    String path, {
    required int afterSeq,
    required http.Client client,
    bool follow = true,
  }) async* {
    _guardAuthenticatedTransport(path);
    final uri = Uri.parse(
      '$_baseUrl$path',
    ).replace(queryParameters: {'after_seq': '$afterSeq', 'follow': '$follow'});
    final token = _token;
    final key = _derivedKey;
    final aad = _aad('GET', uri);
    final request = http.Request('GET', uri)
      ..followRedirects = false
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
    request().then((r) {
      if (!completer.isCompleted) completer.complete(r);
    }).catchError((e) {
      if (!completer.isCompleted) completer.completeError(e);
    });
    return completer.future;
  }

  /// The JWT [response]'s request was sent with, or `null` if it had none.
  ///
  /// Every authenticated verb puts the Bearer token in the request headers
  /// ([_headers] or the per-verb header maps), and `http.Response` retains its
  /// originating request, so this recovers the exact token that produced a 401
  /// even while other requests are in flight across a rotation. That per-request
  /// identity is what lets the connection layer reject stale 401s.
  String? _requestToken(http.Response response) {
    final auth = response.request?.headers['Authorization'];
    if (auth != null && auth.startsWith('Bearer ')) {
      return auth.substring(7);
    }
    return null;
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
      onUnauthorized?.call(_errorMessage(response), _requestToken(response));
    }

    throw ApiException(response.statusCode, _errorMessage(response));
  }

  Future<List<dynamic>> getList(
    String path, {
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
  }) async {
    _guardAuthenticatedTransport(path);
    final headers = <String, String>{
      'Content-Type': 'application/json',
    };
    if (_token != null) {
      headers['Authorization'] = 'Bearer $_token';
    }
    final uri =
        Uri.parse('$_baseUrl$path').replace(queryParameters: queryParams);
    final key = _derivedKey;
    final aad = _aad('GET', uri);
    final response = await _httpWithCancel(
      () => http.get(uri, headers: headers).timeout(_timeout),
      cancelToken,
    );

    // Same plain-tier rule as [get]: encryption-excluded routes never wrap
    // their body in an AES envelope, so go straight to status handling.
    if (_isEncryptionExcluded(path)) return _handleListResponse(response);
    if (aad != null) {
      return _handleListResponse(_decodeEnvelope(response, key, aad));
    }
    if (_derivedKey == null || response.body.isEmpty) {
      return _handleListResponse(response);
    }
    // The backend only encrypts 2xx/3xx responses. An error (e.g. 401) arrives
    // as a plain {"detail": ...} body, which cannot be AES-decrypted. Mirror
    // get()/_decryptResponse: fall back to status handling so the real
    // ApiException is thrown and onUnauthorized fires on 401. Without this the
    // decrypt throws a type error and token recovery for list endpoints breaks.
    // Only the AES decryption belongs in this try (see [_decryptResponse]): a
    // successful decrypt proves the key matched, so a failure here is a real
    // token/key mismatch. Decoding the plaintext is a separate step below so a
    // non-JSON body is reported as a plain parse/shape error, not mislabeled as
    // an ApiIntegrityException that callers deliberately rethrow.
    final String plaintext;
    try {
      final encPayload = jsonDecode(response.body) as Map<String, dynamic>;
      plaintext = EncryptionService.decrypt(encPayload, _derivedKey!);
    } catch (_) {
      // Plain error/excluded bodies fall through to status handling as above.
      // An undecryptable envelope, however, must never reach
      // _handleListResponse: it would try to cast the {"iv","data"} map to a
      // List and throw an opaque TypeError (or, for a 2xx, leak the envelope
      // to model parsers). Surface the typed key/token-mismatch error instead.
      if (_isEnvelope(response.body)) {
        throw ApiIntegrityException(
          response.statusCode,
          'Failed to decrypt encrypted response — token/key mismatch',
        );
      }
      return _handleListResponse(response);
    }
    // A body that decrypts is not automatically a success: the backend also
    // encrypts 3xx responses, and handing such a payload to model parsers would
    // silently substitute an error/redirect for the expected list. Keep the
    // same status gate as the single-object path (including 401 recovery).
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return _handleListResponse(response);
    }
    // Parse the decrypted plaintext separately — a non-JSON body is a backend
    // content/shape change, not a client-side integrity failure.
    final Object? decrypted;
    try {
      decrypted = jsonDecode(plaintext);
    } catch (_) {
      throw ApiException(
        response.statusCode,
        'Decrypted response is not valid JSON from $path',
      );
    }
    // Every list endpoint returns a JSON array. If a backend change (or an
    // error/ack envelope arriving under a 2xx) decrypts to an object, wrapping
    // it in a one-element list would hand a foreign map to every model parser
    // and silently yield empty/default records — the exact silent-decode failure
    // this client guards against elsewhere. Fail loudly instead.
    if (decrypted is! List) {
      throw ApiException(
        response.statusCode,
        'Expected a JSON array from $path but got ${decrypted.runtimeType}',
      );
    }
    return decrypted;
  }

  List<dynamic> _handleListResponse(http.Response response) {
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

    if (response.statusCode == 401) {
      onUnauthorized?.call(_errorMessage(response), _requestToken(response));
    }

    throw ApiException(response.statusCode, _errorMessage(response));
  }
}
