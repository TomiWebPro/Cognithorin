import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';
import 'camera_error_message.dart';
import 'state_view.dart';

class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  final _controller = MobileScannerController();
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    // The scanner's callback can still deliver a barcode while the route is
    // being torn down (the stream subscription is cancelled asynchronously in
    // MobileScanner.dispose). Without the mounted check, popping through a
    // deactivated context and stopping an already-disposed controller would
    // assert or pop the wrong route.
    if (!mounted || _done) return;
    final code = capture.barcodes.firstOrNull?.rawValue;
    if (code != null && code.isNotEmpty) {
      _done = true;
      _controller.stop();
      Navigator.of(context).pop(code);
    }
  }

  /// The viewport-safe, labelled camera-error state with a real back action.
  ///
  /// Shared by the plugin's [MobileScannerException] errorBuilder and the
  /// unsupported-platform branch below so both keep the one labelled live
  /// region, the themed icon and the 48dp `Go Back` action (the signed-off
  /// wording/layout/semantics, unchanged).
  Widget _buildCameraError(BuildContext context, String message) {
    final theme = Theme.of(context);
    return StateView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // One labelled live region announces the friendly, actionable error
          // exactly once. The icon and message are visual-only copies, so
          // exclude them to avoid the duplicate "Camera error" read-out.
          Semantics(
            container: true,
            liveRegion: true,
            label: tr('Camera error: {0}', [message]),
            child: ExcludeSemantics(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.error_outline,
                    size: 48,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    tr('Camera error: {0}', [message]),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Keep the action outside the live region so it stays a real,
          // individually actionable control.
          const SizedBox(height: AppSpacing.md),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            // Match the AppSpacing.tapTarget minimum (M3: 40dp).
            style: FilledButton.styleFrom(
              minimumSize: AppTheme.buttonMinimumSize,
            ),
            child: Text(tr('Go Back')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // `mobile_scanner` 6.x registers plugin implementations only for Android,
    // iOS, macOS and web. On Windows/Linux no implementation exists, so
    // MobileScannerController.start() throws a MissingPluginException that the
    // plugin never surfaces through its errorBuilder (which carries only a
    // MobileScannerException) — leaving a blank "Scan QR Code" page with a
    // stray async exception and no way forward except an unlabelled Back.
    // Detect that up front and show the same labelled, viewport-safe error
    // state with a working, 48dp `Go Back` action instead.
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux)) {
      return Scaffold(
        appBar: AppBar(title: Text(tr('Scan QR Code'))),
        body: _buildCameraError(context, cameraUnavailableMessage),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Scan QR Code')),
        actions: [
          // The torch control must mirror the controller's real state: a
          // static "flash on" glyph with a generic "Toggle torch" label gave
          // no indication of whether the light was actually on, and kept a
          // live affordance on devices with no torch. Both the icon and the
          // action label now follow `TorchState`, so assistive tech hears the
          // current state and what pressing the button will do, and the
          // button is disabled when a torch is unavailable.
          ValueListenableBuilder<MobileScannerState>(
            valueListenable: _controller,
            builder: (context, state, child) {
              final isOn = state.torchState == TorchState.on;
              final unavailable = state.torchState == TorchState.unavailable;
              // Tooltip doubles as the Semantics label for this icon-only
              // action, so the label names the *next* action, not a generic
              // "toggle" with no state.
              return IconButton(
                icon: Icon(isOn ? Icons.flash_on : Icons.flash_off),
                tooltip: unavailable
                    ? tr('Torch unavailable')
                    : isOn
                    ? tr('Turn torch off')
                    : tr('Turn torch on'),
                // main.dart does not wire AppTheme's iconButtonTheme, so an M3
                // IconButton falls back to a 40dp minimum target. Guarantee the
                // 48dp target locally, like this dept's other icon actions.
                style: IconButton.styleFrom(
                  minimumSize: AppTheme.iconButtonMinimumSize,
                ),
                onPressed: unavailable ? null : () => _controller.toggleTorch(),
              );
            },
          ),
          ValueListenableBuilder<MobileScannerState>(
            valueListenable: _controller,
            builder: (context, state, child) {
              final hasMultipleCameras = (state.availableCameras ?? 0) > 1;
              if (hasMultipleCameras) {
                return IconButton(
                  icon: const Icon(Icons.flip_camera_ios),
                  // Tooltip doubles as the Semantics label for this icon-only action.
                  tooltip: tr('Switch camera'),
                  // Guarantee the 48dp target locally (main.dart does not wire
                  // AppTheme's 48dp iconButtonTheme; M3 defaults to 40dp).
                  style: IconButton.styleFrom(
                    minimumSize: AppTheme.iconButtonMinimumSize,
                  ),
                  onPressed: () => _controller.switchCamera(),
                );
              }
              return const SizedBox.shrink();
            },
          ),
        ],
      ),
      body: MobileScanner(
        controller: _controller,
        onDetect: _onDetect,
        // A raw `MobileScannerException(permissionDenied, …)` string is
        // meaningless to a user and gives no recovery guidance. Map the code
        // to one friendly, actionable message and feed it to the shared,
        // viewport-safe error state so the visible copy and the live-region
        // announcement can never drift apart (and a tall error still scrolls
        // with its 48dp `Go Back` action reachable).
        errorBuilder: (context, error, child) =>
            _buildCameraError(context, friendlyCameraError(error)),
      ),
    );
  }
}
