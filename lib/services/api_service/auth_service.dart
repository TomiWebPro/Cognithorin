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
    try {
      final response = await _client.postRaw(
        '/token',
        body: {
          'username': username,
          'password': password,
        },
      );
      final token = response['access_token'] as String?;
      if (token != null) {
        _client.setToken(token);
        return true;
      }
      return false;
    } on ApiException {
      return false;
    }
  }

  void logout() {
    _client.setToken(null);
  }

  bool get isLoggedIn => _client.token != null;

  Future<Map<String, dynamic>?> getUserInfo() async {
    try {
      return await _client.get('/users/me');
    } on ApiException {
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
