import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';
import 'state_view.dart';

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
    final content = Column(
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
                const SizedBox(height: AppSpacing.md),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  // A backend error can be a single long token (a URL, a host
                  // or a stack fragment). Without an ellipsis that token paints
                  // past the viewport at large OS text scaling; the full string
                  // remains the labelled live region above, so sighted users
                  // see a bounded line and screen readers still hear it all.
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (onRetry != null) ...[
          const SizedBox(height: AppSpacing.actionGap),
          FilledButton.icon(
            icon: const Icon(Icons.refresh),
            label: Text(tr(retryLabel)),
            onPressed: onRetry,
            // Material 3 buttons default to 40dp; keep a 48dp minimum
            // tap target so the primary recovery action is reachable.
            style: FilledButton.styleFrom(
              minimumSize: AppTheme.buttonMinimumSize,
            ),
          ),
        ],
      ],
    );

    // Share the viewport-safe scaffold with EmptyState: short errors stay
    // centred, while a long message (or large OS text scale / short device)
    // grows and scrolls so the retry action is never clipped off-screen.
    return StateView(child: content);
  }
}
