import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'state_view.dart';

/// A themed, accessible placeholder for lists and detail views that have no
/// content to show.
///
/// All colours and text styles come from the ambient [Theme], so an
/// [EmptyState] reads correctly in both light and dark schemes. The whole
/// state is exposed as a single semantic label so screen readers announce a
/// coherent message instead of a set of disconnected texts and icons.
class EmptyState extends StatelessWidget {
  final String title;
  final String? message;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  const EmptyState({
    super.key,
    required this.title,
    this.message,
    this.icon = Icons.inbox_outlined,
    this.actionLabel,
    this.onAction,
  }) : assert(actionLabel == null || onAction != null);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final msg = message;
    final label = msg == null ? title : '$title. $msg';

    // The icon and texts are visual-only copies of [label]: the whole state is
    // announced once through that label. Excluding them from the semantics
    // tree avoids the duplicate "title, message" read-out that would otherwise
    // follow the container label. The action stays outside the labelled node
    // so it remains a real, individually actionable button to assistive tech.
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          container: true,
          // Empty states typically appear in place of a loading/results
          // view. Like ErrorWithRetry and LoadingIndicator, announce the
          // state when it arrives so assistive tech is not left silent
          // after the spinner disappears. The visuals stay excluded below
          // so the label is spoken exactly once.
          liveRegion: true,
          label: label,
          child: ExcludeSemantics(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 56, color: colors.outline),
                const SizedBox(height: AppSpacing.md),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  // Keep a long title inside the viewport at narrow widths /
                  // large OS text scaling instead of letting an unbreakable
                  // token paint off-screen. The full title is still the single
                  // spoken label above, and multi-line titles still wrap.
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onSurface,
                  ),
                ),
                if (msg != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    msg,
                    textAlign: TextAlign.center,
                    // Same guard for a long message: the combined "title. msg"
                    // remains the one live-region label, so ellipsising the
                    // visual copy hides nothing from assistive technology.
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (onAction != null && actionLabel != null) ...[
          const SizedBox(height: AppSpacing.actionGap),
          FilledButton(
            onPressed: onAction,
            // Keep the action at a 48dp minimum tap target.
            style: FilledButton.styleFrom(
              minimumSize: AppTheme.buttonMinimumSize,
            ),
            child: Text(actionLabel!),
          ),
        ],
      ],
    );

    // Share the viewport-safe scaffold with ErrorWithRetry: a short state stays
    // centred, while a tall one (large OS text scale / short device) grows and
    // scrolls so the message and recovery action are never clipped off-screen.
    return StateView(child: content);
  }
}
