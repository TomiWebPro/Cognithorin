import 'package:flutter/material.dart';
import '../../services/api_service/api_client.dart';
import '../../services/api_service/settings_service.dart';
import '../../services/backend_service.dart';
import '../test_result_format.dart';

class SecurityTab extends StatefulWidget {
  final SettingsService settingsService;
  final ApiClient apiClient;
  final BackendConnectionService backendService;
  /// Signals that a security-owned backend setting was changed. This covers the
  /// login password (mirrored into the backend's `frontend_password` key, which
  /// drives GET /onboarding/passkey), the token expiry and database-encryption
  /// toggles. The Connection tab is kept alive by TabBarView and shows all of
  /// these as read-only values from GET /settings (plus the cached passkey/QR);
  /// without a bump it would keep showing stale values until a manual refresh
  /// or reconnect. The host bumps a version through this callback so that tab
  /// re-fetches after every successful change.
  final VoidCallback? onSettingsChanged;

  const SecurityTab({
    super.key,
    required this.settingsService,
    required this.apiClient,
    required this.backendService,
    this.onSettingsChanged,
  });

  @override
  State<SecurityTab> createState() => _SecurityTabState();
}

class _SecurityTabState extends State<SecurityTab> {
  Map<String, dynamic> _securityData = {};
  List<Map<String, dynamic>> _users = [];
  /// Username owning the active JWT, from the auth router's GET /users/me.
  String? _currentUser;
  bool _loading = true;
  bool _loadingUsers = true;
  bool _refreshing = false;
  /// `expires_in_minutes` from the last successful POST /settings/token/refresh.
  /// The endpoint returns the active TTL alongside the JWT; surface it here so
  /// a refresh reports how long the new token is valid for.
  num? _lastRefreshedTtl;
  bool _saving = false;
  bool _togglingEncryption = false;
  late TextEditingController _tokenExpiryController;
  final _expiryFormKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _tokenExpiryController = TextEditingController();
    _loadSecuritySettings().catchError((_) {});
    _loadUsers();
    _loadCurrentUser();
  }

  @override
  void dispose() {
    _tokenExpiryController.dispose();
    super.dispose();
  }

  Future<void> _loadSecuritySettings() async {
    setState(() => _loading = true);
    try {
      final data = await widget.settingsService.getSecuritySettings();
      if (!mounted) return;
      setState(() {
        _securityData = data;
        _tokenExpiryController.text =
            data['access_token_expire_minutes']?.toString() ?? '10';
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      rethrow;
    }
  }

  Future<void> _loadUsers() async {
    setState(() => _loadingUsers = true);
    try {
      final users = await widget.settingsService.getUsers();
      if (!mounted) return;
      setState(() {
        _users = users;
        _loadingUsers = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingUsers = false);
    }
  }

  /// Exposes the auth router's GET /users/me capability: the Account card
  /// otherwise lets the user change the password (or refresh the token) without
  /// ever showing which account owns the active JWT. This is a read-only
  /// diagnostic, so a failed lookup never blocks the rest of the Security tab.
  Future<void> _loadCurrentUser() async {
    try {
      final data = await widget.apiClient.get('/users/me');
      if (!mounted) return;
      setState(() => _currentUser = data['username'] as String?);
    } catch (_) {
      // Keep the Account card usable even if the identity lookup fails.
    }
  }

  void _showSnack(String message, {required bool success}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: success
            ? Colors.green.shade600
            : Theme.of(context).colorScheme.error,
      ),
    );
  }

  // Mirrors the backend password policy (_validate_password in
  // settings_router.py) so the user gets inline feedback instead of a
  // round-trip 400 from PUT /settings/users/me/password or POST /settings/users.
  // Python's len() counts Unicode code points and str.isupper()/islower()/
  // isdigit() are Unicode-aware, while Dart's String.length counts UTF-16 code
  // units and the ASCII [A-Z]/[a-z]/[0-9] classes match only Latin/digits.
  // The old checks both rejected valid input (e.g. "passwördÉ1" — É/ö are
  // cased for Python but not for [A-Z]/[a-z]) and accepted invalid input
  // (e.g. "😀😀😀A1a" is 9 UTF-16 units but only 6 code points, so it passed
  // the length check and was then rejected by the backend).
  static bool _isUpperRune(int rune) {
    final char = String.fromCharCode(rune);
    return char.toUpperCase() == char && char.toLowerCase() != char;
  }

  static bool _isLowerRune(int rune) {
    final char = String.fromCharCode(rune);
    return char.toLowerCase() == char && char.toUpperCase() != char;
  }

  // Python's str.isdigit() covers every script's decimal digits, including
  // Arabic-Indic (٣) and fullwidth (３) forms a plain [0-9] check misses.
  static final _digitPattern = RegExp(r'\p{Nd}', unicode: true);
  static bool _isDigitRune(int rune) =>
      _digitPattern.hasMatch(String.fromCharCode(rune));

  static String? _validatePassword(String? value) {
    if (value == null) return 'At least 8 characters';
    final runes = value.runes.toList();
    if (runes.length < 8) return 'At least 8 characters';
    if (!runes.any(_isUpperRune)) return 'One uppercase letter required';
    if (!runes.any(_isLowerRune)) return 'One lowercase letter required';
    if (!runes.any(_isDigitRune)) return 'One digit required';
    return null;
  }

  // Mirrors security_router.py's TTL rule: PUT /settings/security rejects a
  // `access_token_expire_minutes` outside 0.5–10.0 with a 422. Validate in the
  // form so bad input shows an inline error instead of a transient SnackBar
  // that closes on the next frame while leaving the invalid value in place.
  static String? _validateTokenExpiry(String? value) {
    final parsed = double.tryParse(value?.trim() ?? '');
    if (parsed == null) return 'Enter a number of minutes';
    // double.tryParse accepts "NaN"/"Infinity". NaN slips past both range
    // comparisons below (every comparison with it is false) and is stored by
    // the backend, whose float('NaN') also passes its 0.5–10.0 check — then
    // auth.py's timedelta(minutes=nan) raises and every later login/refresh
    // fails while this form happily reported "Token expiry saved". Guard it
    // here, mirroring the Time tab's ratio validator which feeds the same JWT
    // pipeline. Infinity would be rejected by the range check, but reject it
    // inline too so the field never holds a value the backend cannot use.
    if (parsed.isNaN || parsed.isInfinite) return 'Enter a finite number';
    if (parsed < 0.5 || parsed > 10) return 'Between 0.5 and 10 minutes';
    return null;
  }

  Future<void> _showChangePasswordDialog() async {
    final formKey = GlobalKey<FormState>();
    final oldCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    var busy = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Change Password'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: oldCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Current password',
                      border: OutlineInputBorder(),
                      isDense: true),
                  obscureText: true,
                  autofocus: true,
                  validator: (v) =>
                      v == null || v.isEmpty ? 'Required' : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: newCtrl,
                  decoration: const InputDecoration(
                      labelText: 'New password',
                      border: OutlineInputBorder(),
                      isDense: true),
                  obscureText: true,
                  validator: _validatePassword,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: confirmCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Confirm new password',
                      border: OutlineInputBorder(),
                      isDense: true),
                  obscureText: true,
                  validator: (v) => v != newCtrl.text
                      ? 'Passwords do not match'
                      : null,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Min 8 chars, with upper, lower and digit.',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (!formKey.currentState!.validate()) return;
                      setDialogState(() => busy = true);
                      try {
                        await widget.settingsService.changePassword(
                          oldCtrl.text,
                          newCtrl.text,
                        );
                        // PUT /settings/users/me/password only updates the
                        // backend hash. The app re-authenticates with the
                        // stored credentials on JWT expiry (heartbeat) and on
                        // next launch, so leaving them stale makes the next
                        // auto-relogin post the OLD password, get a 401 and
                        // drop the connection. Keep them in sync with the new
                        // password now that it is known. The username comes
                        // from /users/me, falling back to the saved one when
                        // that read-only lookup failed.
                        try {
                          final (savedUsername, _) =
                              await widget.backendService.loadCredentials();
                          final username = _currentUser ?? savedUsername;
                          if (username != null) {
                            await widget.backendService
                                .saveCredentials(username, newCtrl.text);
                          }
                        } catch (_) {
                          // Best-effort: the password did change on the
                          // backend. A secure-storage hiccup must not be
                          // misreported as a failed password change.
                        }
                        // The onboarding passkey shown in the Connection tab is
                        // built by GET /onboarding/passkey from the backend's
                        // `frontend_password` config key. PUT /settings/users/me/password
                        // only rotates the login hash and leaves that key at the
                        // old value, so a second device scanning the QR (or this
                        // app after a restart/reconnect) is handed stale
                        // credentials. `frontend_password` IS the login password,
                        // so mirror the new value into the config now that it is
                        // known. Best-effort: the password change already
                        // succeeded, and the current JWT stays valid (the router
                        // does not bump token_version), so a transient
                        // settings-write failure must not be reported as a
                        // failed password change.
                        try {
                          await widget.settingsService
                              .updateSettings({'frontend_password': newCtrl.text});
                          // Tell the host the mirrored credential changed so the
                          // Connection tab drops its cached passkey/QR and reads
                          // the new one from GET /onboarding/passkey. Best-effort
                          // mirror failures keep the old cache (the backend still
                          // has the old value in that case), so only signal on a
                          // successful write.
                          widget.onSettingsChanged?.call();
                        } catch (_) {}
                        if (ctx.mounted) Navigator.pop(ctx);
                        _showSnack('Password changed', success: true);
                      } catch (e) {
                        if (!ctx.mounted) return;
                        setDialogState(() => busy = false);
                        _showSnack('Failed to change password: $e',
                            success: false);
                      }
                    },
              child: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Change'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCreateUserDialog() async {
    final formKey = GlobalKey<FormState>();
    final usernameCtrl = TextEditingController();
    final passwordCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    var busy = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Add User'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: usernameCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Username',
                      border: OutlineInputBorder(),
                      isDense: true),
                  autofocus: true,
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? 'Required' : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: passwordCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Password',
                      border: OutlineInputBorder(),
                      isDense: true),
                  obscureText: true,
                  validator: _validatePassword,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: confirmCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Confirm password',
                      border: OutlineInputBorder(),
                      isDense: true),
                  obscureText: true,
                  validator: (v) => v != passwordCtrl.text
                      ? 'Passwords do not match'
                      : null,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Min 8 chars, with upper, lower and digit.',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (!formKey.currentState!.validate()) return;
                      setDialogState(() => busy = true);
                      final name = usernameCtrl.text.trim();
                      try {
                        await widget.settingsService.createUser(
                          name,
                          passwordCtrl.text,
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        await _loadUsers();
                        _showSnack('User $name created', success: true);
                      } catch (e) {
                        if (!ctx.mounted) return;
                        setDialogState(() => busy = false);
                        _showSnack('Failed to create user: $e',
                            success: false);
                      }
                    },
              child: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Create'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _forceRefreshToken() async {
    setState(() => _refreshing = true);
    try {
      final result = await widget.settingsService.refreshToken();
      final newToken = result['access_token'] as String?;
      if (newToken == null) {
        // A 200 without an access_token is not a success: no token was rotated
        // and both holders still carry the old one. Treat it as a failure so the
        // user gets feedback instead of the button spinning to a silent no-op.
        throw Exception('Refresh response did not contain an access token');
      }
      // Both holders must see the refreshed JWT. The heartbeat in
      // BackendConnectionService authenticates with its own token; if it
      // keeps the old one, that token's expiry triggers a re-login which
      // bumps token_version and invalidates the JWT ApiClient just received.
      widget.apiClient.setToken(newToken);
      widget.backendService.setToken(newToken);
      // Both holders above are in-memory only by design: the merged
      // BackendConnectionService documents that the JWT is never written to
      // secure storage (only the username/password credentials are persisted,
      // and a fresh JWT is minted from them on restart), so there is no
      // saveToken/loadToken API and nothing further to persist here. A
      // storage failure is non-fatal anyway: the in-memory holders are already
      // rotated, and the heartbeat re-login re-establishes a token once the
      // old one expires, so do not report the (successful) refresh as failed.
      // POST /settings/token/refresh also reports the active TTL. Parse it
      // defensively (a numeric or numeric-string value) and keep the previous
      // value on a malformed response — the token itself was rotated fine.
      final rawTtl = result['expires_in_minutes'];
      final ttl = rawTtl is num
          ? rawTtl
          : num.tryParse(rawTtl?.toString() ?? '');
      if (!mounted) return;
      setState(() {
        if (ttl != null) _lastRefreshedTtl = ttl;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: const Text('Token refreshed successfully'),
            backgroundColor: Colors.green.shade600),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Failed to refresh token: $e'),
            backgroundColor: Theme.of(context).colorScheme.error),
      );
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _saveTokenExpiry() async {
    if (!(_expiryFormKey.currentState?.validate() ?? false)) return;
    final value = double.parse(_tokenExpiryController.text.trim());
    setState(() => _saving = true);
    try {
      await widget.settingsService
          .updateSecuritySettings({'access_token_expire_minutes': value.toString()});
      // The Connection tab shows this key as a read-only "Other values" row
      // sourced from GET /settings. Signal the host so it re-reads that map —
      // otherwise the row keeps showing the previous TTL for the rest of the
      // session (TabBarView keeps the Connection tab alive).
      widget.onSettingsChanged?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: const Text('Token expiry saved'),
            backgroundColor: Colors.green.shade600),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Failed to save: $e'),
            backgroundColor: Theme.of(context).colorScheme.error),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleDbEncryption(bool enable) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Change Database Encryption'),
        content: Text(
          enable
              ? 'This will encrypt all existing database files. '
                  'The service will be temporarily unavailable during this process. Continue?'
              : 'This will decrypt all existing database files. '
                  'The service will be temporarily unavailable during this process. Continue?',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirm')),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _togglingEncryption = true);
    try {
      await widget.settingsService
          .updateSecuritySettings({'database_encryption_enabled': enable.toString()});
      // Mirror the token-expiry path: the Connection tab's read-only encryption
      // row comes from GET /settings and would otherwise stay stale. The backend
      // may briefly be unavailable while it (de)encrypts the DB; the reload is
      // best-effort and the service-change listener reconciles once it is back.
      widget.onSettingsChanged?.call();
      _securityData['database_encryption_enabled'] = enable;
      try {
        await _loadSecuritySettings();
      } catch (_) {}
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(enable ? 'Database encryption enabled' : 'Database encryption disabled'),
            backgroundColor: Colors.green.shade600),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Failed to change encryption: $e'),
            backgroundColor: Theme.of(context).colorScheme.error),
      );
    } finally {
      if (mounted) setState(() => _togglingEncryption = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());

    // GET /settings/security returns real JSON booleans, but a cached or
    // proxied payload can stringify them ("true"/"1"). A bare `== true` would
    // then read every capability as false: the Encryption Enabled switch
    // renders OFF while encryption is actually on, `dbCipherAvail` disables
    // that switch (blocking a legitimate toggle), and Keyring Available shows
    // "No". Parse through the shared wire reader the other settings views use
    // so the backend's real capability state is what the user sees.
    final dbEncrypted = parseBoolFlag(_securityData['database_encryption_enabled']);
    final dbCipherAvail = parseBoolFlag(_securityData['database_encryption_available']);
    final keyringAvail = parseBoolFlag(_securityData['keyring_available']);
    final keyringService = _securityData['keyring_service_name'] ?? 'Cognithor';
    final keyringKey = _securityData['keyring_key_name'] ?? 'db_key';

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
                    Icon(Icons.timer, size: 20, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Text('Token Refresh Time', style: Theme.of(context).textTheme.titleMedium),
                  ],
                ),
                const SizedBox(height: 12),
                Form(
                  key: _expiryFormKey,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _tokenExpiryController,
                          decoration: const InputDecoration(
                              labelText: 'Expiry (minutes)',
                              helperText: '0.5–10 minutes',
                              border: OutlineInputBorder(),
                              isDense: true),
                          keyboardType:
                              const TextInputType.numberWithOptions(decimal: true),
                          autovalidateMode: AutovalidateMode.onUserInteraction,
                          validator: _validateTokenExpiry,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: FilledButton(
                          onPressed: _saving ? null : _saveTokenExpiry,
                          child: _saving
                              ? const SizedBox(
                                  width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Text('Save'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.refresh, size: 20, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Text('Force Token Refresh', style: Theme.of(context).textTheme.titleMedium),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _refreshing ? null : _forceRefreshToken,
                    icon: _refreshing
                        ? const SizedBox(
                            width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh, size: 18),
                    label: Text(_refreshing ? 'Refreshing...' : 'Refresh Token Now'),
                  ),
                ),
                if (_lastRefreshedTtl != null) ...[
                  const SizedBox(height: 8),
                  _statusRow('New token expires in',
                      '$_lastRefreshedTtl min',
                      valueColor: Colors.green),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.lock, size: 20, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Text('Payload Encryption', style: Theme.of(context).textTheme.titleMedium),
                  ],
                ),
                const SizedBox(height: 12),
                _statusRow(
                  'Status',
                  widget.apiClient.token != null ? 'Enabled' : 'Disabled (no token)',
                  // Colors.green (#4CAF50) on the card fill only reaches ~2.5:1
                  // (VUX31-03); the darker pair stays above 4.5:1 in both modes.
                  valueColor: widget.apiClient.token != null
                      ? (Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFFA5D6A7)
                          : const Color(0xFF1B5E20))
                      : Theme.of(context).colorScheme.error,
                ),
                const SizedBox(height: 4),
                _statusRow('Algorithm', 'AES-256-GCM'),
                const SizedBox(height: 4),
                _statusRow('Key Derivation', 'SHA-256(JWT)'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.storage, size: 20, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Text('Database Encryption', style: Theme.of(context).textTheme.titleMedium),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Encryption Enabled',
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                    Switch(
                      value: dbEncrypted,
                      onChanged: dbCipherAvail && !_togglingEncryption ? _toggleDbEncryption : null,
                    ),
                  ],
                ),
                if (_togglingEncryption)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: LinearProgressIndicator(),
                  ),
                const SizedBox(height: 4),
                // Same AA treatment as the payload row above (VUX31-03):
                // raw Colors.green/red only reach ~2.5–3.3:1 on this fill.
                _statusRow(
                  'Cipher Available',
                  dbCipherAvail ? 'Yes' : 'No',
                  valueColor: dbCipherAvail
                      ? (Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFFA5D6A7)
                          : const Color(0xFF1B5E20))
                      : Theme.of(context).colorScheme.error,
                ),
              ],
            ),
          ),
        ),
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
                    Text('Keyring Management', style: Theme.of(context).textTheme.titleMedium),
                  ],
                ),
                const SizedBox(height: 12),
                _statusRow('Keyring Available', keyringAvail ? 'Yes' : 'No',
                    valueColor: keyringAvail
                        ? (Theme.of(context).brightness == Brightness.dark
                            ? const Color(0xFFA5D6A7)
                            : const Color(0xFF1B5E20))
                        : Theme.of(context).colorScheme.error),
                const SizedBox(height: 4),
                _statusRow('Service Name', keyringService),
                const SizedBox(height: 4),
                _statusRow('Key Name', keyringKey),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.manage_accounts,
                        size: 20, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Text('Account',
                        style: Theme.of(context).textTheme.titleMedium),
                  ],
                ),
                const SizedBox(height: 12),
                _statusRow('Logged in as', _currentUser ?? 'Unknown'),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _showChangePasswordDialog,
                    icon: const Icon(Icons.password, size: 18),
                    label: const Text('Change Password'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.people,
                        size: 20, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Text('Users',
                        style: Theme.of(context).textTheme.titleMedium),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.person_add),
                      tooltip: 'Add user',
                      onPressed: _showCreateUserDialog,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_loadingUsers)
                  const LinearProgressIndicator()
                else if (_users.isEmpty)
                  const Text('No users found',
                      style: TextStyle(fontSize: 13, color: Colors.grey))
                else
                  ..._users.map((u) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.person_outline, size: 18),
                        title: Text(u['username']?.toString() ?? '-',
                            style: const TextStyle(fontSize: 13)),
                        subtitle: u['created_at'] != null
                            ? Text(u['created_at'].toString(),
                                style: const TextStyle(fontSize: 11))
                            : null,
                      )),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _statusRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
                fontSize: 13, color: valueColor, fontWeight: valueColor != null ? FontWeight.w600 : null),
          ),
        ],
      ),
    );
  }
}
