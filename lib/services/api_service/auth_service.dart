import 'dart:async';

import 'package:http/http.dart' as http;

import 'api_client.dart';
import 'models.dart';

class AuthService {
  final ApiClient _client;

  AuthService(this._client);

  /// Authenticate with `POST /token` (the **login** tier of the three-tier
  /// security model).
  ///
  /// `/token` is in the backend's encryption-exclusion list, so the credentials
  /// must travel as **plain JSON** — never inside the AES-256-GCM `{"iv","data"}`
  /// envelope used for authenticated endpoints. [ApiClient.post] encrypts the
  /// body whenever a JWT is set on the client (e.g. re-authenticating while an
  /// old/expired token is still installed); the backend would then read an
  /// empty `username` from the envelope and reject the login with 401. Use
  /// [ApiClient.postRaw], which always sends a plain, unauthenticated JSON
  /// body and parses the plain response.
  Future<bool> login(String username, String password) async {
    final result = await authenticate(username, password);
    return result != null;
  }

  /// Typed variant of [login]: parses the `POST /token` response into a
  /// [LoginResult] and installs its `access_token` on [ApiClient] (re-deriving
  /// the AES-256-GCM key). Returns `null` on rejected credentials or transport
  /// failure — the same conditions for which [login] returns `false`.
  ///
  /// The credentials still travel through [ApiClient.postRaw] as plain JSON
  /// (the **login** tier, never the AES envelope); the only difference from
  /// [login] is that the typed model is returned to the caller instead of being
  /// reduced to a success flag.
  Future<LoginResult?> authenticate(String username, String password) async {
    try {
      final response = await _client.postRaw(
        '/token',
        body: {
          'username': username,
          'password': password,
        },
      );
      final result = LoginResult.fromJson(response);
      if (result.accessToken.isEmpty) return null;
      _client.setToken(result.accessToken);
      return result;
    } on ApiException {
      // HTTP-level rejection (401 bad credentials, 429 rate limit, …).
      return null;
    } on TimeoutException {
      // Transport failure: the http package's `.timeout(_timeout)` throws a
      // dart:async TimeoutException, not an ApiException. Without this branch
      // a slow/unreachable backend would propagate out of authenticate()/login()
      // despite their documented "null / false on transport failure" contract.
      return null;
    } on http.ClientException {
      // Transport failure: socket/DNS/connection errors from http.post are
      // wrapped in ClientException. Handle it alongside the timeout so every
      // network failure is reported the same way as a rejected credential.
      return null;
    }
  }

  void logout() {
    _client.setToken(null);
  }

  bool get isLoggedIn => _client.token != null;

  /// `GET /users/me` — the authenticated identity probe.
  ///
  /// Returns `null` on an auth rejection ([ApiException], which also fires
  /// `ApiClient.onUnauthorized` for a 401) and on transport failures. The
  /// latter matter here just as they do in [authenticate]: [ApiClient.get]
  /// lets the http package's [TimeoutException] and [http.ClientException]
  /// propagate, so without these branches a slow/unreachable backend would
  /// throw out of `getUserInfo()`/`getUserInfoTyped()` instead of honouring
  /// their documented "null on auth/transport failure" contract.
  ///
  /// An [ApiIntegrityException] is **not** an auth rejection — it is the
  /// AES-256-GCM integrity guard firing on a 2xx envelope that failed to
  /// decrypt with the current JWT-derived key. Catching it with the generic
  /// [ApiException] branch would turn a token/key mismatch into "no user",
  /// silently defeating that guard, so it is rethrown to the caller.
  Future<Map<String, dynamic>?> getUserInfo() async {
    try {
      return await _client.get('/users/me');
    } on ApiIntegrityException {
      rethrow;
    } on ApiException {
      return null;
    } on TimeoutException {
      return null;
    } on http.ClientException {
      return null;
    }
  }

  /// Typed variant of [getUserInfo]: parses the `GET /users/me` response into
  /// a [UserInfo]. Returns `null` on the same auth/transport failures as the
  /// raw method.
  Future<UserInfo?> getUserInfoTyped() async {
    final data = await getUserInfo();
    return data != null ? UserInfo.fromJson(data) : null;
  }

  /// `GET /` — public plain server-info probe.
  ///
  /// The backend's root route is in `EXACT_EXCLUDED`, so [ApiClient.get]
  /// returns the response as plain JSON (no JWT is required and no AES-256-GCM
  /// envelope is wrapped). This gives the root endpoint a dedicated typed
  /// service method alongside the connection layer's own liveness probe.
  Future<BackendInfo> getServerInfo() async =>
      BackendInfo.fromJson(await _client.get('/'));

  /// `GET /health` — public plain heartbeat.
  ///
  /// This is the unauthenticated liveness route the connection layer probes
  /// (`BackendConnectionService._checkHealth`); it needs no JWT and is in the
  /// backend's encryption-exclusion set, so [ApiClient.get] returns plain JSON.
  /// Unlike [getSecuredHealth], this does not verify the JWT/AES channel — it
  /// only reports the server's own status, timestamp and version.
  Future<PublicHealthStatus> getPublicHealth() async =>
      PublicHealthStatus.fromJson(await _client.get('/health'));

  /// `GET /health/secured` — authenticated health probe.
  ///
  /// Requires a valid JWT (unlike the public `/health` used during connect)
  /// and is not in the backend's encryption-exclusion list, so the response
  /// is an AES-256-GCM envelope. [ApiClient.get] sends the Bearer token and
  /// decrypts the body before it reaches [SecuredHealthStatus.fromJson].
  Future<SecuredHealthStatus> getSecuredHealth() async =>
      SecuredHealthStatus.fromJson(
        await _client.get('/health/secured'),
      );
}
