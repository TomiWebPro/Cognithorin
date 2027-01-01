import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../l10n/l10n.dart';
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
  /// The exact backend URL for which the user ticked the visible cleartext-LAN
  /// opt-in. Persisted so startup restore can re-apply the same narrowly scoped
  /// decision *before* it re-posts stored credentials; a URL that does not
  /// match this one exactly never inherits the consent.
  static const _keyCleartextOptInTarget = 'lan_cleartext_optin_target';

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
  /// The URL-scoped cleartext decision rehydrated by [loadSavedUrl], exposed so
  /// the connect screen can show the same visible opt-in state after a restart.
  /// `null` means no decision was recorded; `''` means a decision was recorded
  /// but no URL was approved. Neither matches a real target, so callers must
  /// compare it to the exact URL before treating it as consent.
  String? get cleartextOptInTarget => _cleartextOptInTarget;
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

  /// Explicit, narrowly scoped development opt-in for sending credentials over
  /// plain HTTP to a local-network (RFC1918/link-local) backend.
  ///
  /// `null` means the onboarding flow has not configured the policy yet; callers
  /// that drive the service directly (unit tests, programmatic callers) keep
  /// their historical behaviour. Onboarding sets this before a LAN probe or
  /// login carries a username/password, so a cleartext local-network target is
  /// refused until the user deliberately turns the visible opt-in on. Once
  /// configured, the shared [TransportSecurity] policy also keeps public hosts
  /// and malformed URLs ineligible regardless of the opt-in value.
  bool? _allowLocalNetworkCleartextCredentials;

  /// The target the persisted opt-in applies to, if any. Kept in memory as well
  /// as in SharedPreferences so a restart that hydrates the saved URL can tell
  /// "the user approved this exact URL" from "an unrelated approval exists".
  String? _cleartextOptInTarget;

  void setAllowLocalNetworkCleartextCredentials(bool enabled) {
    _allowLocalNetworkCleartextCredentials = enabled;
    // Keep the ApiClient's own credential tier (postRaw/AuthService) in step
    // with the connection layer, so one user decision governs both paths.
    _apiClient?.setAllowLocalNetworkCleartextCredentials(enabled);
  }

  /// Persist (or clear) the URL-scoped visible cleartext opt-in.
  ///
  /// Called by onboarding whenever the user's decision changes. Startup restore
  /// rehydrates this through [loadSavedUrl] *before* it posts stored credentials,
  /// so a backend the user explicitly approved keeps working across restarts
  /// while every other cleartext target — including all public hosts — stays
  /// refused. Passing `null` revokes a previous approval for that target.
  Future<void> saveCleartextOptInTarget(String? target) async {
    _cleartextOptInTarget = target;
    final prefs = await SharedPreferences.getInstance();
    // Always write the key — including the empty string for "no approval".
    // Its *presence* is what distinguishes a decision actually recorded during
    // onboarding from a programmatic caller that never configured the policy.
    await prefs.setString(_keyCleartextOptInTarget, target ?? '');
  }

  /// Apply the persisted decision to both credential-enforcement points.
  ///
  /// Runs from [loadSavedUrl], which the app host calls before its startup
  /// restore. Leaving the policy unconfigured there would fall through to the
  /// permissive default for programmatic callers and silently post stored
  /// credentials to any saved cleartext URL (#360). A saved loopback or HTTPS
  /// URL is unaffected: [TransportSecurity] allows those regardless of this
  /// flag, so only non-loopback cleartext targets actually change behaviour.
  void _restoreCredentialTransportPolicy() {
    final saved = _savedUrl;
    if (saved == null) return;
    final decision = _cleartextOptInTarget;
    if (decision == null) {
      // No decision key exists at all — an install upgraded from a version
      // before the visible opt-in was added, or prefs only partially restored.
      // Any saved cleartext non-loopback backend (LAN *or* public) has no
      // recorded consent, so re-posting the stored username/password to it
      // before any screen opens would silently send a plaintext credential to
      // a non-loopback host (#360). Fail closed for every such target.
      //
      // Judge this with the same policy the credential POST uses, with the
      // opt-in off: [TransportSecurity] allows loopback (and HTTPS, excluded by
      // the scheme check below) regardless of the flag, but refuses LAN, public
      // and malformed cleartext targets. Checking only the LAN zone here left a
      // saved public-cleartext URL unconfigured, so startup fell through to the
      // permissive programmatic default and posted stored credentials to a
      // public host with no decision ever recorded.
      final uri = Uri.tryParse(saved);
      if (uri != null &&
          uri.scheme.toLowerCase() == 'http' &&
          !TransportSecurity.allowsCredentials(
            saved,
            allowLocalNetworkCleartext: false,
          )) {
        _allowLocalNetworkCleartextCredentials = false;
        _apiClient?.setAllowLocalNetworkCleartextCredentials(false);
      }
      return;
    }
    final approved = decision.isNotEmpty && decision == saved;
    _allowLocalNetworkCleartextCredentials = approved;
    _apiClient?.setAllowLocalNetworkCleartextCredentials(approved);
  }

  /// Fail closed before a plaintext credential is encoded into a request.
  ///
  /// Runs in both credential-bearing paths ([_requestToken] and
  /// [_recoverSession]) because they use a candidate [base] that may differ
  /// from the committed ApiClient base URL — routing them through
  /// `ApiClient.postRaw` would guard the wrong target during a retarget.
  void _guardCredentialTransport(String base) {
    final optIn = _allowLocalNetworkCleartextCredentials;
    if (optIn == null) return; // Policy not configured by onboarding yet.
    final url = '$base/token';
    if (!TransportSecurity.allowsCredentials(
      url,
      allowLocalNetworkCleartext: optIn,
    )) {
      throw CleartextCredentialsBlocked(url, TransportSecurity.hostZone(url));
    }
  }

  /// Fail closed before a Bearer-JWT probe is sent by this service's *raw*
  /// `http.get` calls, which bypass `ApiClient`'s authenticated-tier guard.
  ///
  /// The staged-login identity check ([tryConnect]) and the 5s health monitor
  /// ([_checkHealth]) build their own `/users/me` requests because the candidate
  /// URL can differ from the committed ApiClient base. The JWT is itself a
  /// credential (and the AES-key source on every authenticated endpoint), so
  /// sending it over cleartext HTTP to a public host would defeat the login
  /// guard that created it.
  ///
  /// Mirrors `ApiClient._guardAuthenticatedTransport`: it only runs once
  /// onboarding has configured a transport decision (the opt-in field is
  /// non-null), so programmatic callers and tests that seed a public URL without
  /// a decision keep their historical behaviour. Once a decision exists, the
  /// absolute public-cleartext refusal applies to every raw JWT probe. Loopback
  /// and HTTPS are always eligible; a cleartext LAN target was already approved
  /// at the password tier before a JWT could exist, so LAN consent is not
  /// re-decided here — this tier adds only the public-host "never" rule.
  void _guardAuthenticatedTransport(String base) {
    final optIn = _allowLocalNetworkCleartextCredentials;
    if (optIn == null) return; // Policy not configured by onboarding yet.
    final url = '$base/users/me';
    if (!TransportSecurity.allowsCredentials(
      url,
      allowLocalNetworkCleartext: true,
    )) {
      throw CleartextCredentialsBlocked(url, TransportSecurity.hostZone(url));
    }
  }

  /// Send a credential-bearing `POST /token` without following redirects.
  ///
  /// [_guardCredentialTransport] authorizes the *initial* URI, but `package:http`
  /// follows 3xx redirects by default and re-sends the body on 307/308. A
  /// compromised or on-path backend on a cleartext LAN link could answer the
  /// login POST with a redirect to a public host the guard never inspected and
  /// harvest the plaintext username/password. Building the request explicitly
  /// pins `followRedirects = false`, matching `ApiClient`'s credential tier
  /// (`postRaw`/`postForm`): a redirect becomes a failed login rather than an
  /// exfiltration. The body encoding mirrors top-level `http.post`.
  Future<http.Response> _sendCredentialPost(
    Uri uri, {
    required String username,
    required String password,
  }) async {
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..maxRedirects = 0;
    request.headers['Content-Type'] = 'application/json';
    request.body = jsonEncode({'username': username, 'password': password});
    final streamed = await request.send();
    return http.Response.fromStream(streamed);
  }

  void setApiClient(ApiClient client) {
    _apiClient = client;
    // A client attached after the user opted in inherits the decision; a
    // freshly constructed service (or a test that never opts in) stays on the
    // legacy path rather than silently broadening permissions.
    final optIn = _allowLocalNetworkCleartextCredentials;
    if (optIn != null) client.setAllowLocalNetworkCleartextCredentials(optIn);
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

  Map<String, dynamic>? _pendingSession;

  void installConnectedSession(ApiClient client) {
    final connectedToken = token;
    final session = _pendingSession;
    if (session != null && session['access_token'] == connectedToken) {
      client.installSession(session);
      _pendingSession = null;
    } else {
      client.setToken(connectedToken);
    }
  }

  void setToken(String? token) {
    _token = token;
  }

  Future<void> _credentialWrites = Future.value();

  Future<void> _queueCredentialWrite(Future<void> Function() write) {
    final operation = _credentialWrites.then((_) => write());
    // Keep the queue usable if an earlier storage operation failed.
    _credentialWrites = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> saveCredentials(String username, String password) =>
      _queueCredentialWrite(() async {
        await _secureStorage.write(key: _keySecureUsername, value: username);
        await _secureStorage.write(key: _keySecurePassword, value: password);
      });

  Future<(String?, String?)> loadCredentials() async {
    await _credentialWrites;
    final username = await _secureStorage.read(key: _keySecureUsername);
    final password = await _secureStorage.read(key: _keySecurePassword);
    return (username, password);
  }

  Future<void> clearCredentials() => _queueCredentialWrite(() async {
    await _secureStorage.delete(key: _keySecureUsername);
    await _secureStorage.delete(key: _keySecurePassword);
  });

  Future<void> loadSavedUrl() async {
    final prefs = await SharedPreferences.getInstance();
    _savedUrl = prefs.getString(_keySavedUrl);
    _cleartextOptInTarget = prefs.getString(_keyCleartextOptInTarget);
    // Startup restore calls this before tryConnect with stored credentials.
    // Configure the policy from the persisted, URL-scoped decision now so an
    // unapproved cleartext target fails closed instead of inheriting the
    // "policy not configured yet" permissive default.
    _restoreCredentialTransportPolicy();
  }

  /// Probe a backend root without mutating the live session.
  ///
  /// Auto-detection runs several of these concurrently, and an explicit
  /// connection attempt must be able to inspect a candidate before committing
  /// it. Keeping the result local prevents a losing probe from replacing the
  /// current URL, backend info or error.
  Future<({BackendInfo? info, String? error})> _probeRoot(String base) async {
    try {
      final response = await http
          .get(Uri.parse(base))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) {
        return (
          info: null,
          error: tr('Server returned status {0}', [response.statusCode]),
        );
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      return (info: BackendInfo.fromJson(data), error: null);
    } catch (e) {
      return (info: null, error: e.toString());
    }
  }

  /// Request a JWT for [base] without installing it on the shared client.
  ///
  /// [tryConnect] stages this token until `/users/me` accepts it. A standalone
  /// [login] installs the returned token itself, preserving its existing
  /// contract.
  Future<Map<String, dynamic>?> _requestToken(
    String base,
    String username,
    String password,
    int generation,
  ) async {
    // Outside the try: a transport refusal is a deliberate, visible security
    // decision, not a network failure to be reduced to a generic null token.
    // No request body is built and no socket is opened on this path.
    _guardCredentialTransport(base);
    try {
      final response = await _sendCredentialPost(
        Uri.parse('$base/token'),
        username: username,
        password: password,
      ).timeout(const Duration(seconds: 5));

      // A newer explicit session transition owns the shared state now. Never
      // hand this stale token back to its caller for installation.
      if (generation != _sessionGeneration || _superseded) return null;
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      return data['access_token'] is String ? data : null;
    } catch (_) {
      return null;
    }
  }

  void _failConnectionAttempt({
    required String? previousUrl,
    required BackendInfo? previousInfo,
    required String? previousToken,
    required String error,
  }) {
    _currentUrl = previousUrl;
    _backendInfo = previousInfo;
    _token = previousToken;
    _status = ConnectionStatus.failed;
    _error = error;
    notifyListeners();
  }

  Future<bool> tryConnect(
    String url, {
    String? username,
    String? password,
  }) async {
    // Snapshot the committed session before exposing a candidate. A rejected
    // reconnect must leave the live URL/info/token untouched: the ApiClient can
    // still be serving that session from the dashboard underneath Settings.
    final previousUrl = _currentUrl;
    final previousInfo = _backendInfo;
    final previousToken = _token;

    // An explicit (re)connect is the only thing that clears a supersession
    // latch: a fresh login legitimately becomes the newest session. Advancing
    // the generation also invalidates any silent recovery still in flight, so
    // this new connection cannot be clobbered by that recovery's stale result.
    _sessionGeneration++;
    final generation = _sessionGeneration;
    _superseded = false;
    final base = _normalizeBaseUrl(url);
    _status = ConnectionStatus.connecting;
    _currentUrl = base;
    _error = null;
    notifyListeners();

    try {
      final probe = await _probeRoot(base);
      if (generation != _sessionGeneration) return false;
      if (probe.info == null) {
        _failConnectionAttempt(
          previousUrl: previousUrl,
          previousInfo: previousInfo,
          previousToken: previousToken,
          error: probe.error ?? 'Could not reach backend',
        );
        return false;
      }

      Map<String, dynamic>? candidateSession;
      if (username != null && password != null) {
        candidateSession = await _requestToken(
          base,
          username,
          password,
          generation,
        );
        if (generation != _sessionGeneration) return false;
        if (candidateSession == null) {
          _failConnectionAttempt(
            previousUrl: previousUrl,
            previousInfo: previousInfo,
            previousToken: previousToken,
            error: 'Authentication failed',
          );
          return false;
        }

        // The candidate JWT came from the guarded password tier, but this
        // identity check is a raw `http.get` that bypasses ApiClient's
        // authenticated transport guard. Apply the same scoped public-cleartext
        // refusal before putting the Bearer token on the wire.
        _guardAuthenticatedTransport(base);
        final authUri = Uri.parse('$base/users/me');
        final candidateClient = ApiClient()..installSession(candidateSession);
        final rawIdentity = await http
            .get(
              authUri,
              headers: {
                'Content-Type': 'application/json',
                'Authorization': "Bearer ${candidateSession['access_token']}",
              },
            )
            .timeout(const Duration(seconds: 5));
        final authResponse = candidateClient.decodeIdentityResponse(rawIdentity, authUri);
        if (generation != _sessionGeneration) return false;

        if (authResponse.statusCode != 200) {
          _failConnectionAttempt(
            previousUrl: previousUrl,
            previousInfo: previousInfo,
            previousToken: previousToken,
            error: 'Authenticated channel not available',
          );
          return false;
        }
      }

      if (generation != _sessionGeneration) return false;

      // Commit only after every required check succeeds. The candidate JWT is
      // deliberately not installed on the ApiClient here: its base URL still
      // belongs to the previous session until the caller performs the explicit
      // hand-off. Installing it early could send backend B's token to backend A.
      _backendInfo = probe.info;
      if (candidateSession != null) {
        _pendingSession = candidateSession;
        _token = candidateSession['access_token'] as String;
      }
      _status = ConnectionStatus.connected;
      notifyListeners();
      return true;
    } catch (e) {
      if (generation != _sessionGeneration) return false;
      _failConnectionAttempt(
        previousUrl: previousUrl,
        previousInfo: previousInfo,
        previousToken: previousToken,
        error: e.toString(),
      );
      return false;
    }
  }

  Future<String?> autoDetect() async {
    _sessionGeneration++;
    final generation = _sessionGeneration;
    _superseded = false;
    _status = ConnectionStatus.connecting;
    _error = null;
    notifyListeners();

    // Probe into local results. Calling tryConnect concurrently would make six
    // attempts fight over one live session and could leave the URL/info pair
    // belonging to different backends.
    final results = await Future.wait(
      _defaultUrls.map((url) => _probeRoot(_normalizeBaseUrl(url))),
    );
    if (generation != _sessionGeneration) return null;

    for (int i = 0; i < _defaultUrls.length; i++) {
      final info = results[i].info;
      if (info != null) {
        _currentUrl = _normalizeBaseUrl(_defaultUrls[i]);
        _backendInfo = info;
        _status = ConnectionStatus.connected;
        _error = null;
        notifyListeners();
        return _currentUrl;
      }
    }

    _status = ConnectionStatus.failed;
    _error = results.last.error ?? 'No backend found';
    notifyListeners();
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
    // The approval belongs to the saved URL; once it is forgotten, keep no
    // stale consent that a later save of the same address could silently
    // revive without a fresh visible decision.
    await prefs.remove(_keyCleartextOptInTarget);
    _savedUrl = null;
    _cleartextOptInTarget = null;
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
    _pendingSession = null;
    _apiClient?.setToken(null);
    _setDisconnected(error: 'Logged in from another session');
  }

  Future<void> _checkHealth() async {
    // A connection attempt exposes its candidate URL while status is
    // `connecting`. The committed ApiClient may still point at the previous
    // backend, so probing here could send backend A's JWT to backend B. The
    // attempt owner verifies its own candidate and commits atomically.
    if (_status == ConnectionStatus.connecting || _currentUrl == null) return;
    final clientUrl = _apiClient?.baseUrl;
    if (clientUrl != null && clientUrl != _currentUrl) return;
    final probeUrl = _currentUrl!;
    final generation = _sessionGeneration;

    try {
      final healthUri = Uri.parse('$_currentUrl/health');
      final healthResponse = await http.get(healthUri).timeout(
        const Duration(seconds: 3),
      );
      if (generation != _sessionGeneration || probeUrl != _currentUrl) return;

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
        // The health monitor's Bearer probe is also a raw `http.get`, outside
        // ApiClient's guard. Apply the same scoped public-cleartext refusal:
        // unconfigured programmatic/test callers keep their contract, but once
        // onboarding configured a decision no JWT may reach a public host over
        // plain HTTP. The unauthenticated /health GET above carries no credential
        // and is intentionally left alone.
        _guardAuthenticatedTransport(probeUrl);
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
        if (generation != _sessionGeneration || probeUrl != _currentUrl) return;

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
          if (_isSuperseded(_detailOf(_apiClient?.decodeIdentityResponse(authResponse, authUri) ?? authResponse))) {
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
          final message = tr('API error: {0}', [authResponse.statusCode]);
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
    // A failed initial probe leaves no committed currentUrl, but the saved URL
    // is still a known recovery target. This preserves silent recovery after a
    // transient startup failure without committing an arbitrary candidate.
    final base = _currentUrl ?? _savedUrl;
    if (username == null || password == null || base == null) {
      return false;
    }

    try {
      // A silent recovery is the easiest place to leak credentials: it runs in
      // the background with no form on screen. Refuse before building the body
      // when onboarding configured a policy that forbids this target.
      _guardCredentialTransport(base);
      final uri = Uri.parse('$base/token');
      final response = await _sendCredentialPost(
        uri,
        username: username,
        password: password,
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
      _apiClient?.installSession(data);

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

      _currentUrl = base;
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
    final base = _currentUrl;
    if (base == null) return null;
    // Explicit user login clears a prior supersession latch. Silent recovery
    // (which POSTs /token directly in _recoverSession) never reaches here.
    // Advancing the generation also aborts any recovery still in flight, so its
    // stale result cannot overwrite this newly established session.
    _sessionGeneration++;
    _superseded = false;
    final generation = _sessionGeneration;
    final session = await _requestToken(base, username, password, generation);
    if (session == null) return null;

    // Installing the JWT here is what derives the AES-256-GCM key on the shared
    // ApiClient, so the authenticated tier is ready immediately after a
    // standalone login. tryConnect does not use this path: it verifies the
    // candidate first and lets its caller perform the URL/token hand-off.
    _apiClient?.installSession(session);
    return session['access_token'] as String;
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
    _pendingSession = null;
    _apiClient?.setToken(null);
    notifyListeners();
  }
}
