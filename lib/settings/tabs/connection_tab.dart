import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../l10n/l10n.dart';
import '../../services/api_service/api_client.dart';
import '../../services/api_service/settings_service.dart';
import '../../services/backend_service.dart';
import '../../onboarding_screens/connect_screen.dart';
import '../app_language_card.dart';
import '../app_look_card.dart';
import '../experimental_mode_card.dart';
import '../test_result_format.dart';

class ConnectionTab extends StatefulWidget {
  final ApiClient apiClient;
  final BackendConnectionService backendService;
  final SettingsService settingsService;
  final VoidCallback onDisconnect;
  /// `access_token_expire_minutes` and `database_encryption_enabled` are
  /// writable on the backend but owned by the Security tab. The rows that show
  /// their current values jump straight there instead of being dead "(Security
  /// tab)" text, completing the navigation between the two settings screens.
  final VoidCallback onOpenSecurity;
  /// Bumped by the host when the Security tab changes a setting this tab shows
  /// read-only: the login password (mirrored into `frontend_password`, which
  /// drives GET /onboarding/passkey) and the token-expiry / DB-encryption keys
  /// shown from GET /settings. The hosted Connection tab stays alive in
  /// TabBarView, so it must re-read both endpoints on a change instead of
  /// showing stale values in its passkey card/QR or "Other values" rows.
  final int settingsVersion;

  const ConnectionTab({
    super.key,
    required this.apiClient,
    required this.backendService,
    required this.settingsService,
    required this.onDisconnect,
    required this.onOpenSecurity,
    this.settingsVersion = 0,
  });

  @override
  State<ConnectionTab> createState() => _ConnectionTabState();
}

class _ConnectionTabState extends State<ConnectionTab> {
  Map<String, dynamic>? _passkeyData;
  String? _passkeyString;
  Uint8List? _passkeyQr;
  bool _loadingPasskey = false;
  // The passkey decodes to the admin password, so it stays masked until the
  // user explicitly reveals it (VUX31-02, VC31 crit 10). Copy still works
  // while masked — revealing is only for visual inspection.
  bool _passkeyVisible = false;

  // The backend's health router (GET /health/secured) is a live, authenticated
  // probe. The root info above is cached at connect time; this confirms the
  // service is currently healthy and that the stored JWT is still accepted.
  Map<String, dynamic>? _healthData;
  bool _checkingHealth = false;
  bool _healthCheckFailed = false;

  // GET /health is the backend's unauthenticated liveness probe. Paired with
  // the authenticated check above it separates an outage (liveness fails) from
  // a rejected/expired token (liveness OK, secured check fails) — the last
  // backend capability the Connection tab never surfaced.
  Map<String, dynamic>? _livenessData;
  bool _checkingLiveness = false;

  Map<String, String> _settings = {};
  /// Last values returned by GET /settings, used to send only real changes on
  /// PUT /settings (echoing redacted secrets back would be meaningless).
  Map<String, String> _loadedSettings = {};
  bool _loadingSettings = false;
  bool _savingSettings = false;
  final _settingsFormKey = GlobalKey<FormState>();
  final _settingControllers = <String, TextEditingController>{};

  /// Keys PUT /settings accepts that have no dedicated editor in another tab.
  /// `secret_key` is rejected outright by the backend, `encryption_key` and
  /// `frontend_password` are redacted secrets, and the expiry/encryption
  /// toggles are owned by the Security tab — see [_securityManagedKeys] and
  /// [_isSecret].
  static const List<String> _writableKeys = [
    'app_name',
    'api_host',
    'api_port',
    'algorithm',
    'app_version',
  ];
  /// Keys that are writable on the backend but edited in the Security tab.
  static const Set<String> _securityManagedKeys = {
    'access_token_expire_minutes',
    'database_encryption_enabled',
  };
  /// api_service/auth.py feeds this config key straight into python-jose's
  /// jwt.encode()/jwt.decode() for every token. The backend's secret is a shared
  /// hex string (database.py seeds `secrets.token_hex(32)`), so only the HMAC
  /// algorithms work — a typo like "HS255" (or an RSA/EC value the secret cannot
  /// sign with) breaks login for every user. Restrict the field to the real
  /// choices instead of accepting any string and failing at request time.
  static const Set<String> _supportedAlgorithms = {'HS256', 'HS384', 'HS512'};
  /// GET /onboarding/passkey derives its payload (and QR) from these config
  /// keys — see onboarding_router.py::_get_passkey_data. `api_host`/`api_port`
  /// are edited by this tab's settings form; `frontend_password` changes in the
  /// Security tab. After any of them changes the cached passkey shown below is
  /// stale, so it must be re-fetched rather than left showing the old host/port
  /// or credential.
  static const Set<String> _passkeyConfigKeys = {
    'api_host',
    'api_port',
    'frontend_password',
  };

  @override
  void initState() {
    super.initState();
    for (final key in _writableKeys) {
      _settingControllers[key] = TextEditingController();
    }
    widget.backendService.addListener(_onServiceChanged);
    widget.backendService.startMonitoring();
    if (widget.backendService.isConnected) {
      _fetchPasskey();
      _loadSettings();
    }
  }

  @override
  void dispose() {
    widget.backendService.removeListener(_onServiceChanged);
    // The backend service is app-scoped. Its health monitor is started by the
    // app shell and stopped only when the session/app is torn down; leaving
    // this tab must not cancel connection-loss detection for the whole app.
    for (final controller in _settingControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(ConnectionTab old) {
    super.didUpdateWidget(old);
    // The Security tab can change settings this tab shows read-only at any time:
    // `frontend_password` (mirrored after a password change) drives both the
    // decoded Host/Password card and the QR via GET /onboarding/passkey, while
    // token expiry and DB encryption come from GET /settings. A cached passkey
    // would hand a second device stale credentials and the "Other values" rows
    // would keep the old TTL/encryption state until a manual refresh or
    // reconnect. Re-read both on a new version, matching how the Alarms tab
    // re-reads /time/config.
    if (widget.settingsVersion != old.settingsVersion &&
        widget.backendService.isConnected) {
      _fetchPasskey();
      _loadSettings();
    }
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
    if (widget.backendService.isConnected) {
      _fetchPasskey();
      _loadSettings();
    } else {
      _passkeyData = null;
      _passkeyString = null;
      _passkeyQr = null;
      _settings = {};
      _healthData = null;
      _healthCheckFailed = false;
      _livenessData = null;
    }
  }

  Future<void> _fetchPasskey() async {
    setState(() => _loadingPasskey = true);
    try {
      final data = await widget.apiClient.get('/onboarding/passkey');
      final passkeyStr = data['passkey'] as String?;
      Map<String, dynamic>? decoded;
      if (passkeyStr != null) {
        try {
          // onboarding_router.py builds this with base64.urlsafe_b64encode,
          // whose '-'/'_' alphabet Dart's standard base64 decoder rejects
          // (FormatException). Decode URL-safe first, then fall back to the
          // standard alphabet for any legacy passkeys, so the derived
          // Host/Username/Password/Encryption card never silently vanishes
          // just because the generated password produced a '-' or '_'.
          // The PNG `qr_code` below is plain base64.b64encode and stays as-is.
          late final Uint8List bytes;
          try {
            bytes = base64Url.decode(passkeyStr);
          } on FormatException {
            bytes = base64.decode(passkeyStr);
          }
          final raw = utf8.decode(bytes);
          decoded = jsonDecode(raw) as Map<String, dynamic>;
        } catch (_) {}
      }
      // The backend returns the same passkey as a PNG QR code (base64) so a
      // second device can scan it instead of copying the long passkey string.
      Uint8List? qrBytes;
      final qrCode = data['qr_code'] as String?;
      if (qrCode != null) {
        try {
          qrBytes = base64.decode(qrCode);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _passkeyString = passkeyStr;
        _passkeyData = decoded;
        _passkeyQr = qrBytes;
        _loadingPasskey = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _passkeyData = null;
          _passkeyString = null;
          _passkeyQr = null;
          _loadingPasskey = false;
        });
      }
    }
  }

  Future<void> _loadSettings() async {
    if (!widget.backendService.isConnected) return;
    if (!mounted) return;
    setState(() => _loadingSettings = true);
    try {
      final settings = await widget.settingsService.getSettings();
      if (!mounted) return;
      setState(() {
        _settings = settings;
        _loadedSettings = settings;
        for (final key in _writableKeys) {
          _settingControllers[key]!.text = settings[key] ?? '';
        }
        _loadingSettings = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingSettings = false);
    }
  }

  String? _validateSetting(String key, String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return tr('Required');
    if (key == 'api_port') {
      final port = int.tryParse(text);
      if (port == null || port < 1 || port > 65535) {
        return tr('Enter a port between 1 and 65535');
      }
    }
    // The backend does not validate `algorithm` on PUT /settings: any string is
    // stored, then used to sign/verify every JWT. Mirror the HMAC values the
    // shared secret actually supports here so a bad value is caught in the form
    // instead of locking everyone out of the backend.
    if (key == 'algorithm' && !_supportedAlgorithms.contains(text)) {
      return tr('Use HS256, HS384 or HS512');
    }
    return null;
  }

  String? _helperFor(String key) {
    if (key == 'api_host' || key == 'api_port') {
      return tr('Applied after the backend restarts');
    }
    if (key == 'algorithm') {
      return tr('JWT signing algorithm: HS256, HS384 or HS512');
    }
    return null;
  }

  static bool _isSecret(String key) =>
      key.endsWith('_key') || key == 'frontend_password';

  Future<void> _saveSettings() async {
    if (!(_settingsFormKey.currentState?.validate() ?? false)) return;
    // Only send keys the user actually changed. Echoing redacted secrets or
    // security-managed keys is pointless (secret_key is rejected outright on
    // PUT /settings), so keep the payload to the editable keys that differ.
    final changed = <String, String>{};
    for (final key in _writableKeys) {
      final value = _settingControllers[key]!.text.trim();
      if (value != (_loadedSettings[key] ?? '')) changed[key] = value;
    }
    if (changed.isEmpty) {
      _showMessage(tr('No changes to save'));
      return;
    }
    // The connection card above encodes api_host/api_port into the passkey and
    // QR. Saving a new host/port here would otherwise leave that card showing
    // the old connection details until a reconnect — refresh it when any
    // passkey-feeding key was part of this save.
    final refreshPasskey = changed.keys.any(_passkeyConfigKeys.contains);
    if (!mounted) return;
    setState(() => _savingSettings = true);
    try {
      final updated = await widget.settingsService.updateSettings(changed);
      if (!mounted) return;
      setState(() {
        _settings = updated;
        _loadedSettings = updated;
        for (final key in _writableKeys) {
          _settingControllers[key]!.text = updated[key] ?? '';
        }
        _savingSettings = false;
      });
      _showMessage(tr('Settings saved'));
      if (refreshPasskey) _fetchPasskey();
    } catch (e) {
      if (!mounted) return;
      setState(() => _savingSettings = false);
      _showMessage(tr('Failed to save settings: {0}', [e]), isError: true);
    }
  }

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError
            ? Theme.of(context).colorScheme.error
            : Colors.green.shade600,
      ),
    );
  }

  static String _labelFor(String key) {
    return key
        .split('_')
        .map((word) => word.isEmpty
            ? word
            : word[0].toUpperCase() + word.substring(1))
        .join(' ');
  }

  Future<void> _doReconnect() async {
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(tr('Reconnect'))),
          body: Center(
            child: ConnectContent(
              backendService: widget.backendService,
              apiClient: widget.apiClient,
              onConnected: () {
                if (!mounted) return;
                final url = widget.backendService.currentUrl;
                if (url != null) {
                  widget.apiClient.setBaseUrl(url);
                  final token = widget.backendService.token;
                  if (token != null) {
                    widget.backendService.installConnectedSession(widget.apiClient);
                  }
                  widget.backendService.saveUrl(url);
                  widget.backendService.startMonitoring();
                }
                Navigator.pop(context, true);
              },
              initialUrl: widget.backendService.currentUrl,
            ),
          ),
        ),
      ),
    );
    if (result == true && mounted) {
      setState(() {});
    }
  }

  void _copyToClipboard(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('{0} copied to clipboard', [label])), backgroundColor: Colors.green.shade600),
    );
  }

  /// Exposes the backend's raw PNG QR route (GET /onboarding/passkey.qr),
  /// which the Connection tab never used: it only rendered the small QR
  /// decoded from the `qr_code` field of GET /onboarding/passkey. That 180px
  /// preview is often too small for a second device to scan reliably, so open
  /// the raw endpoint full-screen. The route is authenticated, so forward the
  /// active JWT; a fresh request also guarantees the image reflects the
  /// backend's current host/port/password rather than a cached preview.
  void _showFullScreenQr() {
    final token = widget.apiClient.token;
    final headers = <String, String>{
      if (token != null) 'Authorization': 'Bearer $token',
    };
    final qrUrl = '${widget.apiClient.baseUrl}/onboarding/passkey.qr';
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Passkey QR — scan to connect')),
        content: SizedBox(
          width: 320,
          height: 320,
          child: Image.network(
            qrUrl,
            headers: headers,
            fit: BoxFit.contain,
            loadingBuilder: (_, child, progress) => progress == null
                ? child
                : const Center(child: CircularProgressIndicator()),
            errorBuilder: (_, _, _) => Center(
              child: Text(
                tr('Could not load QR code from the backend'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13),
              ),
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Close')),
          ),
        ],
      ),
    );
  }

  /// Exposes the backend's authenticated health-check capability
  /// (GET /health/secured). Unlike the cached root info shown above, this is a
  /// live probe that also verifies the stored token is still accepted.
  Future<void> _checkHealth() async {
    if (!mounted) return;
    setState(() => _checkingHealth = true);
    try {
      final data = await widget.apiClient.get('/health/secured');
      if (!mounted) return;
      setState(() {
        _healthData = data;
        _healthCheckFailed = false;
        _checkingHealth = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _healthCheckFailed = true;
        _checkingHealth = false;
      });
      _showMessage(tr('Health check failed: {0}', [e]), isError: true);
    }
  }

  /// Exposes the backend's unauthenticated liveness probe (GET /health). The
  /// authenticated check above needs a valid JWT, so on its own a failure is
  /// ambiguous: the service may be down or the stored token may be rejected.
  /// Liveness has no auth dependency, so a healthy result here with a failed
  /// secured check pins the problem on the token. Forward the JWT that
  /// [ApiClient.get] already attaches when present — the route ignores it, but
  /// a stale token must not be mistaken for the cause of a liveness failure.
  Future<void> _checkLiveness() async {
    if (!mounted) return;
    setState(() => _checkingLiveness = true);
    try {
      final data = await widget.apiClient.get('/health');
      if (!mounted) return;
      setState(() {
        _livenessData = data;
        _checkingLiveness = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _checkingLiveness = false);
      _showMessage(tr('Liveness check failed: {0}', [e]), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.backendService;
    final connected = service.isConnected;
    final info = service.backendInfo;
    final url = service.currentUrl;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      connected ? Icons.check_circle : Icons.cloud_off,
                      color: connected ? Colors.green.shade600 : Colors.orange.shade700,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      connected ? tr('Connected') : tr('Disconnected'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
                if (info != null) ...[
                  const SizedBox(height: 12),
                  _infoRow(tr('Backend URL'), url ?? '-'),
                  _infoRow(tr('Name'), info.message),
                  _infoRow(tr('Version'), info.version),
                  _infoRow(tr('Status'), info.status),
                  _infoRow(tr('Server Time'), info.timestamp),
                ] else if (url != null) ...[
                  const SizedBox(height: 12),
                  _infoRow(tr('Stored URL'), url),
                ],
                if (service.error != null && !connected) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.warning, size: 16, color: Theme.of(context).colorScheme.error),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(tr(service.error!),
                              style: TextStyle(
                                  fontSize: 12, color: Theme.of(context).colorScheme.onErrorContainer)),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _doReconnect,
                        icon: const Icon(Icons.wifi_find, size: 18),
                        label: Text(tr('Reconnect')),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          showDialog(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: Text(tr('Disconnect')),
                              content: Text(tr('Clear backend connection?')),
                              actions: [
                                TextButton(
                                    onPressed: () => Navigator.pop(ctx),
                                    child: Text(tr('Cancel'))),
                                FilledButton(
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    widget.onDisconnect();
                                  },
                                  child: Text(tr('Disconnect')),
                                ),
                              ],
                            ),
                          );
                        },
                        icon: const Icon(Icons.link_off, size: 18),
                        label: Text(tr('Disconnect')),
                      ),
                    ),
                  ],
                ),
                if (connected) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _checkingHealth ? null : _checkHealth,
                      icon: _checkingHealth
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.monitor_heart, size: 18),
                      label: Text(tr('Check Health')),
                    ),
                  ),
                  if (_healthData != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _infoRow(tr('Status'), _healthData!['status']?.toString() ?? '-'),
                          // base.py emits a real bool, but a cached/proxied
                          // payload can carry "true"/"1". A bare `== true`
                          // would then falsely report "No" for a working
                          // authenticated probe. Reuse the shared defensive
                          // flag reader every other capability row uses.
                          _infoRow(tr('Authenticated'),
                              parseBoolFlag(_healthData!['authenticated'])
                                  ? tr('Yes')
                                  : tr('No')),
                          _infoRow(tr('Version'), _healthData!['version']?.toString() ?? '-'),
                          _infoRow(tr('Server Time'), _healthData!['timestamp']?.toString() ?? '-'),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _checkingLiveness ? null : _checkLiveness,
                      icon: _checkingLiveness
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.favorite_border, size: 18),
                      label: Text(tr('Check Liveness (no auth)')),
                    ),
                  ),
                  if (_livenessData != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _infoRow(tr('Status'), _livenessData!['status']?.toString() ?? '-'),
                          _infoRow(tr('Version'), _livenessData!['version']?.toString() ?? '-'),
                          _infoRow(tr('Server Time'), _livenessData!['timestamp']?.toString() ?? '-'),
                        ],
                      ),
                    ),
                    // The two probes together answer the question the
                    // authenticated check alone cannot: if the backend answers
                    // an unauthenticated request but rejected the secured one,
                    // the JWT is the problem, not connectivity.
                    if (_healthCheckFailed && !_checkingHealth)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        // "Refresh the token in the Security tab" used to be
                        // plain text — a navigation dead end. The two probes
                        // already diagnosed an expired/rejected JWT; route
                        // straight to the tab that owns the token refresh
                        // (the same callback the security-managed setting rows
                        // use) instead of leaving the user to hunt the sidebar.
                        child: InkWell(
                          onTap: widget.onOpenSecurity,
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  tr('Backend is reachable but rejected the authenticated check — refresh the token in the Security tab.'),
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.orange.shade800),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(Icons.arrow_forward_ios,
                                  size: 12, color: Colors.orange.shade800),
                            ],
                          ),
                        ),
                      ),
                  ],
                ],
              ],
            ),
          ),
        ),
        if (connected) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.vpn_key, size: 20, color: Theme.of(context).colorScheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(tr('Connection Info'), style: Theme.of(context).textTheme.titleMedium),
                      ),
                      // The passkey/QR is a live view of the backend's current
                      // host/port/credential. Offer an explicit refresh so a
                      // change made elsewhere (e.g. the password edited in the
                      // Security tab) does not leave a stale credential here.
                      IconButton(
                        tooltip: tr('Refresh passkey'),
                        icon: const Icon(Icons.refresh, size: 18),
                        onPressed: _loadingPasskey ? null : _fetchPasskey,
                      ),
                    ],
                  ),
                  if (_loadingPasskey)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: LinearProgressIndicator(),
                    )
                  else if (_passkeyData != null) ...[
                    const SizedBox(height: 12),
                    _infoRow(tr('Host'), '${_passkeyData!['host'] ?? '-'}:${_passkeyData!['port'] ?? '-'}'),
                    _infoRow(tr('Username'), _passkeyData!['username']?.toString() ?? '-'),
                    // The passkey payload also carries the backend's SQLCipher
                    // capability flag. Surface it here alongside the other
                    // decoded fields so the connection card reflects every
                    // value GET /onboarding/passkey offers, not just the
                    // credential fields.
                    _infoRow(
                      tr('Encryption Available'),
                      // onboarding_router.py emits a real bool, but the
                      // passkey is a base64 JSON blob that may be cached or
                      // re-serialised by a proxy with a stringified flag.
                      parseBoolFlag(_passkeyData!['encryption_available'])
                          ? tr('Yes')
                          : tr('No'),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(tr('Password'), style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // The masked placeholder was missing at narrow
                            // widths, leaving Copy as the only affordance
                            // (VUX31-02). Dots keep the secret-readable shape
                            // at every width without exposing the value.
                            Text(
                              '••••••••',
                              style: TextStyle(
                                fontSize: 13,
                                letterSpacing: 2,
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () => _copyToClipboard(_passkeyData!['password']?.toString() ?? '', tr('Password')),
                              icon: const Icon(Icons.copy, size: 14),
                              label: Text(tr('Copy'), style: TextStyle(fontSize: 12)),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const Divider(height: 16),
                    if (_passkeyString != null) ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(tr('Passkey'), style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                          TextButton.icon(
                            onPressed: () => setState(() => _passkeyVisible = !_passkeyVisible),
                            icon: Icon(_passkeyVisible ? Icons.visibility_off : Icons.visibility, size: 14),
                            label: Text(_passkeyVisible ? tr('Hide') : tr('Reveal'),
                                style: const TextStyle(fontSize: 12)),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: _passkeyVisible
                            ? SelectableText(
                                _passkeyString!,
                                style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                              )
                            : Text(
                                // Show only the shape while masked: a prefix
                                // plus the length, so the row no longer
                                // dominates the card with 8 lines of secret.
                                tr('{0}… ({1} chars, hidden)', [_passkeyString!.substring(0, _passkeyString!.length.clamp(0, 8)), _passkeyString!.length]),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontFamily: 'monospace',
                                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                                ),
                              ),
                      ),
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () => _copyToClipboard(_passkeyString!, tr('Passkey')),
                          icon: const Icon(Icons.copy, size: 14),
                          label: Text(tr('Copy Passkey'), style: TextStyle(fontSize: 12)),
                        ),
                      ),
                    ],
                    if (_passkeyQr != null) ...[
                      const Divider(height: 16),
                      Text(tr('Passkey QR Code'),
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                      const SizedBox(height: 8),
                      Center(
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Image.memory(
                            _passkeyQr!,
                            width: 180,
                            height: 180,
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) => const Icon(
                              Icons.qr_code_2,
                              size: 120,
                              color: Colors.black54,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Center(
                        child: TextButton.icon(
                          onPressed: _showFullScreenQr,
                          icon: const Icon(Icons.fullscreen, size: 16),
                          label: Text(tr('View full screen'),
                              style: TextStyle(fontSize: 12)),
                        ),
                      ),
                      Center(
                        child: Text(
                          tr('Scan with another device to connect'),
                          style: TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                      ),
                    ],
                  ] else
                    Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(tr('Could not load passkey'), style: TextStyle(fontSize: 13, color: Colors.grey)),
                    ),
                ],
              ),
            ),
          ),
        ],
        if (connected) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.tune,
                          size: 20, color: Theme.of(context).colorScheme.primary),
                      const SizedBox(width: 8),
                      Text(tr('Backend Settings'),
                          style: Theme.of(context).textTheme.titleMedium),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_loadingSettings && _settings.isEmpty)
                    const LinearProgressIndicator()
                  else ...[
                    Form(
                      key: _settingsFormKey,
                      child: Column(
                        children: [
                          for (final key in _writableKeys) ...[
                            TextFormField(
                              controller: _settingControllers[key],
                              decoration: InputDecoration(
                                labelText: _labelFor(key),
                                border: const OutlineInputBorder(),
                                isDense: true,
                                helperText: _helperFor(key),
                              ),
                              keyboardType: key == 'api_port'
                                  ? TextInputType.number
                                  : TextInputType.text,
                              inputFormatters: key == 'api_port'
                                  ? [FilteringTextInputFormatter.digitsOnly]
                                  : null,
                              // A wrong algorithm bricks authentication, so
                              // surface the error as the user types rather than
                              // only when Save is pressed.
                              autovalidateMode:
                                  key == 'algorithm'
                                      ? AutovalidateMode.onUserInteraction
                                      : AutovalidateMode.disabled,
                              validator: (value) => _validateSetting(key, value),
                            ),
                            const SizedBox(height: 8),
                          ],
                          Align(
                            alignment: Alignment.centerRight,
                            child: FilledButton.icon(
                              onPressed: _savingSettings ? null : _saveSettings,
                              icon: _savingSettings
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2))
                                  : const Icon(Icons.save, size: 16),
                              label: Text(tr('Save')),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_settings.isNotEmpty) ...[
                      const Divider(height: 16),
                      Text(tr('Other values'),
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                      const SizedBox(height: 4),
                      for (final entry in (_settings.entries.toList()
                        ..sort((a, b) => a.key.compareTo(b.key))))
                        if (!_writableKeys.contains(entry.key))
                          // Security-managed keys are real, editable backend
                          // settings — route to the tab that owns them instead
                          // of leaving the user to hunt through the sidebar.
                          _securityManagedKeys.contains(entry.key)
                              ? _securitySettingRow(entry.key, entry.value)
                              : _infoRow(
                                  _labelFor(entry.key),
                                  _isSecret(entry.key) ? '••••••••' : entry.value,
                                ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        const AppLookCard(),
        const SizedBox(height: 12),
        const AppLanguageCard(),
        const SizedBox(height: 12),
        ExperimentalModeCard(apiClient: widget.apiClient),
      ],
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          Flexible(child: Text(value, textAlign: TextAlign.end, style: const TextStyle(fontSize: 13))),
        ],
      ),
    );
  }

  /// A read-only display of a setting that is actually edited in the Security
  /// tab. Making the row tappable (with a primary-coloured value and chevron)
  /// turns the old "(Security tab)" hint into a real navigation affordance.
  Widget _securitySettingRow(String key, String value) {
    final color = Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: widget.onOpenSecurity,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(_labelFor(key),
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            Flexible(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Flexible(
                    child: Text(value,
                        textAlign: TextAlign.end,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: color)),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.arrow_forward_ios, size: 12, color: color),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

}
