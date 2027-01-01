import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';
import 'dialog_scroll_view.dart';

/// A themed, accessible confirmation dialog for destructive or otherwise
/// irreversible actions (delete, disconnect, uninstall, reset, …).
///
/// Screens currently hand-roll these with a plain `AlertDialog`, which means:
///
///  * the destructive `FilledButton` is recoloured with
///    `backgroundColor: colorScheme.error` but keeps the M3 default
///    `onPrimary` foreground — that pairing is not guaranteed to contrast and
///    ignores the dark scheme;
///  * both actions use the M3 default 40dp height, below the 48dp minimum tap
///    target used everywhere else in the design system;
///  * a decorative icon (where present) leaks into the semantics tree and the
///    dialog has no explicit accessible name or non-colour danger cue;
///  * there is no consistent, typed result — callers pop a bare `Navigator`
///    value and cannot tell "confirmed" from "dismissed".
///
/// [ConfirmDialog] fixes all of that in one place. [show] returns a `bool` that
/// is `true` only when the user explicitly confirms, so a barrier dismissal or
/// Cancel can never be mistaken for consent.
class ConfirmDialog extends StatelessWidget {
  const ConfirmDialog({
    super.key,
    required this.title,
    required this.message,
    this.confirmLabel = 'Confirm',
    this.cancelLabel = 'Cancel',
    this.destructive = false,
    this.icon,
    this.onConfirm,
    this.onCancel,
  });

  /// A short title such as 'Delete Provider'. Also names the dialog for
  /// assistive technology.
  final String title;

  /// The explanation of what confirming will do, e.g.
  /// 'Are you sure you want to delete "Provider A"?'.
  final String message;

  /// Label of the confirming action, e.g. 'Delete' or 'Disconnect'.
  final String confirmLabel;

  /// Label of the cancelling action.
  final String cancelLabel;

  /// When true, the confirm action uses a guaranteed-contrast error button and
  /// the accessible name gains a spoken "Warning" cue (state is never carried
  /// by colour alone).
  final bool destructive;

  /// Optional decorative leading icon. It is excluded from the semantics tree
  /// so it cannot be announced as a stray graphic. When [destructive] is true
  /// and no icon is supplied, a themed warning icon is shown.
  ///
  /// The glyph is tinted with the theme's error role **only** for a destructive
  /// dialog. On a benign confirmation a caller-supplied icon (e.g. an info or
  /// app glyph) keeps a neutral `onSurfaceVariant` tint so it never falsely
  /// signals danger — state is carried by [destructive]'s spoken "Warning" cue,
  /// not by an always-red icon.
  final IconData? icon;

  /// Called on confirm. Defaults to popping the dialog with `true`.
  final VoidCallback? onConfirm;

  /// Called on cancel. Defaults to popping the dialog with `false`.
  final VoidCallback? onCancel;

  /// Shows the dialog and returns `true` only when the user confirmed.
  ///
  /// ```dart
  /// if (!await ConfirmDialog.show(
  ///   context,
  ///   title: 'Delete Note',
  ///   message: 'Delete this note permanently?',
  ///   confirmLabel: 'Delete',
  ///   destructive: true,
  /// )) return;
  /// // perform the deletion
  /// ```
  static Future<bool> show(
    BuildContext context, {
    required String title,
    required String message,
    String confirmLabel = 'Confirm',
    String cancelLabel = 'Cancel',
    bool destructive = false,
    IconData? icon,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmDialog(
        title: title,
        message: message,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
        destructive: destructive,
        icon: icon,
      ),
    );
    return confirmed ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final leadingIcon =
        icon ?? (destructive ? Icons.warning_amber_rounded : null);
    // A destructive dialog's glyph is the error-toned warning mark; a benign
    // dialog's optional custom glyph is a neutral, theme-derived decoration.
    // Tinting every icon `error` (the old behaviour) made a non-destructive
    // confirmation look like a failure/warning in both themes.
    final iconColor = destructive ? colors.error : colors.onSurfaceVariant;
    // A non-colour cue for screen readers: destructive dialogs are named
    // "Warning: …" so their consequence is never conveyed by button colour.
    final announcement = destructive ? tr('Warning: {0}', [title]) : title;

    return AlertDialog(
      // Name the dialog through AlertDialog.semanticLabel so the phrase lands
      // on the framework's Semantics(namesRoute: true) node and becomes the
      // dialog's accessible route name ("Warning: …" / the plain title).
      // Labelling a nested Semantics(container: true) instead strands the
      // phrase on a separate, non-route boundary node: AlertDialog always
      // supplies its own route name (the generic localized "Alert" label on
      // Android), so the meaningful title was never what named the dialog.
      // The visual title/icon stay ExcludeSemantics so the single name is not
      // read out twice.
      semanticLabel: announcement,
      title: Semantics(
        container: true,
        child: ExcludeSemantics(
          child: Row(
            children: [
              if (leadingIcon != null) ...[
                Icon(leadingIcon, size: 24, color: iconColor),
                const SizedBox(width: AppSpacing.xs),
              ],
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      // A long confirm message (e.g. a name interpolated into "Delete …?")
      // wraps tall and can clip on a short screen at large OS text scaling,
      // pushing the destructive action out of view. Cap and scroll it with the
      // shared dialog body so the message and both 48dp actions stay reachable.
      content: DialogScrollView(
        child: Text(
          message,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: onCancel ?? () => Navigator.of(context).pop(false),
          // M3 buttons default to 40dp; keep a 48dp minimum tap target.
          style: TextButton.styleFrom(
            minimumSize: AppTheme.buttonMinimumSize,
          ),
          child: Text(tr(cancelLabel)),
        ),
        FilledButton(
          onPressed: onConfirm ?? () => Navigator.of(context).pop(true),
          style: _confirmStyle(colors),
          child: Text(tr(confirmLabel)),
        ),
      ],
    );
  }

  ButtonStyle _confirmStyle(ColorScheme colors) {
    // M3 buttons default to 40dp; keep a 48dp minimum tap target in both cases.
    if (!destructive) {
      return FilledButton.styleFrom(
        minimumSize: AppTheme.buttonMinimumSize,
      );
    }

    // `error` + `onError` is a guaranteed-contrast pairing in both themes,
    // unlike the hand-rolled `error` background with a default `onPrimary`
    // foreground.
    return FilledButton.styleFrom(
      minimumSize: AppTheme.buttonMinimumSize,
      backgroundColor: colors.error,
      foregroundColor: colors.onError,
    );
  }
}
