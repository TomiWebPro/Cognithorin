import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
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
  // `_isDialogOpen` guards opening the confirmation, not the Confirm button
  // *inside* it. That button's `onPressed` is evaluated at build time: a second
  // tap delivered before the pop/rebuild reaches the still-mounted button runs
  // `Navigator.pop(ctx)` again (the second pop can target the route below this
  // dialog — e.g. a Settings screen pushed from here — yanking the user out of
  // it) and fires `widget.onDisconnect()` twice: duplicate fire-and-forget
  // credential deletions and connection notifications for one destructive
  // action. Hold a dedicated synchronous flag on the confirm action so a
  // same-frame second tap is a no-op, matching the re-entry guard the dashboard
  // applies to the same dialog (the confirm action is the only one here that
  // can fire a destructive callback twice).
  // Reset it in `finally` below so a later Disconnect tap after a Cancel (or a
  // connection change that popped the dialog) still works. Uses only the
  // AlertDialog already built here — no new widget.
  bool _isDisconnectConfirmed = false;
  // The Cancel button's `onPressed` is evaluated at build time too. It does not
  // fire a destructive callback, so it was left unguarded while Confirm got the
  // flag above — but the pop itself is still destructive to *navigation*: a
  // same-frame second tap delivered before the first pop settles reaches the
  // still-mounted button and calls `Navigator.pop(ctx)` again. This dialog is
  // pushed through the shared Navigator, so that second pop can remove the
  // route below it — the home itself, or another route pushed from here — and
  // leave the app on a blank screen with no way back. That is the same dead-end
  // the dashboard guards its Cancel button against with
  // `_isDisconnectCancelling`. Hold a dedicated synchronous flag on Cancel so a
  // second tap is a no-op; it is cleared in `finally` once the dialog route has
  // closed, so a later Disconnect tap after a Cancel still works. Plain field,
  // no new widget.
  bool _isDisconnectCancelling = false;

  Future<void> _confirmDisconnect(BuildContext context) async {
    if (_isDialogOpen) return;
    _isDialogOpen = true;
    try {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Disconnect')),
          content:
              Text(tr('Are you sure you want to disconnect from the backend?')),
          actions: [
            TextButton(
              onPressed: () {
                // Ignore a same-frame second tap on Cancel (see
                // [_isDisconnectCancelling]): the first pop is still settling,
                // so a second one targets the route below this dialog and
                // leaves the app on a blank screen. The flag is cleared in
                // `finally` once the dialog route has closed.
                if (_isDisconnectCancelling) return;
                _isDisconnectCancelling = true;
                Navigator.pop(ctx);
              },
              child: Text(tr('Cancel')),
            ),
            FilledButton(
              onPressed: () {
                // Ignore a same-frame second tap on Confirm (see
                // [_isDisconnectConfirmed]). The first pop is still settling,
                // so a second one can pop the route below this dialog and run
                // the destructive disconnect callback twice. The flag is
                // cleared in `finally` once the dialog route has closed.
                if (_isDisconnectConfirmed) return;
                _isDisconnectConfirmed = true;
                Navigator.pop(ctx);
                widget.onDisconnect();
              },
              child: Text(tr('Disconnect')),
            ),
          ],
        ),
      );
    } finally {
      // Clear on every outcome — Cancel, confirm, or a connection change that
      // disposed this screen and popped the dialog route — so the button stays
      // usable and a later tap is never silently dropped. Unconditional on
      // purpose: safe on a disposed State.
      _isDialogOpen = false;
      _isDisconnectConfirmed = false;
      _isDisconnectCancelling = false;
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
              tr('Connected'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Spacer(),
            IconButton(
              icon: const Icon(Icons.settings, size: 20),
              tooltip: tr('Settings'),
              onPressed: _openSettings,
            ),
            IconButton(
              icon: const Icon(Icons.link_off, size: 20),
              tooltip: tr('Disconnect'),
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
          _infoRow(tr('Name'), info.message),
          _infoRow(tr('Version'), info.version),
          _infoRow(tr('Status'), info.status),
          _infoRow(tr('Server Time'), info.timestamp),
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
