import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../services/api_service/api_client.dart';
import '../../services/api_service/settings_service.dart';
import '../../services/backend_service.dart';
import '../../onboarding_screens/connect_screen.dart';

class ConnectionTab extends StatefulWidget {
  final ApiClient apiClient;
  final BackendConnectionService backendService;
  final SettingsService settingsService;
  final VoidCallback onDisconnect;

  const ConnectionTab({
    super.key,
    required this.apiClient,
    required this.backendService,
    required this.settingsService,
    required this.onDisconnect,
  });

  @override
  State<ConnectionTab> createState() => _ConnectionTabState();
}

class _ConnectionTabState extends State<ConnectionTab> {
  Map<String, dynamic>? _passkeyData;
  String? _passkeyString;
  Uint8List? _passkeyQr;
  bool _loadingPasskey = false;

  // The backend's health router (GET /health/secured) is a live, authenticated
  // probe. The root info above is cached at connect time; this confirms the
  // service is currently healthy and that the stored JWT is still accepted.
  Map<String, dynamic>? _healthData;
  bool _checkingHealth = false;

  Map<String, String> _settings = {};
  bool _loadingSettings = false;
  bool _savingSettings = false;
  late final TextEditingController _appNameCtrl;

  @override
  void initState() {
    super.initState();
    _appNameCtrl = TextEditingController();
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
    widget.backendService.stopMonitoring();
    _appNameCtrl.dispose();
    super.dispose();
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
          final raw = utf8.decode(base64.decode(passkeyStr));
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
        _appNameCtrl.text = settings['app_name'] ?? '';
        _loadingSettings = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingSettings = false);
    }
  }

  Future<void> _saveAppName() async {
    final name = _appNameCtrl.text.trim();
    if (name.isEmpty) {
      _showMessage('App name cannot be empty', isError: true);
      return;
    }
    if (!mounted) return;
    setState(() => _savingSettings = true);
    try {
      // Only send the one editable key. Sending the redacted secrets or the
      // read-only keys back would either be ignored or rejected by the
      // backend (e.g. secret_key is explicitly forbidden on PUT /settings).
      final updated =
          await widget.settingsService.updateSettings({'app_name': name});
      if (!mounted) return;
      setState(() {
        _settings = updated;
        _appNameCtrl.text = updated['app_name'] ?? name;
        _savingSettings = false;
      });
      _showMessage('App name saved');
    } catch (e) {
      if (!mounted) return;
      setState(() => _savingSettings = false);
      _showMessage('Failed to save app name: $e', isError: true);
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
          appBar: AppBar(title: const Text('Reconnect')),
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
                    widget.apiClient.setToken(token);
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
      SnackBar(content: Text('$label copied to clipboard'), backgroundColor: Colors.green.shade600),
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
        _checkingHealth = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _checkingHealth = false);
      _showMessage('Health check failed: $e', isError: true);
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
                      connected ? 'Connected' : 'Disconnected',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
                if (info != null) ...[
                  const SizedBox(height: 12),
                  _infoRow('Backend URL', url ?? '-'),
                  _infoRow('Name', info.message),
                  _infoRow('Version', info.version),
                  _infoRow('Status', info.status),
                  _infoRow('Server Time', info.timestamp),
                ] else if (url != null) ...[
                  const SizedBox(height: 12),
                  _infoRow('Stored URL', url),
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
                          child: Text(service.error!,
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
                        label: const Text('Reconnect'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          showDialog(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Disconnect'),
                              content: const Text('Clear backend connection?'),
                              actions: [
                                TextButton(
                                    onPressed: () => Navigator.pop(ctx),
                                    child: const Text('Cancel')),
                                FilledButton(
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    widget.onDisconnect();
                                  },
                                  child: const Text('Disconnect'),
                                ),
                              ],
                            ),
                          );
                        },
                        icon: const Icon(Icons.link_off, size: 18),
                        label: const Text('Disconnect'),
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
                      label: const Text('Check Health'),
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
                          _infoRow('Status', _healthData!['status']?.toString() ?? '-'),
                          _infoRow('Authenticated',
                              _healthData!['authenticated'] == true ? 'Yes' : 'No'),
                          _infoRow('Version', _healthData!['version']?.toString() ?? '-'),
                          _infoRow('Server Time', _healthData!['timestamp']?.toString() ?? '-'),
                        ],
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
                      Text('Connection Info', style: Theme.of(context).textTheme.titleMedium),
                    ],
                  ),
                  if (_loadingPasskey)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: LinearProgressIndicator(),
                    )
                  else if (_passkeyData != null) ...[
                    const SizedBox(height: 12),
                    _infoRow('Host', '${_passkeyData!['host'] ?? '-'}:${_passkeyData!['port'] ?? '-'}'),
                    _infoRow('Username', _passkeyData!['username']?.toString() ?? '-'),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Password', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                        TextButton.icon(
                          onPressed: () => _copyToClipboard(_passkeyData!['password']?.toString() ?? '', 'Password'),
                          icon: const Icon(Icons.copy, size: 14),
                          label: const Text('Copy', style: TextStyle(fontSize: 12)),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 16),
                    if (_passkeyString != null) ...[
                      const Text('Passkey', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                      const SizedBox(height: 4),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: SelectableText(
                          _passkeyString!,
                          style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () => _copyToClipboard(_passkeyString!, 'Passkey'),
                          icon: const Icon(Icons.copy, size: 14),
                          label: const Text('Copy Passkey', style: TextStyle(fontSize: 12)),
                        ),
                      ),
                    ],
                    if (_passkeyQr != null) ...[
                      const Divider(height: 16),
                      const Text('Passkey QR Code',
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
                      const Center(
                        child: Text(
                          'Scan with another device to connect',
                          style: TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                      ),
                    ],
                  ] else
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text('Could not load passkey', style: TextStyle(fontSize: 13, color: Colors.grey)),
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
                      Text('Backend Settings',
                          style: Theme.of(context).textTheme.titleMedium),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_loadingSettings && _settings.isEmpty)
                    const LinearProgressIndicator()
                  else ...[
                    TextField(
                      controller: _appNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'App Name',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.icon(
                        onPressed: _savingSettings ? null : _saveAppName,
                        icon: _savingSettings
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.save, size: 16),
                        label: const Text('Save'),
                      ),
                    ),
                    if (_settings.isNotEmpty) ...[
                      const Divider(height: 16),
                      for (final entry in (_settings.entries.toList()
                        ..sort((a, b) => a.key.compareTo(b.key))))
                        if (entry.key != 'app_name')
                          _infoRow(
                            _labelFor(entry.key),
                            entry.key.endsWith('_key') ||
                                    entry.key == 'frontend_password'
                                ? '••••••••'
                                : entry.value,
                          ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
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
}
