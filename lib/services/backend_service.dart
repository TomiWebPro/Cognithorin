import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_service/api_client.dart';
import 'api_service/models.dart' show BackendInfo;

// BackendInfo now lives with the other response models in api_service/models.dart.
// Re-export it so existing callers importing BackendInfo from this file keep working.
export 'api_service/models.dart' show BackendInfo;

/// Decodes a base64 string that may use either the standard (`+`, `/`) or the
/// URL-safe (`-`, `_`) alphabet.
///
/// The backend encodes onboarding passkeys with Python's
/// `base64.urlsafe_b64encode`, so `-`/`_` are the norm. Passkeys captured by
/// older clients (or pasted from other tools) may still use the standard
/// alphabet. Both decoders agree on every shared character, so trying each in
/// turn covers both formats without corrupting either.
Uint8List _decodeBase64Lenient(String input) {
  final value = input.trim();
  try {
    return base64Url.decode(value);
  } catch (_) {
    return base64.decode(value);
  }
}

class OnboardingPasskey {
  final String host;
  final int port;
  final String username;
  final String password;
  /// Mirrors the backend's `encryption_available` flag from
  /// `/onboarding/passkey` — the reported database-cipher availability, which
  /// can be false when SQLCipher is unavailable (it is not a constant `true`).
  final bool encryptionAvailable;

  OnboardingPasskey({
    required this.host,
    required this.port,
    required this.username,
    required this.password,
    this.encryptionAvailable = true,
  });

  factory OnboardingPasskey.fromJson(Map<String, dynamic> json) =>
      OnboardingPasskey(
        host: json['host'] as String? ?? '',
        port: json['port'] as int? ?? 8000,
        username: json['username'] as String? ?? '',
        password: json['password'] as String? ?? '',
        encryptionAvailable: json['encryption_available'] as bool? ?? true,
      );

  static OnboardingPasskey? decode(String input) {
    try {
      final decoded = utf8.decode(_decodeBase64Lenient(input));
      final json = jsonDecode(decoded) as Map<String, dynamic>;
      return OnboardingPasskey.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  static bool isPasskeyFormat(String input) {
    try {
      _decodeBase64Lenient(input);
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Response of `GET /onboarding/passkey`.
///
/// The backend returns the base64-encoded passkey string plus a base64-encoded
/// PNG QR image of it. The passkey is decoded with [OnboardingPasskey.decode]
/// so the connection screen can auto-fill host/port/credentials.
class OnboardingPasskeyBundle {
  final String passkey;
  final String qrCode;

  const OnboardingPasskeyBundle({
    required this.passkey,
    required this.qrCode,
  });

  factory OnboardingPasskeyBundle.fromJson(Map<String, dynamic> json) =>
      OnboardingPasskeyBundle(
        passkey: json['passkey'] as String? ?? '',
        qrCode: json['qr_code'] as String? ?? '',
      );

  /// The decoded passkey payload, or `null` if the string is malformed.
  OnboardingPasskey? get decodedPasskey => OnboardingPasskey.decode(passkey);

  /// Raw PNG bytes of the QR code, or `null` if `qr_code` is not valid base64.
  Uint8List? get qrCodeBytes {
    try {
      return base64.decode(qrCode);
    } catch (_) {
      return null;
    }
  }
}

/// Service for the backend onboarding passkey endpoints.
///
/// Both endpoints are authenticated (JWT Bearer) but the backend explicitly
/// excludes `/onboarding/*` from the AES-256-GCM encryption middleware, so
/// these calls travel as plain JSON / raw PNG bytes rather than the encrypted
/// envelope used by every other authenticated endpoint.
class OnboardingService {
  final ApiClient _client;

  OnboardingService(this._client);

  /// `GET /onboarding/passkey` — returns the passkey string and its PNG QR.
  ///
  /// This route needs a JWT Bearer token but is excluded from the backend's
  /// encryption middleware, so its JSON body is plain. It goes through
  /// [ApiClient.getPlain] to make the plain-authenticated tier explicit
  /// ([ApiClient.get] also honours the exclusion set, but reads as the
  /// encrypted default at the call site).
  Future<OnboardingPasskeyBundle> getPasskey() async =>
      OnboardingPasskeyBundle.fromJson(
        await _client.getPlain('/onboarding/passkey'),
      );

  /// `GET /onboarding/passkey.qr` — returns the QR as raw PNG bytes.
  Future<Uint8List> getPasskeyQr() =>
      _client.getBytes('/onboarding/passkey.qr');
}

enum ConnectionStatus { disconnected, connecting, connected, failed }

class BackendConnectionService extends ChangeNotifier {
  static const _keySavedUrl = 'backend_url';
  static const _keySecureUsername = 'secure_username';
  static const _keySecurePassword = 'secure_password';

  /// Backend `detail` for a JWT whose `ver` no longer matches the user's
  /// `token_version` — i.e. another session logged in as this user. This is
  /// deliberately NOT handled like an expired token: silently re-logging in
  /// would mint a new JWT and increment `token_version` again, kicking the
  /// other session out in turn. The two sessions would then supersede each
  /// other on every request/health probe forever (login ping-pong) and the
  /// backend's single-session guarantee could never hold.
  static const _supersededDetail = 'Token superseded by another login';

  static bool _isSuperseded(String message) =>
      message.contains(_supersededDetail);

  /// Extract the `detail` from a raw 401 response body (the backend leaves 4xx
  /// bodies plaintext, so no AES decryption is involved here).
  static String _detailOf(http.Response response) {
    try {
      final body = jsonDecode(response.body);
      if (body is Map<String, dynamic>) {
        final detail = body['detail'];
        if (detail is String) return detail;
      }
    } catch (_) {
      // Non-JSON error body — fall through to the reason phrase.
    }
    return response.reasonPhrase ?? '';
  }

  static const _defaultUrls = [
    'http://localhost:4464',
    'http://localhost:8000',
    'http://127.0.0.1:4464',
    'http://127.0.0.1:8000',
    'http://localhost:8080',
    'http://127.0.0.1:8080',
  ];

  String? _savedUrl;
  String? _currentUrl;
  ConnectionStatus _status = ConnectionStatus.disconnected;
  BackendInfo? _backendInfo;
  String? _error;
  String? _token;
  final _secureStorage = const FlutterSecureStorage();
  ApiClient? _apiClient;
  void Function()? onReconnected;

  /// Guards against re-entrant session recovery.
  ///
  /// `onUnauthorized` fires on *any* authenticated 401 — including the
  /// `/users/me` probe that [_tryRecover] itself makes to verify a freshly
  /// re-issued JWT. Without this guard a 401 on that probe would call
  /// `onUnauthorized` again and kick off a second recovery (and a second login)
  /// while the first is still running — a recursive loop that burns attempts
  /// against the backend's login rate limiter and can flip the connection state
  /// back and forth. The callback and [_tryRecover] both check this flag.
  bool _isRecovering = false;

  /// Set when a `401 Token superseded by another login` arrives while a
  /// recovery is in flight. The recovery's own verification probe
  /// (`GET /users/me`) can hit this if a second session wins the race between
  /// the recovery's `POST /token` and that probe. Recovery callers consult this
  /// flag so they don't overwrite the specific "logged in from another
  /// session" disconnect with a generic authentication-failure message.
  bool _supersededDuringRecovery = false;

  /// Latched when a `401 Token superseded by another login` is observed.
  ///
  /// Once set, no JWT may be minted on this client's own initiative: every
  /// `/token` call bumps the backend's `token_version`, so a silent recovery
  /// would evict the session that legitimately replaced this one, which would
  /// then supersede us again on its next request — the login ping-pong described
  /// at [_supersededDetail]. Without a latch, clearing the JWT on supersession
  /// is not enough: the mounted UI keeps calling authenticated endpoints, and
  /// their unauthenticated 401s fire [ApiClient.onUnauthorized] again, spawning
  /// a fresh recovery login. The latch stays set until the user explicitly
  /// reconnects ([tryConnect]/[login]) or [disconnect] is called, so a stray
  /// background 401 after the disconnect can never silently re-login.
  bool _superseded = false;

  /// Monotonic session generation, advanced by every session transition
  /// ([disconnect], [tryConnect], [login], and [_handleSupersession]). A silent
  /// recovery captures it at entry and re-checks after each await: an explicit
  /// disconnect/reconnect or supersession that happens while the recovery's
  /// awaits are in flight must abort it without any state writes. Otherwise a
  /// recovery whose `POST /token` or `/users/me` verification straddles a
  /// `disconnect()` would reinstall the freshly minted
  /// JWT (bumping the backend's `token_version`) and flip the status back to
  /// connected — undoing the user's explicit disconnect while monitoring has
  /// already stopped and credentials have already been cleared.
  int _sessionGeneration = 0;

  String? get savedUrl => _savedUrl;
  String? get currentUrl => _currentUrl;
  ConnectionStatus get status => _status;
  BackendInfo? get backendInfo => _backendInfo;
  String? get error => _error;
  bool get isConnected => _status == ConnectionStatus.connected;
  String? get token => _token;

  /// Normalize a user/QR/saved backend URL before appending endpoint paths.
  ///
  /// Endpoint paths are joined as `'$baseUrl$path'`, so a trailing slash in the
  /// base URL produces `//token`, `//health`, `//users/me`, etc. FastAPI/Starlette
  /// returns 404 for those double-slash paths (it does not collapse them), which
  /// makes login and every health probe fail even though the root `/` probe
  /// succeeded. Strip any trailing slashes once, up front, so each endpoint is
  /// addressed at its canonical path.
  static String _normalizeBaseUrl(String url) =>
      url.trim().replaceFirst(RegExp(r'/+$'), '');

  void setApiClient(ApiClient client) {
    _apiClient = client;
    // Every JWT rotation that goes through ApiClient.setToken — login, token
    // refresh and session recovery — must also update the cached token used by
    // the health monitor's Bearer probes. In particular, after a refresh the
    // old token is near expiry; probing /users/me with it would 401 and kick off
    // a recovery login that bumps token_version, invalidating the fresh token.
    // setToken is idempotent here, so recovery's own setToken call is harmless.
    client.onTokenChanged = (token) {
      _token = token;
    };
    client.onUnauthorized = (message, requestToken) {
      // A 401 belongs to the specific JWT the request was sent with. If that
      // token has since been rotated — by a recovery, a token refresh, or an
      // explicit re-login — this response is stale and must be ignored. Acting
      // on it would either spawn a duplicate recovery (each POST /token bumps
      // token_version and supersedes the JWT the first one just installed) or,
      // on a stale supersession detail, clear a freshly re-logged-in session.
      // This is the same guard _checkHealth applies to its /users/me probe via
      // probeToken; here ApiClient carries the per-request token in the
      // callback because many authenticated calls can be in flight at once.
      if (requestToken != _token) return;
      // Supersession must be classified *before* the [_isRecovering] guard: a
      // recovery's own verification probe (GET /users/me) can 401 with this
      // detail, and discarding it would leave the just-minted token installed
      // and report a generic failure while another session owns the account.
      if (_isSuperseded(message)) {
        _handleSupersession();
        return;
      }
      // Any other 401 during recovery belongs to the recovery's own probe;
      // ignore it so we don't spawn a nested recovery (or let its `then`
      // clobber the in-flight recovery's result). See [_isRecovering].
      // A latched supersession likewise forbids any silent re-login: until the
      // user explicitly reconnects, the session that replaced this one owns
      // the account and must not be evicted by a background 401's recovery.
      if (_isRecovering || _superseded) return;
      // Capture the generation at the moment recovery starts. If an explicit
      // session transition happens while it is in flight, the recovery aborts
      // without touching state and this handler must not write a stale
      // "Authentication failed" disconnect over the new session either.
      final generation = _sessionGeneration;
      _tryRecover().then((recovered) {
        if (generation != _sessionGeneration) return;
        if (!recovered && !_supersededDuringRecovery) {
          _status = ConnectionStatus.disconnected;
          _error = 'Authentication failed';
          notifyListeners();
        }
      });
    };
  }

  void setToken(String? token) {
    _token = token;
  }

  Future<void> saveCredentials(String username, String password) async {
    await _secureStorage.write(key: _keySecureUsername, value: username);
    await _secureStorage.write(key: _keySecurePassword, value: password);
  }

  Future<(String?, String?)> loadCredentials() async {
    final username = await _secureStorage.read(key: _keySecureUsername);
    final password = await _secureStorage.read(key: _keySecurePassword);
    return (username, password);
  }

  Future<void> clearCredentials() async {
    await _secureStorage.delete(key: _keySecureUsername);
    await _secureStorage.delete(key: _keySecurePassword);
  }

  Future<void> loadSavedUrl() async {
    final prefs = await SharedPreferences.getInstance();
    _savedUrl = prefs.getString(_keySavedUrl);
  }

  Future<bool> tryConnect(String url, {String? username, String? password}) async {
    // An explicit (re)connect is the only thing that clears a supersession
    // latch: a fresh login legitimately becomes the newest session. Advancing
    // the generation also invalidates any silent recovery still in flight, so
    // this new connection cannot be clobbered by that recovery's stale result.
    _sessionGeneration++;
    _superseded = false;
    final base = _normalizeBaseUrl(url);
    _status = ConnectionStatus.connecting;
    _currentUrl = base;
    _error = null;
    notifyListeners();

    try {
      final uri = Uri.parse(base);
      final response = await http.get(uri).timeout(
        const Duration(seconds: 5),
      );

      if (response.statusCode != 200) {
        _status = ConnectionStatus.failed;
        _error = 'Server returned status ${response.statusCode}';
        notifyListeners();
        return false;
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      _backendInfo = BackendInfo.fromJson(data);

      if (username != null && password != null) {
        final token = await login(username, password);
        if (token == null) {
          _status = ConnectionStatus.failed;
          _error = 'Authentication failed';
          notifyListeners();
          return false;
        }
        _token = token;

        final authUri = Uri.parse('$base/users/me');
        final authResponse = await http.get(
          authUri,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
        ).timeout(const Duration(seconds: 5));

        if (authResponse.statusCode != 200) {
          _status = ConnectionStatus.failed;
          _error = 'Authenticated channel not available';
          notifyListeners();
          return false;
        }
      }

      _status = ConnectionStatus.connected;
      notifyListeners();
      return true;
    } catch (e) {
      _status = ConnectionStatus.failed;
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<String?> autoDetect() async {
    final results = await Future.wait(
      _defaultUrls.map((url) => tryConnect(url)),
    );
    for (int i = 0; i < _defaultUrls.length; i++) {
      if (results[i]) {
        // tryConnect() writes _currentUrl/_status both at its start and again
        // when its probe finishes. With six probes in flight those writes race,
        // so once Future.wait completes the shared state describes whichever
        // probe finished last — not the backend we actually detected. The
        // caller logs in right after this returns, and login()/the /health and
        // /users/me probes all read _currentUrl. Re-apply the winning URL's
        // state here so POST /token is sent to the reachable backend instead of
        // an arbitrary last-probed address (which would 404/refuse the login).
        final detected = _normalizeBaseUrl(_defaultUrls[i]);
        _currentUrl = detected;
        _status = ConnectionStatus.connected;
        _error = null;
        notifyListeners();
        return detected;
      }
    }
    return null;
  }

  Future<void> saveUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final base = _normalizeBaseUrl(url);
    await prefs.setString(_keySavedUrl, base);
    _savedUrl = base;
    _currentUrl = base;
  }

  Future<void> clearSavedUrl() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keySavedUrl);
    _savedUrl = null;
  }

  Timer? _monitorTimer;

  void startMonitoring() {
    _monitorTimer?.cancel();
    _monitorTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _checkHealth(),
    );
  }

  void stopMonitoring() {
    _monitorTimer?.cancel();
    _monitorTimer = null;
  }

  void _setDisconnected({String? error}) {
    _status = ConnectionStatus.disconnected;
    _backendInfo = null;
    // A specific error already gathered during the health probe (e.g. the
    // status code from a failed authenticated /users/me check) is more useful
    // to the user than the generic fallback. Keep it when one was supplied.
    _error = error ?? 'Connection lost';
    notifyListeners();
  }

  /// Enter the superseded state from either [ApiClient.onUnauthorized] or the
  /// 5s health probe: record the in-flight-recovery signal, latch supersession
  /// so no silent recovery can mint another JWT, clear the JWT so no further
  /// authenticated calls are made with it, and disconnect with the specific
  /// reason. See [_superseded] and [_supersededDetail].
  void _handleSupersession() {
    if (_isRecovering) _supersededDuringRecovery = true;
    _superseded = true;
    // Supersession is a session transition just like disconnect/tryConnect/login:
    // advance the generation so any explicit login or recovery whose awaited
    // POST /token is still in flight aborts instead of reinstalling a freshly
    // minted JWT on top of this latched session. Without this, login() captures
    // generation G, a 401 latches supersession (generation unchanged), and the
    // login's post-await check at G still passes: it installs its token, returns
    // it to the caller which shows "connected", yet _superseded stays true so no
    // recovery can ever run again — and the POST bumped the backend's
    // token_version, evicting the session that legitimately replaced us.
    _sessionGeneration++;
    _token = null;
    _apiClient?.setToken(null);
    _setDisconnected(error: 'Logged in from another session');
  }

  Future<void> _checkHealth() async {
    if (_currentUrl == null) return;

    try {
      final healthUri = Uri.parse('$_currentUrl/health');
      final healthResponse = await http.get(healthUri).timeout(
        const Duration(seconds: 3),
      );

      if (healthResponse.statusCode != 200) {
        if (_status == ConnectionStatus.connected) {
          _setDisconnected();
        }
        return;
      }

      if (_token == null) {
        return;
      }
      // A session recovery (started either by onUnauthorized or by an earlier
      // probe) owns connection state until it finishes. This 5s timer keeps
      // firing while recovery's loadCredentials()/POST /token are in flight,
      // and at that point _token still holds the OLD (401-ing) JWT. Probing
      // /users/me with it would get another 401: _tryRecover() returns false
      // on the re-entrancy guard, then this probe disconnects with
      // "Authentication lost" (or clears the JWT on a supersession detail),
      // only for the recovering call to flip the state back to connected — a
      // disconnect flash and, on a supersession, a fresh login that evicts the
      // session which legitimately replaced this one. Supersession during
      // recovery is already detected by onUnauthorized on the recovery's own
      // verification probe, so bailing here is both safe and sufficient.
      if (_isRecovering) return;

      try {
        final authUri = Uri.parse('$_currentUrl/users/me');
        // Capture the JWT this probe is actually sent with. ApiClient.onTokenChanged
        // updates _token on every rotation (recovery, SettingsService.refreshToken,
        // supersession clearing it), so comparing it after the await tells us
        // whether this response still describes the current session.
        final probeToken = _token;
        final authResponse = await http.get(
          authUri,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $probeToken',
          },
        ).timeout(const Duration(seconds: 3));

        // Another in-flight authenticated call can hit a 401 and start a
        // recovery *while* this /users/me request is awaited. Recovery mints a
        // new JWT (bumping the backend's token_version) and installs it through
        // ApiClient.setToken, which fires onTokenChanged and changes _token.
        // This probe's Bearer header was built from the old [probeToken], so its
        // response is now stale — in particular its 401 is expected and must
        // NOT start a second recovery: another POST /token would bump
        // token_version again and supersede the JWT recovery just installed,
        // restarting the login ping-pong. The [_isRecovering] bail below only
        // covers a recovery still in flight when the response is processed; if
        // it already finished, the token comparison is the reliable signal.
        // Token refresh has the same shape: a 401 on the old token is expected
        // once a fresh one has been installed, and needs no recovery at all.
        if (_token != probeToken) return;

        // A recovery that is still in flight owns connection state until it
        // finishes, and a latched supersession has already disconnected with a
        // specific reason. Leave both alone and let the owner resolve state.
        if (_isRecovering || _superseded) return;

        if (authResponse.statusCode == 200) {
          if (_status != ConnectionStatus.connected) {
            _status = ConnectionStatus.connected;
            _error = null;
            notifyListeners();
          }
        } else if (authResponse.statusCode == 401) {
          if (_isSuperseded(_detailOf(authResponse))) {
            _handleSupersession();
            return;
          }
          // A supersession seen by an overlapping call (callback or probe) has
          // already disconnected with the specific reason. Don't start a
          // recovery with the now-cleared token, and don't overwrite that
          // reason with a generic authentication failure.
          if (_superseded) return;
          // Track the generation across recovery: an explicit disconnect while
          // it is in flight invalidates its result, so this probe must not write
          // a stale "Authentication lost" over the new session state.
          final generation = _sessionGeneration;
          final recovered = await _tryRecover();
          if (generation != _sessionGeneration) return;
          // A supersession handled by onUnauthorized during recovery has
          // already cleared the token and disconnected with the specific
          // reason; don't overwrite it with a generic message here.
          if (!recovered && !_supersededDuringRecovery && !_superseded) {
            _error = 'Authentication lost';
            // Notify unconditionally, matching the onUnauthorized callback's
            // failure handler: when an earlier probe already moved us to
            // disconnected, skipping notifyListeners() left listeners showing
            // the stale previous error instead of "Authentication lost".
            _status = ConnectionStatus.disconnected;
            notifyListeners();
          }
        } else {
          // The authenticated probe failed with a non-401 HTTP error. Preserve
          // the actual status code through the disconnect instead of letting
          // _setDisconnected() overwrite it with 'Connection lost'. Notify in
          // the already-disconnected case too, so listeners still observe the
          // more specific message.
          final message = 'API error: ${authResponse.statusCode}';
          if (_status == ConnectionStatus.connected) {
            _setDisconnected(error: message);
          } else {
            _error = message;
            notifyListeners();
          }
        }
      } on Exception catch (_) {
        if (_status == ConnectionStatus.connected) {
          _setDisconnected();
        }
      }
    } catch (_) {
      if (_status == ConnectionStatus.connected) {
        _setDisconnected();
      }
    }
  }

  Future<bool> _tryRecover() async {
    // Never run two recoveries at once. The callback above already skips while
    // this flag is set; this check also covers a direct call from the health
    // monitor overlapping an in-flight recovery. A latched supersession is an
    // absolute bar on silent recovery — only an explicit reconnect clears it.
    if (_superseded) return false;
    if (_isRecovering) return false;
    _isRecovering = true;
    _supersededDuringRecovery = false;
    final generation = _sessionGeneration;
    try {
      return await _recoverSession(generation);
    } finally {
      _isRecovering = false;
    }
  }

  /// Actual recovery work, run under the [_isRecovering] guard by [_tryRecover].
  ///
  /// [generation] is the session generation captured at entry. An explicit
  /// disconnect/reconnect advanced it at any await below; that ends this
  /// recovery immediately, without installing a JWT or changing connection
  /// state, so the user's explicit action stays authoritative.
  Future<bool> _recoverSession(int generation) async {
    final creds = await loadCredentials();
    if (generation != _sessionGeneration) return false;
    final username = creds.$1;
    final password = creds.$2;
    if (username == null || password == null || _currentUrl == null) {
      return false;
    }

    try {
      final uri = Uri.parse('$_currentUrl/token');
      final response = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': username, 'password': password}),
      ).timeout(const Duration(seconds: 5));

      if (generation != _sessionGeneration) return false;
      if (response.statusCode != 200) return false;

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final newToken = data['access_token'] as String?;
      if (newToken == null) return false;

      // A supersession may have been latched by another in-flight authenticated
      // call while loadCredentials()/POST /token were in flight (before this
      // point the latch check only ran once, at _tryRecover entry). The latch is
      // an absolute bar on minting/installing a JWT: installing this one would
      // bump token_version and evict the session that legitimately replaced us,
      // restarting the login ping-pong. Discard it and leave the disconnect
      // _handleSupersession() already performed intact.
      if (_superseded || _supersededDuringRecovery) return false;
      // An explicit disconnect/reconnect during the login POST must win: never
      // reinstall the just-minted JWT onto a client that was told to clear it.
      if (generation != _sessionGeneration) return false;

      _token = newToken;
      _apiClient?.setToken(newToken);

      try {
        await _apiClient!.get('/users/me');
      } on ApiException {
        // A real auth rejection (including a supersession, handled through
        // onUnauthorized) means the freshly minted token was refused — this
        // recovery genuinely failed.
        return false;
      } catch (_) {
        // A transport-level failure (timeout / socket error) on the verification
        // probe is inconclusive, not a rejection: `POST /token` just succeeded
        // above and the new token is already installed, so it is valid. Treating
        // it as a failed recovery would disconnect with "Authentication failed"
        // / "Authentication lost" while holding a working token, until the next
        // 5s /users/me probe reconnects — a spurious disconnect flash with a
        // misleading reason. Let the health monitor do the real verification.
      }

      // Re-check after the verification probe: a supersession can be latched by
      // another still-in-flight call in the meantime. Never flip back to
      // connected (or fire onReconnected) once a session has legitimately
      // replaced this one.
      if (_superseded || _supersededDuringRecovery) return false;
      // Likewise after the verification probe: an explicit disconnect while it
      // was in flight must not be undone by flipping back to connected.
      if (generation != _sessionGeneration) return false;

      _status = ConnectionStatus.connected;
      _error = null;
      notifyListeners();
      onReconnected?.call();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// `POST /token` (the **login** tier — plain JSON, never the AES envelope).
  ///
  /// The returned JWT stays in memory only: it is the source of the AES-256-GCM
  /// key and is deliberately not written to secure storage. On restart the app
  /// re-logins with the stored credentials, which yields a fresh JWT (and key).
  Future<String?> login(String username, String password) async {
    if (_currentUrl == null) return null;
    // Explicit user login clears a prior supersession latch. Silent recovery
    // (which POSTs /token directly in _recoverSession) never reaches here.
    // Advancing the generation also aborts any recovery still in flight, so its
    // stale result cannot overwrite this newly established session.
    _sessionGeneration++;
    _superseded = false;
    // Capture the generation this login owns. _recoverSession re-checks it after
    // every await so an explicit session transition mid-flight cannot be undone
    // by stale work; login() must do the same. Without this, a disconnect() (or
    // a second tryConnect()/login()) during the in-flight POST /token advances
    // the generation, but the old POST still returns 200 and reinstalls its JWT
    // via setToken — re-deriving the AES key, overwriting the cached _token, and
    // handing that stale token back to the caller, which then restarts monitoring
    // and re-saves credentials. That undoes the explicit disconnect and bumps the
    // backend's token_version, superseding any newer session's JWT.
    final generation = _sessionGeneration;
    try {
      final body = <String, dynamic>{'username': username, 'password': password};
      final headers = <String, String>{'Content-Type': 'application/json'};

      final uri = Uri.parse('$_currentUrl/token');
      // Bound the login-tier POST like every other probe in this service (root,
      // /users/me, heartbeat and recovery login all use a 5s timeout). Without
      // it a backend that accepts the connection but never answers /token
      // leaves tryConnect()/autoDetect() hanging forever in "connecting", with
      // no onUnauthorized or status change to break the UI out of that state.
      final response = await http.post(
        uri,
        headers: headers,
        body: jsonEncode(body),
      ).timeout(const Duration(seconds: 5));

      // An explicit disconnect/reconnect (or another login) while the POST was
      // in flight advanced the generation and already cleared the JWT. Discard
      // this response: never reinstall its token, and return null so neither
      // caller (tryConnect/_login) writes it back, re-saves credentials or
      // restarts monitoring on top of the newer session state. A supersession
      // latched during the POST (e.g. another session logged in) likewise bars
      // installing a token: that POST already bumped the backend's token_version,
      // and installing this JWT would evict the legitimate session and leave a
      // latched-but-connected client that can never recover. _recoverSession
      // performs the same latch re-check after its POST /token.
      if (generation != _sessionGeneration || _superseded) return null;

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final token = data['access_token'] as String?;
        if (token != null) {
          // Installing the JWT here is what derives the AES-256-GCM key on the
          // shared ApiClient, so the authenticated tier is ready immediately
          // after the login-tier POST /token. Every other auth path does this
          // (AuthService.authenticate, token refresh, session recovery); doing
          // it here too keeps the three-tier model consistent instead of relying
          // on each caller to remember a separate setToken() call. The notify is
          // idempotent, so callers that also call setToken() remain correct.
          _apiClient?.setToken(token);
        }
        return token;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  void disconnect() {
    // Invalidate any silent recovery whose awaits are still in flight: without
    // this generation bump, a recovery whose POST /token or /users/me probe
    // completes after the disconnect would reinstall a JWT and flip the status
    // back to connected, while monitoring is stopped and credentials cleared.
    _sessionGeneration++;
    stopMonitoring();
    clearCredentials();
    _superseded = false;
    _status = ConnectionStatus.disconnected;
    _currentUrl = null;
    _backendInfo = null;
    _error = null;
    _token = null;
    _apiClient?.setToken(null);
    notifyListeners();
  }
}
