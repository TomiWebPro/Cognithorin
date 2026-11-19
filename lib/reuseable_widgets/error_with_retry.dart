import 'package:flutter/material.dart';

class ErrorWithRetry extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;
  final IconData icon;
  final String retryLabel;

  const ErrorWithRetry({
    super.key,
    required this.message,
    this.onRetry,
    this.icon = Icons.error_outline,
    this.retryLabel = 'Retry',
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    // Announce the error once, as an explicitly labelled live region. The icon
    // and message are visual-only copies of that label, so exclude them from
    // the semantics tree to avoid a duplicate read-out. The retry button stays
    // outside the labelled node so it remains an individually actionable
    // control (and is not swallowed by the live region's announcement).
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              container: true,
              liveRegion: true,
              label: message,
              child: ExcludeSemantics(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, color: colors.error, size: 48),
                    const SizedBox(height: 16),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colors.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 20),
              FilledButton.icon(
                icon: const Icon(Icons.refresh),
                label: Text(retryLabel),
                onPressed: onRetry,
                // Material 3 buttons default to 40dp; keep a 48dp minimum
                // tap target so the primary recovery action is reachable.
                style: FilledButton.styleFrom(
                  minimumSize: const Size(64, 48),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
