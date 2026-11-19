import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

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
    if (_done) return;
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
          IconButton(
            icon: const Icon(Icons.flash_on),
            // Tooltip doubles as the Semantics label for this icon-only action.
            tooltip: 'Toggle torch',
            onPressed: () => _controller.toggleTorch(),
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
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // One labelled live region announces the error (including the
                  // concrete detail) exactly once. The icon and message are
                  // visual-only copies, so exclude them from the semantics tree
                  // to avoid the duplicate "Camera error" read-out. This mirrors
                  // the EmptyState/ErrorWithRetry pattern.
                  Semantics(
                    container: true,
                    liveRegion: true,
                    label: 'Camera error: $error',
                    child: ExcludeSemantics(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.error_outline,
                            size: 48,
                            color: theme.colorScheme.error,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Camera error: $error',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // Keep the action outside the live region so it remains a
                  // real, individually actionable control to assistive tech.
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    // Match the 48dp minimum of the other themed error
                    // states' primary actions (M3 defaults to 40dp).
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(64, 48),
                    ),
                    child: const Text('Go Back'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
