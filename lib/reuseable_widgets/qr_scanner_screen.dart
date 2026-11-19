import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../theme/theme.dart';
import 'camera_error_message.dart';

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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan QR Code'),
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
                    ? 'Torch unavailable'
                    : isOn
                    ? 'Turn torch off'
                    : 'Turn torch on',
                // main.dart does not wire AppTheme's iconButtonTheme, so an M3
                // IconButton falls back to a 40dp minimum target. Guarantee the
                // 48dp target locally, like this dept's other icon actions.
                style: IconButton.styleFrom(
                  minimumSize: const Size(
                    AppSpacing.tapTarget,
                    AppSpacing.tapTarget,
                  ),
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
                  tooltip: 'Switch camera',
                  // Guarantee the 48dp target locally (main.dart does not wire
                  // AppTheme's 48dp iconButtonTheme; M3 defaults to 40dp).
                  style: IconButton.styleFrom(
                    minimumSize: const Size(
                      AppSpacing.tapTarget,
                      AppSpacing.tapTarget,
                    ),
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
        errorBuilder: (context, error, child) {
          final theme = Theme.of(context);
          // A raw `MobileScannerException(permissionDenied, …)` string is
          // meaningless to a user and gives no recovery guidance. Map the
          // error code to a short, actionable message and use it as the one
          // coherent visible text and live-region label (mapped once so the
          // announcement and the on-screen copy can never drift apart).
          final message = friendlyCameraError(error);
          // A long scanner error at a large OS text scale (or on a short
          // device) can be taller than the viewport. A bare `Center` would let
          // this column overflow and clip, pushing the "Go Back" action off
          // screen with no way to reach it — the same text-scaling-overflow
          // class already handled for EmptyState/ErrorWithRetry. Fill at least
          // the viewport so a short error stays centred while a tall one grows
          // and scrolls. The labelled live region and the action are unchanged.
          return LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight:
                      constraints.hasBoundedHeight ? constraints.maxHeight : 0,
                ),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // One labelled live region announces the friendly,
                        // actionable error exactly once. The icon and message
                        // are visual-only copies, so exclude them from the
                        // semantics tree to avoid the duplicate "Camera error"
                        // read-out. Mirrors EmptyState.
                        Semantics(
                          container: true,
                          liveRegion: true,
                          label: 'Camera error: $message',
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
                                  'Camera error: $message',
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        // Keep the action outside the live region so it stays
                        // a real, individually actionable control.
                        const SizedBox(height: AppSpacing.md),
                        FilledButton(
                          onPressed: () => Navigator.of(context).pop(),
                          // Match the AppSpacing.tapTarget minimum of the other
                          // themed error states' primary actions (M3: 40dp).
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(64, AppSpacing.tapTarget),
                          ),
                          child: const Text('Go Back'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
