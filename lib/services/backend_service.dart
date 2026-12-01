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

  const OnboardingPasskeyBundle({required this.passkey, required this.qrCode});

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
  BackendConnectionService({Future<http.Response> Function(Uri)? probe})
      : _probe = probe ?? http.get;

  final Future<http.Response> Function(Uri) _probe;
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
  int _sessionGeneration = 0;
  Future<void> _credentialWrites = Future.value();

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
    client.onUnauthorized = (message) {
      // A recovery already in progress owns the session state. Its own
      // verification probe may 401 and land here; ignore it so we don't spawn a
      // nested recovery (or let its `then` clobber the in-flight recovery's
      // result). See [_isRecovering].
      if (_isRecovering) return;
      if (_isSuperseded(message)) {
        // Another session logged in as this user. Re-logging in here would
        // increment token_version and supersede that session in turn; stop the
        // ping-pong by disconnecting and surfacing why. Clear the JWT so the
        // 5s /users/me probe short-circuits instead of re-triggering this 401.
        _token = null;
        _apiClient?.setToken(null);
        _status = ConnectionStatus.disconnected;
        _error = 'Logged in from another session';
        notifyListeners();
        return;
      }
      final generation = _sessionGeneration;
      _tryRecover().then((recovered) {
        if (generation != _sessionGeneration) return;
        if (!recovered) {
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
  }

  Future<bool> tryConnect(
    String url, {
    String? username,
    String? password,
  }) async {
    final generation = ++_sessionGeneration;
    final base = _normalizeBaseUrl(url);
    _status = ConnectionStatus.connecting;
    _currentUrl = base;
    _error = null;
    notifyListeners();

    try {
      final uri = Uri.parse(base);
      final response = await _probe(uri).timeout(const Duration(seconds: 5));

      if (generation != _sessionGeneration) return false;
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
        if (generation != _sessionGeneration) return false;
        if (token == null) {
          _status = ConnectionStatus.failed;
          _error = 'Authentication failed';
          notifyListeners();
          return false;
        }
        _token = token;

        if (generation != _sessionGeneration) return false;
      }

      _status = ConnectionStatus.connected;
      notifyListeners();
      return true;
    } catch (e) {
      if (generation != _sessionGeneration) return false;
      _status = ConnectionStatus.failed;
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<String?> autoDetect() async {
    final generation = ++_sessionGeneration;
    final results = await Future.wait(
      _defaultUrls.map((url) async {
        try {
          final response = await http
              .get(Uri.parse(url))
              .timeout(const Duration(seconds: 5));
          if (response.statusCode != 200) return false;
          jsonDecode(response.body) as Map<String, dynamic>;
          return true;
        } catch (_) {
          return false;
        }
      }),
    );
    if (generation != _sessionGeneration) return null;
    for (var i = 0; i < results.length; i++) {
      if (results[i]) return _defaultUrls[i];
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

  Future<void> _checkHealth() async {
    if (_currentUrl == null || _isRecovering) return;
    final generation = _sessionGeneration;

    try {
      final healthUri = Uri.parse('$_currentUrl/health');
      final healthResponse = await http
          .get(healthUri)
          .timeout(const Duration(seconds: 3));

      if (generation != _sessionGeneration) return;
      if (healthResponse.statusCode != 200) {
        if (_status == ConnectionStatus.connected) {
          _setDisconnected();
        }
        return;
      }

      if (_token == null) {
        return;
      }

      try {
        final probedToken = _token;
        var authStatus = 200;
        var authDetail = '';
        try {
          await _apiClient!.get('/users/me', notifyUnauthorized: false)
              .timeout(const Duration(seconds: 3));
        } on ApiException catch (error) {
          authStatus = error.statusCode;
          authDetail = error.message;
          if (error is ApiIntegrityException) rethrow;
        }
        if (probedToken != _token) return;
        if (generation != _sessionGeneration || _isRecovering) return;
        if (authStatus == 200) {
          if (_status != ConnectionStatus.connected) {
            _status = ConnectionStatus.connected;
            _error = null;
            notifyListeners();
          }
        } else if (authStatus == 401) {
          if (_isSuperseded(authDetail)) {
            // Same rule as the onUnauthorized path above: a superseded token
            // must not be silently exchanged for a fresh login, or we evict
            // the session that legitimately replaced this one.
            _token = null;
            _apiClient?.setToken(null);
            _setDisconnected(error: 'Logged in from another session');
            return;
          }
          final recovered = await _tryRecover();
          if (generation != _sessionGeneration) return;
          if (!recovered) {
            _error = 'Authentication lost';
            if (_status == ConnectionStatus.connected) {
              _status = ConnectionStatus.disconnected;
              notifyListeners();
            }
          }
        } else {
          // The authenticated probe failed with a non-401 HTTP error. Preserve
          // the actual status code through the disconnect instead of letting
          // _setDisconnected() overwrite it with 'Connection lost'. Notify in
          // the already-disconnected case too, so listeners still observe the
          // more specific message.
          final message = 'API error: $authStatus';
          if (_status == ConnectionStatus.connected) {
            _setDisconnected(error: message);
          } else {
            _error = message;
            notifyListeners();
          }
        }
      } on Exception catch (_) {
        if (generation != _sessionGeneration) return;
        if (_status == ConnectionStatus.connected) {
          _setDisconnected();
        }
      }
    } catch (_) {
      if (generation != _sessionGeneration) return;
      if (_status == ConnectionStatus.connected) {
        _setDisconnected();
      }
    }
  }

  Future<bool> _tryRecover() async {
    // Never run two recoveries at once. The callback above already skips while
    // this flag is set; this check also covers a direct call from the health
    // monitor overlapping an in-flight recovery.
    if (_isRecovering) return false;
    _isRecovering = true;
    try {
      return await _recoverSession();
    } finally {
      _isRecovering = false;
    }
  }

  /// Actual recovery work, run under the [_isRecovering] guard by [_tryRecover].
  Future<bool> _recoverSession() async {
    final generation = _sessionGeneration;
    final creds = await loadCredentials();
    if (generation != _sessionGeneration) return false;
    final username = creds.$1;
    final password = creds.$2;
    if (username == null || password == null || _currentUrl == null) {
      return false;
    }

    try {
      final uri = Uri.parse('$_currentUrl/token');
      final response = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'username': username, 'password': password}),
          )
          .timeout(const Duration(seconds: 5));

      if (generation != _sessionGeneration || response.statusCode != 200) {
        return false;
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final newToken = data['access_token'] as String?;
      if (newToken == null) return false;

      _token = newToken;
      _apiClient?.installSession(data);

      try {
        await _apiClient!.get('/users/me');
      } on ApiException {
        return false;
      }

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
    final generation = _sessionGeneration;
    try {
      final body = <String, dynamic>{
        'username': username,
        'password': password,
      };
      final headers = <String, String>{'Content-Type': 'application/json'};

      final uri = Uri.parse('$_currentUrl/token');
      // Bound the login-tier POST like every other probe in this service (root,
      // /users/me, heartbeat and recovery login all use a 5s timeout). Without
      // it a backend that accepts the connection but never answers /token
      // leaves tryConnect()/autoDetect() hanging forever in "connecting", with
      // no onUnauthorized or status change to break the UI out of that state.
      final response = await http
          .post(uri, headers: headers, body: jsonEncode(body))
          .timeout(const Duration(seconds: 5));

      if (generation != _sessionGeneration) return null;
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final token = data['access_token'] as String?;
        if (token != null) {
          final verifier = ApiClient(timeout: const Duration(seconds: 5))
            ..setBaseUrl(_currentUrl!)
            ..installSession(data);
          await verifier.get('/users/me');
          if (generation != _sessionGeneration) return null;
          _apiClient?.installSession(data);
        }
        return token;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  void disconnect() {
    _sessionGeneration++;
    stopMonitoring();
    clearCredentials();
    _status = ConnectionStatus.disconnected;
    _currentUrl = null;
    _backendInfo = null;
    _error = null;
    _token = null;
    _apiClient?.setToken(null);
    notifyListeners();
  }
}
