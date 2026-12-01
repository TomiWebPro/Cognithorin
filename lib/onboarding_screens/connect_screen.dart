import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import '../../services/connection_policy.dart';
import '../services/api_service/api_client.dart';
import '../services/backend_service.dart';
import '../services/qr_scanner.dart';
import '../reuseable_widgets/qr_scanner_screen.dart';

class ConnectContent extends StatefulWidget {
  final BackendConnectionService backendService;
  final VoidCallback onConnected;
  final ApiClient apiClient;
  final String? initialUrl;
  /// Whether [initialUrl] should be probed automatically on entry. Startup
  /// restore wants this (it completes the saved-session hand-off), but a
  /// connect screen shown right after an explicit Disconnect does not: the
  /// service keeps the saved URL and clears credentials fire-and-forget, so an
  /// automatic probe can read credentials that have not been deleted yet and
  /// bounce the user straight back to the dashboard against their will.
  final bool autoReconnect;

  const ConnectContent({
    super.key,
    required this.backendService,
    required this.onConnected,
    required this.apiClient,
    this.initialUrl,
    this.autoReconnect = true,
  });

  @override
  State<ConnectContent> createState() => _ConnectContentState();
}

class _ConnectContentState extends State<ConnectContent> {
  // `BackendConnectionService.login` posts to /token with no timeout, so a
  // backend that answers the initial probe but stalls on the credential
  // exchange would otherwise leave this screen spinning forever with no error
  // banner and no retry button. Bound every onboarding call that can reach
  // login so the existing error state always stays reachable.
  static const _authTimeout = Duration(seconds: 15);

  // `loadCredentials` reads FlutterSecureStorage through platform channels with
  // no timeout of its own. A channel that never replies used to leave
  // `_reconnect` awaiting forever with `_isDetecting` still true, so `build`
  // rendered only the spinner — no error banner and no way to reach manual
  // entry, Retry Auto-Detect, camera/file QR or paste-passkey. Bound the read
  // the same way main.dart bounds its storage reads: a timeout throws into the
  // existing catch below and falls through to the unauthenticated probe, which
  // restores the reachable login/error states instead of a stuck spinner.
  static const _storageTimeout = Duration(seconds: 10);

  final _hostController = TextEditingController();
  final _portController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _passkeyController = TextEditingController();
  // Focusing a populated passkey field selects the whole key, so the first
  // typed/pasted character replaces the previous attempt instead of appending
  // to it (which produced "Invalid passkey format" on a retry).
  late final FocusNode _passkeyFocus = FocusNode()
    ..addListener(_selectAllPasskeyOnFocus);
  bool _isDetecting = false;
  bool _isLoggingIn = false;
  String? _error;
  // A neutral notice for an automatic probe that found nothing. The first
  // paint used to post the auto-detect result through `_error`, so a user who
  // had not touched anything yet was greeted by a red failure banner — it read
  // as "something broke" when the honest state is "no backend answered the
  // automatic scan yet". Explicit attempts (Retry, Test Connection, passkey)
  // still use `_error`: those are the user's own action failing.
  String? _notice;
  String? _detectedUrl;
  OnboardingPasskey? _pendingPasskey;
  // Set when the username/password controllers were populated from secure
  // storage for the automatic reconnect probe. Those values exist only to
  // complete that hand-off: the manual-entry form has no credential fields, so
  // reusing them for a later explicit Test Connection would sign in (or fail)
  // with a password the user cannot see and did not type.
  bool _credentialsFromStorage = false;
  bool _showPasskeyInput = false;
  String _detectStatus = '';
  // Per-session opt-in for plaintext HTTP to a non-loopback host (Issue #360).
  // Never persisted: each launch must consciously re-accept the risk.
  bool _insecureHttpAccepted = false;

  @override
  void initState() {
    super.initState();
    _usernameController.text = 'admin';

    if (widget.initialUrl == null) {
      _autoDetect();
      return;
    }

    // The saved URL is loaded from SharedPreferences during startup restore and
    // handed here as [initialUrl]. It can be stale or corrupt (an older build, a
    // partially written prefs value, external tampering) and `Uri.parse` throws
    // FormatException on malformed input. In initState that is an uncaught
    // exception before any UI is built, stranding the user on a blank/crashed
    // screen with no manual entry, scan, passkey or retry. Treat an unparseable
    // or host-less URL as "no usable address": surface it through the existing
    // error banner and leave the manual-entry form up, where every recovery
    // path (manual address, retry auto-detect, camera/file QR, passkey) is still
    // reachable. Deliberately do not auto-probe here so an explicit Disconnect
    // (autoReconnect: false) is never silently undone by a fallback scan.
    final uri = Uri.tryParse(widget.initialUrl!);
    if (uri == null || uri.host.isEmpty) {
      setState(() => _error =
          'Saved connection address is invalid. Enter the address manually or scan/paste a passkey.');
      return;
    }

    _hostController.text = uri.host;
    _portController.text = uri.hasPort ? uri.port.toString() : '';
    // A known URL means a previous session reached this backend. Reuse that
    // session's stored credentials so the reconnect can finish the
    // authenticated hand-off and go straight back to the dashboard — unless
    // this screen was opened by an explicit Disconnect, where probing would
    // silently undo it. The URL stays pre-filled so "Test Connection" is a
    // single, deliberate tap away.
    if (widget.autoReconnect) _reconnect();
  }

  /// Reconnect to a URL we already know (startup restore or Settings →
  /// Reconnect). The credentials were saved to secure storage on the original
  /// login, so prefill and probe with them: a reachable backend then completes
  /// login via [tryConnect] and calls [onConnected]. Probing with empty fields
  /// stopped at the "Backend Found" login form and forced the user to retype a
  /// password the app already had — a dead-end when the only reason we landed
  /// here was a startup restore that failed because the backend was briefly
  /// unreachable. If no credentials are stored (or storage fails), fall back
  /// to an unauthenticated probe so the manual login form still appears.
  ///
  /// Probe the exact saved URL (rather than rebuilding it from host/port) so
  /// https and any non-default port/path are preserved.
  Future<void> _reconnect() async {
    setState(() {
      _isDetecting = true;
      _detectStatus = 'Connecting...';
    });

    try {
      final creds = await widget.backendService
          .loadCredentials()
          .timeout(_storageTimeout);
      if (!mounted) return;
      if (creds.$1 != null && creds.$2 != null) {
        _usernameController.text = creds.$1!;
        _passwordController.text = creds.$2!;
        _credentialsFromStorage = true;
      }
    } catch (_) {
      // Secure storage can fail; continue with an unauthenticated probe so the
      // login form remains reachable and the user can enter credentials.
      if (!mounted) return;
    }

    if (!mounted) return;
    await _testConnection(url: widget.initialUrl, automatic: true);
  }

  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _passkeyController.dispose();
    _passkeyFocus.dispose();
    super.dispose();
  }

  /// Drop an attempt's error banner as soon as the user edits an input.
  ///
  /// "Enter a passkey to apply." and "Username and password are required"
  /// stayed on screen after the condition was fixed, so the red banner asserted
  /// something the filled field contradicted (VUX19-18). The message describes
  /// the previous submission; the first keystroke of a new attempt makes it
  /// stale.
  void _clearStaleError(String _) {
    if (_error == null) return;
    setState(() => _error = null);
  }

  void _selectAllPasskeyOnFocus() {
    if (!_passkeyFocus.hasFocus || _passkeyController.text.isEmpty) return;
    _passkeyController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _passkeyController.text.length,
    );
  }

  /// Read the clipboard on demand. The paste field is deliberately single-line:
  /// a 184-character passkey in a 3-line box wrapped over three lines and the
  /// tail (or head, after a long typed entry) was the only part visible, so the
  /// typed path looked blank/failed while a full paste worked. A one-tap paste
  /// also avoids relying on the browser's text-input bridge for a long token.
  Future<void> _pastePasskeyFromClipboard() async {
    String? text;
    bool blocked = false;
    try {
      // A denied clipboard permission can leave the read pending forever, which
      // would make the button look dead. Bound it and tell the user the manual
      // Ctrl/Cmd+V path still works.
      text = (await Clipboard.getData(
        Clipboard.kTextPlain,
      ).timeout(const Duration(seconds: 3)))?.text?.trim();
    } catch (_) {
      text = null;
      blocked = true;
    }
    if (!mounted) return;
    if (text == null || text.isEmpty) {
      setState(() {
        _notice = null;
        _error = blocked
            ? 'Could not read the clipboard — click the field and press Ctrl/Cmd+V instead.'
            : 'Clipboard is empty — copy the passkey from the server first.';
      });
      return;
    }
    _passkeyController.text = text;
    _passkeyController.selection = TextSelection.collapsed(offset: text.length);
    setState(() {
      _error = null;
      _notice = 'Passkey pasted — tap Apply Passkey.';
    });
  }

  Future<void> _autoDetect({bool userInitiated = false}) async {
    setState(() {
      _isDetecting = true;
      _error = null;
      _notice = null;
      _detectedUrl = null;
      _detectStatus = 'Scanning common ports...';
    });

    String? detected;
    try {
      detected = await widget.backendService.autoDetect();
    } catch (e) {
      // `autoDetect` runs connection probes in parallel and notifies listeners
      // on every state change. An error before a probe reaches its own try/catch
      // (platform/network failure, or a throwing listener) can escape here.
      // Without handling it `_isDetecting` stays true forever, stranding the
      // user on the scanning spinner with no error and no way to reach manual
      // entry or Retry. Surface it through the existing error state instead.
      if (!mounted) return;
      setState(() {
        _isDetecting = false;
        _detectStatus = '';
        // An automatic (first-paint) probe that throws is still not something
        // the user did: report it as a neutral notice. Retry is a deliberate
        // action, so it keeps the red error banner.
        // Exceptions from this path are platform/network failures
        // (`ClientException: Failed to fetch`, `SocketException`, …) whose
        // `toString()` is developer text, not something a person can act on.
        // Keep the raw detail in the debug log and show what to try instead.
        debugPrint('Auto-detection failed: $e');
        if (userInitiated) {
          _error = 'Auto-detection failed. Enter the address manually or '
              'scan/paste a passkey.';
        } else {
          _notice = 'Automatic detection failed — enter the address below, or '
              'scan/paste a passkey.';
        }
      });
      return;
    }

    if (!mounted) return;

    if (detected != null) {
      // `autoDetect` probes every candidate URL in parallel and leaves the
      // service pointing at whichever probe finished last, which need not be
      // the URL it returns. Re-run a single, deterministic connect against that
      // exact URL so the backend info shown below — and the login that follows
      // — talk to the same backend instead of a stale probe result.
      final uri = Uri.parse(detected);
      _hostController.text = uri.host;
      _portController.text = uri.hasPort ? uri.port.toString() : '';
      setState(() => _detectStatus = 'Connecting...');
      await _testConnection(url: detected, automatic: !userInitiated);
      return;
    }

    setState(() {
      _isDetecting = false;
      _detectStatus = '';
      if (userInitiated) {
        _error =
            'No backend found on common ports. Enter address manually or scan/paste a passkey.';
      } else {
        _notice =
            'No backend detected on the usual ports yet — enter its address below, or scan/paste a passkey.';
      }
    });
  }

  void _processQrText(String text) {
    final scanned = text.trim();
    final uri = Uri.tryParse(scanned);
    if (uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty) {
      // Populate the manual-entry fields for display, but probe/save the exact
      // URL that was scanned. Rebuilding it from host/port forced `http`
      // (silently dropping https), appended a default port for port-less URLs
      // (Uri.port is 80/443 even without an explicit port), and discarded any
      // path/query — each of which pointed the connection at a different
      // endpoint than the one the user scanned, with no way to recover.
      _hostController.text = uri.host;
      _portController.text = uri.hasPort ? uri.port.toString() : '';
      _error = null;
      _notice = null;
      setState(() => _pendingPasskey = null);
      _testConnection(url: scanned);
    } else {
      final passkey = OnboardingPasskey.decode(scanned);
      if (passkey != null) {
        _processPasskey(passkey);
      } else {
        setState(() {
          _error = 'Scanned QR does not contain a valid URL or passkey';
        });
      }
    }
  }

  void _processPasskey(OnboardingPasskey passkey) {
    _hostController.text = passkey.host;
    _portController.text = passkey.port.toString();
    _usernameController.text = passkey.username;
    _passwordController.text = passkey.password;
    // A passkey is a credential the user supplied for this attempt, so it is
    // allowed to complete the probe even though it is not typed into a visible
    // field.
    _credentialsFromStorage = false;
    _pendingPasskey = passkey;
    _error = null;
    _notice = null;
    setState(() {});
    _testConnection();
  }

  Future<void> _scanWithCamera() async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const QrScannerScreen(),
      ),
    );

    if (!mounted || result == null) return;
    _processQrText(result);
  }

  Future<void> _pickAndScanQr() async {
    // `pickFiles` can throw (unsupported platform / plugin error) and can also
    // return a non-null result with no files. Neither case was handled: `.single`
    // on an empty list throws a StateError, and a thrown platform error surfaced
    // as an unhandled async exception with no error banner — leaving the user
    // staring at the manual-entry form with no explanation and no retry. Surface
    // real failures through the existing error state while keeping a plain
    // cancellation quiet.
    FilePickerResult? result;
    try {
      result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['png', 'jpg', 'jpeg'],
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not open the file picker: $e';
      });
      return;
    }

    if (!mounted) return;
    // A null/empty pick is a user cancellation, not a failure.
    if (result == null || result.files.isEmpty) return;

    final path = result.files.first.path;
    if (path == null) {
      setState(() {
        _error = 'Could not decode QR code from file';
      });
      return;
    }

    final text = await decodeQrFromFile(path);

    if (!mounted) return;

    if (text != null) {
      _processQrText(text);
    } else {
      setState(() {
        _error = 'Could not decode QR code from file';
      });
    }
  }

  Future<void> _applyPasskey() async {
    final text = _passkeyController.text.trim();
    if (text.isEmpty) {
      // "Apply Passkey" is always enabled once the paste field is revealed. An
      // empty field used to hit a bare `return`, so tapping it produced no
      // feedback at all: no probe, no banner, spinner unchanged — a dead-end
      // with no explanation of why nothing happened. Surface it through the
      // existing error banner (rendered at the top of manual entry, where the
      // passkey field lives), keeping every recovery path reachable.
      setState(() {
        _notice = null;
        _error = 'Enter a passkey to apply.';
      });
      return;
    }

    final passkey = OnboardingPasskey.decode(text);
    if (passkey != null) {
      _processPasskey(passkey);
    } else {
      setState(() {
        _notice = null;
        _error = 'Invalid passkey format';
      });
    }
  }

  String _buildUrl() {
    var host = _hostController.text.trim();
    final port = _portController.text.trim();
    if (host.isEmpty) return '';
    // A user who pastes a full address ("http://192.168.1.100") into the Host
    // field used to get `http://http://192.168.1.100`. Uri.parse accepts that
    // and resolves it to host `http` on port 80 — a silent connection to the
    // wrong endpoint (or a confusing failure) with the real address still
    // sitting in the field. Consume any leading scheme and keep it: an
    // explicit `https://` must not be downgraded, and on a page served over
    // HTTPS an implicit `http://` probe is blocked by the browser as mixed
    // content before it ever reaches the backend. The QR/passkey paths pass an
    // explicit URL to _testConnection and are unaffected by this.
    final schemeMatch =
        RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*)://').firstMatch(host);
    var scheme = 'http';
    if (schemeMatch != null) {
      final supplied = schemeMatch.group(1)!.toLowerCase();
      if (supplied == 'https') scheme = 'https';
      host = host.substring(schemeMatch.end);
    } else if (Uri.base.scheme == 'https') {
      // Web build served over TLS (e.g. behind a reverse proxy / tailnet
      // HTTPS): probe the same scheme instead of forcing plain http.
      scheme = 'https';
    }
    host = host.replaceFirst(RegExp(r'/+$'), '');
    if (host.isEmpty) return '';
    if (port.isEmpty) return '$scheme://$host';
    return '$scheme://$host:$port';
  }

  /// Validate the manual Host/Port fields before probing. Returns a
  /// user-facing error message, or null when the address is usable. A port
  /// outside 1–65535 makes Uri.parse either throw ("Invalid port" for text) or
  /// build an unreachable URL (e.g. :99999); both previously surfaced as a raw
  /// exception banner with no hint about which field was wrong.
  String? _validateManualAddress() {
    final port = _portController.text.trim();
    if (port.isEmpty) return null;
    final value = int.tryParse(port);
    if (value == null || value < 1 || value > 65535) {
      return 'Port must be a number between 1 and 65535';
    }
    return null;
  }

  /// Turn a probe failure into copy the user can act on.
  ///
  /// `tryConnect` records `e.toString()` for transport failures, so the banner
  /// used to print `ClientException: Failed to fetch, uri=http://…` — raw Dart
  /// exception text with no instruction. Backend-authored status messages are
  /// already human-readable and stay as they are; everything else becomes one
  /// plain sentence naming the address that did not answer.
  String _friendlyConnectError(String? detail, String url) {
    final raw = detail?.trim() ?? '';
    const keepAsIs = [
      'Authentication failed',
      'Authenticated channel not available',
      'Server returned status ',
    ];
    if (raw.isEmpty) {
      return 'Could not reach $url. Check the address and that the backend '
          'is running.';
    }
    for (final prefix in keepAsIs) {
      if (raw.startsWith(prefix)) return raw;
    }
    if (raw.contains('TimeoutException') ||
        raw.toLowerCase().contains('timed out')) {
      return 'The backend at $url did not answer in time. Check the address '
          'and try again.';
    }
    return 'Could not reach $url. Check the address and that the backend '
        'is running.';
  }

  /// Visible opt-in for plaintext HTTP to a non-loopback host (Issue #360).
  ///
  /// Returns true when the user explicitly accepts the development-only
  /// exception for this session. The dialog names the exact URL and the
  /// concrete risk (credentials in plaintext) instead of a generic warning.
  Future<bool> _confirmInsecureHttp(String targetUrl) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Unencrypted connection'),
        content: Text(
          '$targetUrl uses plain HTTP outside this device, so your username '
          'and password would travel the network unencrypted and could be '
          'captured. Prefer https:// (e.g. behind a TLS reverse proxy).\n\n'
          'Continue with unencrypted HTTP for this session only?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Use HTTPS instead'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continue with HTTP'),
          ),
        ],
      ),
    ).then((v) => v ?? false);
  }

  Future<void> _testConnection({String? url, bool automatic = false}) async {
    // Plaintext HTTP to a non-loopback host would post the `/token`
    // username/password where a network attacker can capture it (Issue #360).
    // Automatic probes never carry credentials here (see `canUseCreds`), so
    // they stay silent; an explicit attempt that *can* send credentials stops
    // for a visible opt-in first. The flag is per-session and never persisted.
    final targetUrl = url ?? _buildUrl();
    if (!automatic &&
        !_insecureHttpAccepted &&
        requiresInsecureHttpConfirmation(targetUrl)) {
      final accepted = await _confirmInsecureHttp(targetUrl);
      if (!mounted) return;
      if (!accepted) {
        setState(() {
          _notice = null;
          _error = 'Refusing to send credentials over unencrypted HTTP to '
              '$targetUrl. Use https:// or accept the development-only '
              'exception to continue.';
        });
        return;
      }
      setState(() => _insecureHttpAccepted = true);
    }
    // Only the manual/passkey path builds its URL from the editable fields;
    // explicit URLs (auto-detect, saved restore, scanned QR) are already
    // well-formed and must not be blocked by manual-field validation.
    if (url == null) {
      final addressError = _validateManualAddress();
      if (addressError != null) {
        setState(() {
          _notice = null;
          _error = addressError;
        });
        return;
      }
    }
    if (targetUrl.isEmpty) {      // An empty address used to be a silent no-op. That is a dead-end on all
      // three paths that reach here: "Test Connection" with blank host/port, a
      // scanned QR with no usable host, and a pasted passkey whose decoded JSON
      // has a missing/empty `host` (OnboardingPasskey defaults it to ''). In
      // each case `_pendingPasskey`/the form is updated as if the attempt were
      // accepted, but no probe runs and no feedback is shown — the user is left
      // staring at an unchanged form with no idea why nothing happened. Surface
      // it through the existing error banner, keeping manual entry, Retry
      // Auto-Detect, camera/file QR and paste-passkey all reachable.
      setState(() {
        _notice = null;
        _error = 'Enter a backend address (IP / host) or scan/paste a passkey.';
      });
      return;
    }

    setState(() {
      _isDetecting = true;
      _error = null;
      _notice = null;
      _detectStatus = 'Connecting...';
    });

    final username = _usernameController.text.trim();
    final password = _passwordController.text.trim();
    // Stored credentials may only finish the automatic reconnect. An explicit
    // probe (Test Connection, auto-detect retry, QR URL) must not silently
    // authenticate with the saved password: the user neither sees nor supplied
    // it for this address, and a rejection used to paint "Authentication
    // failed" on a form where nothing had been entered.
    final canUseCreds = !_credentialsFromStorage || automatic;
    final creds = canUseCreds && username.isNotEmpty && password.isNotEmpty
        ? (username, password)
        : null;

    // `tryConnect` catches its own HTTP errors, but its opening
    // `notifyListeners` runs outside that try/catch — a throwing listener
    // (the same scenario `_autoDetect` guards) escapes as a thrown error, and
    // `Future.timeout` rethrows source errors rather than swallowing them.
    // Without a catch here `_isDetecting` would stay true forever, stranding
    // the user on the "Connecting..." spinner with no error banner and no way
    // back to manual entry. Treat a throw like a failed probe so the existing
    // error state (and its retry/manual-entry paths) stays reachable — mirroring
    // the guard `_login` already applies to the same call.
    // `tryConnect` only *replaces* `backendInfo` once a probe reaches the
    // backend root; on a non-200 or an unreachable host it leaves whatever
    // object was there from a previous probe untouched. Remember the object we
    // start with so we can tell whether *this* attempt actually obtained info.
    // Without that check a failed probe to a new address (e.g. a scanned QR or
    // a pasted passkey after "Choose Different") still sees the previous
    // backend's info below and is rendered as a false "Backend Found" card —
    // the new URL paired with the old backend's name/version and a login form
    // for a host that never answered.
    final previousInfo = widget.backendService.backendInfo;

    bool success;
    String? thrownError;
    try {
      success = await widget.backendService
          .tryConnect(
            targetUrl,
            username: creds?.$1,
            password: creds?.$2,
          )
          .timeout(_authTimeout, onTimeout: () => false);
    } catch (e) {
      success = false;
      thrownError = e.toString();
    }

    if (!mounted) return;

    // tryConnect builds a brand-new BackendInfo whenever the root probe
    // succeeds, so an identity change means the metadata on the service now
    // belongs to [targetUrl]. If the object is unchanged, the probe never
    // reached the root and the info (if any) is stale from another backend.
    final infoFromThisProbe =
        !identical(previousInfo, widget.backendService.backendInfo);

    // An authenticated probe finishes the same hand-off `_login` does: swap the
    // app's home to the dashboard (main.dart) or pop the Settings reconnect
    // route (connection_tab.dart). Both actions dispose *this* ConnectContent,
    // so they must run only after our own setState has committed. Calling
    // `onConnected` from inside the setState callback let the ancestor rebuild
    // unmount this State mid-setState, leaving setState to mark a deactivated
    // element dirty — a fragile connect→navigation hand-off that could throw.
    // `_login` already calls onConnected after setState for exactly this reason.
    final didConnect = success && creds != null;

    setState(() {
      _isDetecting = false;
      _detectStatus = '';
      if (success) {
        _detectedUrl = targetUrl;
        if (creds != null) {
          // Best-effort persistence: the authenticated session is already live
          // once tryConnect returned a token, so a secure-storage / prefs
          // failure here must not keep onConnected from finishing the hand-off.
          // Handle the futures' errors so they can't surface as unhandled async
          // exceptions; the writes only affect automatic restore next launch.
          widget.backendService
              .saveCredentials(creds.$1, creds.$2)
              .catchError((_) {});
          widget.backendService.saveUrl(targetUrl).catchError((_) {});
          widget.apiClient.setBaseUrl(targetUrl);
          widget.apiClient.setToken(widget.backendService.token);
        }
      } else {
        // The saved password did not complete the automatic hand-off. Keep the
        // saved copy in secure storage for the next launch, but drop it from
        // the controllers: otherwise the "Backend Found" card painted dots the
        // user had to overwrite and a later Test Connection could resend the
        // rejected password the form never showed.
        if (automatic && creds != null) {
          _credentialsFromStorage = false;
          _passwordController.text = '';
        }
        // An automatic probe (startup restore or auto-detect) is not something
        // the user just attempted. When the saved credentials are simply stale,
        // the first paint showed a red "Authentication failed" banner above a
        // prefilled password before the user touched anything, which reads as a
        // broken app rather than "sign in again". The same is true when the
        // saved backend simply did not answer: the first paint painted "Could
        // not reach http://…" in the error palette before any tap, so a backend
        // that was not started yet looked like something the user had broken.
        // Keep the same honest information — the address that failed and the
        // fact that it did — in the neutral notice banner, which sits directly
        // above the manual fields and the explicit recovery actions. Explicit
        // attempts (Test Connection, passkey, Login) keep the red error.
        final failure = _friendlyConnectError(
          thrownError ?? widget.backendService.error,
          targetUrl,
        );
        if (thrownError != null) {
          debugPrint('Connection probe to $targetUrl failed: $thrownError');
        }
        if (automatic) {
          _notice = creds != null &&
                  widget.backendService.error == 'Authentication failed'
              ? 'This backend rejected the saved sign-in. Enter its username and password below to continue.'
              : failure;
        } else {
          _error = failure;
        }
        // A reachable backend that rejects the stored/prefilled credentials
        // (e.g. a rotated password) used to drop us into manual entry, which
        // has only host/port fields — a dead-end with no way to correct the
        // credentials that just failed. When this probe actually reached the
        // root (fresh [infoFromThisProbe]) and had credentials to try, route to
        // the "Backend Found" login card instead: it has editable
        // username/password fields and renders this error banner, letting the
        // user sign in with fresh credentials and finish the hand-off via
        // `_login` → `onConnected`. Requiring a fresh object (not merely a
        // non-null one) is what keeps a failed probe to a different address
        // from reusing an earlier backend's info in that login card.
        if (creds != null && infoFromThisProbe) {
          _detectedUrl = targetUrl;
        }
      }
    });

    if (didConnect) widget.onConnected();
  }

  Future<void> _login() async {
    final url = _detectedUrl;
    if (url == null) return;

    final username = _usernameController.text.trim();
    final password = _passwordController.text.trim();
    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = 'Username and password are required');
      return;
    }

    setState(() {
      _isLoggingIn = true;
      _error = null;
      _notice = null;
    });

    bool connected;
    try {
      // Re-probe with the freshly entered credentials instead of calling
      // `login` directly. `login` only stores a token; it leaves the service in
      // the `failed` state set by the rejected probe that showed this card (the
      // stale-credentials reconnect path). The app's connect/dashboard gate
      // requires `isConnected`, so onConnected would be ignored and the user
      // stranded on this card until a health probe happened to flip the state
      // seconds later — or forever if that probe failed. `tryConnect` completes
      // the authenticated hand-off and puts the service back in `connected`,
      // notifying listeners so the gate opens. This mirrors `_testConnection`,
      // which already relies on tryConnect to finish the same hand-off.
      connected = await widget.backendService
          .tryConnect(url, username: username, password: password)
          .timeout(_authTimeout);
    } catch (_) {
      // A timeout (or any unexpected platform error) is just a failed login:
      // fall through to the error banner so the user can retry or reselect a
      // backend instead of staring at an endless "Logging in..." spinner.
      connected = false;
    }

    // "Choose Different" stays enabled while Login is in flight, so the user
    // can abandon this backend mid-request. That clears `_detectedUrl` but does
    // NOT dispose this widget, so the `mounted` check alone cannot detect it.
    // Without an identity check the abandoned login still finishes the hand-off
    // below — navigating into the backend the user just rejected — or writes a
    // misleading "Login failed" banner onto the manual-entry form for a
    // different backend. Discard the *UI* hand-off for a card that is no longer
    // shown, but do not leave the side effects `tryConnect` already committed
    // behind (see the abandoned-success handling below).
    if (!mounted) return;
    final abandoned = _detectedUrl != url;

    if (connected) {
      if (abandoned) {
        // The login finished successfully after the user tapped "Choose
        // Different". `tryConnect` has *already* flipped the service to
        // connected with a new URL/token and notified main.dart, whose home gate
        // and session-fingerprint cache invalidation react to that regardless of
        // what we do here. Simply returning would therefore strand the app in a
        // phantom-connected state: the service/main think a session is live, but
        // the ApiClient never got the new token or monitoring (we skip the
        // hand-off below), so every request would 401 and no health check runs.
        //
        // Keep the original intent — do NOT navigate into the backend the user
        // rejected and do NOT persist its credentials — but reconcile the
        // already-committed service mutation with the UI:
        //  * On the onboarding home (nothing to pop to), roll the service back
        //    so it agrees with the connect screen still on display.
        //  * On a pushed Settings → Reconnect route there is an existing
        //    session to preserve, so keep the service migration but bring the
        //    ApiClient with it. `_login` only sets the token (the base URL is
        //    normally set by `onConnected`, which we skip here); leaving the
        //    new token paired with the old base URL breaks every encrypted
        //    request. Guard the `context`/`Navigator` use behind `mounted`.
        if (!Navigator.of(context).canPop()) {
          widget.backendService.disconnect();
        } else {
          final currentUrl = widget.backendService.currentUrl;
          final token = widget.backendService.token;
          if (currentUrl != null) widget.apiClient.setBaseUrl(currentUrl);
          if (token != null) widget.apiClient.setToken(token);
        }
        return;
      }
      final token = widget.backendService.token;
      if (token != null) widget.apiClient.setToken(token);
      // Hand the successful login off *before any await*. `tryConnect` has
      // already notified main.dart's connection listener and this builder's
      // ListenableBuilder with `connected`, so as soon as the token above is
      // set the home gate flips to DashboardScreen and disposes this widget on
      // the next frame. Awaiting secure-storage / prefs writes first gave that
      // rebuild a frame to dispose us; the identity guard below then bailed out
      // and skipped `onConnected` entirely — leaving health monitoring
      // unstarted (backend drops go undetected) and, on the Settings →
      // Reconnect route, the login dialog unpopped. Mirror `_testConnection`:
      // commit the hand-off with no await in between, then persist best-effort.
      // The abandoned-login case was reconciled above; a login that reaches
      // here still belongs to the card on screen, and nothing UI-related
      // happens between that check and this hand-off.
      if (!mounted) return;
      setState(() => _isLoggingIn = false);
      widget.onConnected();
      // Persistence is best-effort: the authenticated session is already live
      // in memory and the hand-off above is done, so a secure-storage /
      // SharedPreferences failure cannot strand the user on a spinner. Await
      // inside a catch so the error stays handled; after `onConnected` this
      // State may already be disposed (onboarding swaps the home), but these
      // writes touch no UI and are safe to finish on a disposed State.
      try {
        await widget.backendService.saveCredentials(username, password);
        await widget.backendService.saveUrl(url);
      } catch (_) {
        // Credentials just won't be restored automatically next launch; the
        // current session still works.
      }
    } else {
      // A failed login for a card the user already abandoned must not write a
      // misleading "Login failed" banner onto the manual-entry form for a
      // different backend. "Choose Different" already cleared the busy flag;
      // otherwise clear it here so a later login is not left with a
      // permanently disabled button.
      if (abandoned) {
        if (mounted) setState(() => _isLoggingIn = false);
      } else {
        setState(() {
          _isLoggingIn = false;
          _error = 'Login failed or timed out. Check credentials and try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.psychology,
            size: 48,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 12),
          Text(
            'Cognithor',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            'Connect to your backend',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 24),
          if (_isDetecting)
            Column(
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text(_detectStatus),
              ],
            )
          else if (_detectedUrl != null && widget.backendService.backendInfo != null)
            _buildConnectedCard()
          else
            _buildManualEntry(),
        ],
      ),
    );
  }

  Widget _buildConnectedCard() {
    final info = widget.backendService.backendInfo!;

    return Column(
      children: [
        Icon(Icons.check_circle, color: Colors.green.shade600, size: 48),
        const SizedBox(height: 8),
        Text(
          'Backend Found',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(
          _detectedUrl!,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
              ),
        ),
        if (_pendingPasskey != null) ...[
          const SizedBox(height: 4),
          Text(
            'Passkey loaded',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Colors.green.shade600,
                ),
          ),
        ],
        const Divider(height: 24),
        _infoRow('Name', info.message),
        _infoRow('Version', info.version),
        _infoRow('Status', info.status),
        _infoRow('Time', _formatServerTime(info.timestamp)),
        const SizedBox(height: 16),
        // Login failures set `_error`, but this connected view is a different
        // branch from manual entry — without rendering it here a bad login
        // just resets the button and strands the user with no explanation.
        if (_notice != null) _noticeBanner(),
        if (_error != null) _errorBanner(),
        TextField(
          controller: _usernameController,
          onChanged: _clearStaleError,
          decoration: const InputDecoration(
            labelText: 'Username',
            border: OutlineInputBorder(),
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          ),
          style: const TextStyle(fontSize: 14),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _passwordController,
          onChanged: _clearStaleError,
          decoration: const InputDecoration(
            labelText: 'Password',
            border: OutlineInputBorder(),
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          ),
          obscureText: true,
          style: const TextStyle(fontSize: 14),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _isLoggingIn ? null : _login,
          icon: _isLoggingIn
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.login),
          label: Text(_isLoggingIn ? 'Logging in...' : 'Login'),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () => setState(() {
            _detectedUrl = null;
            _pendingPasskey = null;
            _error = null;
            _notice = null;
            // A login may still be in flight for the card being abandoned. Its
            // identity guard discards the stale result, but the spinner flag is
            // left set — clear it here so a later "Backend Found" card can log
            // in instead of showing a permanently disabled Login button. This
            // action is deliberately kept enabled during login as the escape
            // hatch for a slow/stalled request; the guards in `_login` make it
            // safe to use at any point.
            _isLoggingIn = false;
          }),
          icon: const Icon(Icons.close, size: 18),
          label: const Text('Choose Different'),
        ),
      ],
    );
  }

  Widget _buildManualEntry() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_notice != null) _noticeBanner(),
        if (_error != null) _errorBanner(),
        Text(
          'Manual Entry',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _hostController,
                onChanged: _clearStaleError,
                decoration: const InputDecoration(
                  labelText: 'IP / Host',
                  hintText: '192.168.1.100',
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                ),
                style: const TextStyle(fontSize: 14),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 100,
              child: TextField(
                controller: _portController,
                onChanged: _clearStaleError,
                decoration: const InputDecoration(
                  labelText: 'Port',
                  hintText: '8000',
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                ),
                keyboardType: TextInputType.number,
                // Keep the field numeric so a stray letter cannot produce a
                // malformed `http://host:abc` URL and a raw FormatException.
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                style: const TextStyle(fontSize: 14),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: _testConnection,
          icon: const Icon(Icons.wifi_find, size: 18),
          label: const Text('Test Connection'),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () => _autoDetect(userInitiated: true),
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('Retry Auto-Detect'),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          onPressed: _scanWithCamera,
          icon: const Icon(Icons.camera_alt, size: 18),
          label: const Text('Scan with Camera'),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          onPressed: _pickAndScanQr,
          icon: const Icon(Icons.folder_open, size: 18),
          label: const Text('Load QR from File'),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          // Reopening the field used to keep whatever was left from the last
          // attempt, unselected, so typing or pasting appended to it and
          // Apply reported "Invalid passkey format" until the user selected
          // and deleted the old text by hand (findings-visual #5). A passkey
          // is a one-shot credential: start the field clean each time it is
          // shown and put the caret there so the next paste lands in it.
          onPressed: () {
            setState(() {
              _showPasskeyInput = !_showPasskeyInput;
              if (_showPasskeyInput) _passkeyController.clear();
            });
            if (_showPasskeyInput) {
              // The field is built by the setState above, so focus it once the
              // new subtree exists instead of focusing a detached node.
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _passkeyFocus.requestFocus();
              });
            } else {
              _passkeyFocus.unfocus();
            }
          },
          icon: const Icon(Icons.vpn_key, size: 18),
          label: const Text('Paste Passkey'),
        ),
        if (_showPasskeyInput) ...[
          const SizedBox(height: 8),
          TextField(
            controller: _passkeyController,
            focusNode: _passkeyFocus,
            onChanged: _clearStaleError,
            decoration: const InputDecoration(
              labelText: 'Paste passkey here',
              hintText: 'Base64-encoded passkey from server',
              helperText: 'Tap to select all',
              border: OutlineInputBorder(),
              isDense: true,
              contentPadding:
                  EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            ),
            maxLines: 1,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _applyPasskey(),
            style: const TextStyle(fontSize: 13, fontFamily: 'monospace'),
          ),
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: _pastePasskeyFromClipboard,
            icon: const Icon(Icons.content_paste, size: 18),
            label: const Text('Paste from Clipboard'),
          ),
          const SizedBox(height: 4),
          OutlinedButton.icon(
            onPressed: _applyPasskey,
            icon: const Icon(Icons.key, size: 18),
            label: const Text('Apply Passkey'),
          ),
        ],
      ],
    );
  }

  Widget _errorBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            Icons.warning,
            size: 18,
            color: Theme.of(context).colorScheme.error,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _error!,
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Neutral, informational banner for the automatic probe on first paint.
  /// Deliberately not an error: nothing has failed from the user's point of
  /// view, and the recovery paths sit directly below it.
  Widget _noticeBanner() {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: scheme.onSecondaryContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _notice!,
              style: TextStyle(
                fontSize: 13,
                color: scheme.onSecondaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static const _monthNames = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  /// Render the backend's `/` timestamp for a person instead of dropping the
  /// raw ISO string into the card.
  ///
  /// `2026-11-27T16:13:42.134180+00:00` is correct but unreadable and is the
  /// widest value on an otherwise compact card; microsecond precision also
  /// invites the reader to think it matters. Show the instant in UTC with a
  /// minute resolution and an explicit `UTC` label so it stays unambiguous.
  /// Anything unparseable is shown as-is rather than hidden.
  String _formatServerTime(String raw) {
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    final time = parsed.toUtc();
    final month = _monthNames[time.month - 1];
    final hour = time.hour.toString().padLeft(2, '0');
    final minute = time.minute.toString().padLeft(2, '0');
    return '$month ${time.day}, ${time.year} · $hour:$minute UTC';
  }

  Widget _infoRow(String label, String value) {
    // The values here come straight from the backend's `/` response (message,
    // version, status, timestamp) and are unbounded in length. A bare `Text`
    // as the second child of a `Row` has no width constraint, so a long value
    // (e.g. an ISO-8601 timestamp) clips or throws a render-overflow error at
    // narrow widths or large OS text-scaling — in the 440px-wide SetupDialog
    // with its 32px horizontal padding there is little slack. Mirror
    // home_screen's `_infoRow`: let the value flex, right-align it and use
    // theme text tokens so it soft-wraps (ellipsising a single unbreakable
    // token) instead of overflowing the card.
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: theme.textTheme.labelLarge),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
