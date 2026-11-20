import 'package:flutter/material.dart';
import '../services/backend_service.dart';
import '../services/api_service/api_client.dart';
import '../settings/settings_screen.dart';

class HomeContent extends StatefulWidget {
  final BackendConnectionService backendService;
  final VoidCallback onDisconnect;
  final ApiClient apiClient;

  const HomeContent({
    super.key,
    required this.backendService,
    required this.onDisconnect,
    required this.apiClient,
  });

  @override
  State<HomeContent> createState() => _HomeContentState();
}

class _HomeContentState extends State<HomeContent> {
  // The Settings button and the Disconnect confirmation push modal routes from
  // callbacks that are evaluated at build time. Without a synchronous guard a
  // second tap delivered before the next frame rebuilds the button reaches the
  // handler while the first route is still opening, stacking two identical
  // routes: popping one reveals the other, which the user must unwind tap by
  // tap (and, for Disconnect, two confirmations for one destructive action).
  // Every other navigation entry point in the app carries this same guard —
  // mirror it here so this onboarding home cannot loop on a double tap. Plain
  // fields (not setState-driven busy flags) so they catch same-frame taps; a
  // connection change can dispose this screen while a route is up, so clearing
  // them in `finally` needs no `mounted` check.
  bool _isNavigating = false;
  bool _isDialogOpen = false;

  Future<void> _confirmDisconnect(BuildContext context) async {
    if (_isDialogOpen) return;
    _isDialogOpen = true;
    try {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Disconnect'),
          content:
              const Text('Are you sure you want to disconnect from the backend?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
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
    } finally {
      // Clear on every outcome — Cancel, confirm, or a connection change that
      // disposed this screen and popped the dialog route — so the button stays
      // usable and a later tap is never silently dropped.
      _isDialogOpen = false;
    }
  }

  Future<void> _openSettings() async {
    if (_isNavigating) return;
    _isNavigating = true;
    try {
      await Navigator.push(
        context,
        MaterialPageRoute(
          // Forward the real disconnect callback. A no-op here leaves the
          // Connection tab's Disconnect button enabled but with no effect — a
          // dead-end unique to this onboarding Settings entry point. The
          // callback clears the session and notifies the backend service,
          // which pops this route back to the connect screen just like every
          // other Settings entry point does.
          builder: (_) => SettingsScreen(
            apiClient: widget.apiClient,
            backendService: widget.backendService,
            onDisconnect: widget.onDisconnect,
          ),
        ),
      );
    } finally {
      // Clear on every outcome — a normal pop, or a disconnect that disposed
      // this screen while the route was up — so navigation is never left
      // permanently disabled.
      _isNavigating = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.backendService.backendInfo;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(
              Icons.cloud_done,
              size: 24,
              color: Colors.green.shade600,
            ),
            const SizedBox(width: 8),
            Text(
              'Connected',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Spacer(),
            IconButton(
              icon: const Icon(Icons.settings, size: 20),
              tooltip: 'Settings',
              onPressed: _openSettings,
            ),
            IconButton(
              icon: const Icon(Icons.link_off, size: 20),
              tooltip: 'Disconnect',
              onPressed: () => _confirmDisconnect(context),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          widget.backendService.currentUrl ?? '',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
              ),
        ),
        const Divider(height: 24),
        if (info != null) ...[
          _infoRow('Name', info.message),
          _infoRow('Version', info.version),
          _infoRow('Status', info.status),
          _infoRow('Server Time', info.timestamp),
        ],
      ],
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
