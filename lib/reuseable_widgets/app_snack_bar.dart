import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';

/// The semantic meaning of a piece of transient feedback.
///
/// This drives both the themed colours and the leading icon so the state is
/// never communicated by colour alone.
enum AppFeedback { success, error, info }

/// A single, themed entry point for transient feedback (SnackBars).
///
/// Screens across the app currently hand-roll their success/error SnackBars
/// with hardcoded colours such as `Colors.green.shade600` or bare `Colors.red`.
/// Those literals ignore the ambient [Theme], so they look wrong in dark mode
/// and several fail WCAG contrast. [AppSnackBar.show] instead maps every
/// feedback kind onto matching `ColorScheme` container/foreground pairs, which
/// are guaranteed to contrast in both light and dark schemes, and prefixes the
/// message with an icon so the meaning is not colour-only. The feedback kind is
/// also included in the semantic label, so assistive technology — which cannot
/// see the icon — still announces whether the action succeeded or failed.
class AppSnackBar {
  const AppSnackBar._();

  /// Shows a floating SnackBar styled from the ambient [Theme].
  ///
  /// Any currently visible SnackBar is replaced so feedback never stacks.
  /// Pass [actionLabel] together with [onAction] to add a themed action whose
  /// text uses the same contrasting foreground as the message.
  static void show(
    BuildContext context, {
    required String message,
    AppFeedback kind = AppFeedback.info,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = const Duration(seconds: 4),
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final IconData icon;
    final Color background;
    final Color foreground;
    switch (kind) {
      case AppFeedback.success:
        icon = Icons.check_circle_outline;
        // `primaryContainer` is this app's *warning* role (see
        // `AppStatusColors.warningContainer`). Use the semantic success pair so
        // a success toast matches a success StatusChip/StatusBanner for the
        // same event instead of looking like a warning.
        background = colors.successContainer;
        foreground = colors.onSuccessContainer;
      case AppFeedback.error:
        icon = Icons.error_outline;
        background = colors.errorContainer;
        foreground = colors.onErrorContainer;
      case AppFeedback.info:
        icon = Icons.info_outline;
        background = colors.inverseSurface;
        foreground = colors.onInverseSurface;
    }

    final hasAction = actionLabel != null && onAction != null;

    final kindLabel = switch (kind) {
      AppFeedback.success => tr('Success'),
      AppFeedback.error => tr('Error'),
      AppFeedback.info => tr('Info'),
    };

    final snackBar = SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: background,
      duration: duration,
      // The leading icon is visual-only. Announce the feedback kind explicitly
      // so screen readers can distinguish success from failure, and exclude the
      // duplicated visual text to avoid a double announcement.
      content: Semantics(
        container: true,
        label: '$kindLabel: $message',
        child: ExcludeSemantics(
          child: Row(
            children: [
              Icon(icon, size: 20, color: foreground),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  message,
                  style: theme.textTheme.bodyMedium?.copyWith(color: foreground),
                ),
              ),
            ],
          ),
        ),
      ),
      action: hasAction
          ? SnackBarAction(
              label: actionLabel,
              textColor: foreground,
              onPressed: onAction,
            )
          : null,
    );

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(snackBar);
  }
}
