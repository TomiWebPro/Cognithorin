import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'dialog_scroll_view.dart';
import 'status_indicator.dart';

/// A themed, accessible dialog that presents the outcome of a one-shot action
/// (a provider/model test, a save, a connection check, …).
///
/// Screens currently hand-roll these result dialogs by putting a bare,
/// colour-coded `Icon` in the `title` slot. That leaves the dialog with no
/// textual name for assistive technology, communicates success/failure by
/// colour alone, and hardcodes colours (`Colors.green`/`Colors.red`) that ignore
/// dark mode and fail contrast.
///
/// [ResultDialog] fixes all of that in one place:
///
///  * a real [title] string names the dialog and is announced once, prefixed
///    with the semantic [tone] so the result is never colour-only;
///  * the status icon is themed from the ambient [ColorScheme] (guaranteed
///    contrast in both schemes) and excluded from the semantics tree;
///  * the dialog action is a themed button with a 48dp minimum tap target.
///
/// The visual status is copied from a single `Semantics` label (mirroring
/// `AppSnackBar`, `EmptyState` and `ErrorWithRetry`) so screen readers hear the
/// outcome exactly once instead of a label followed by duplicate child text.
class ResultDialog extends StatelessWidget {
  const ResultDialog({
    super.key,
    required this.title,
    this.message,
    this.content,
    this.tone = StatusTone.success,
    this.icon,
    this.actionLabel = 'OK',
    this.onAction,
  }) : assert(
          message == null || content == null,
          'Provide either message or content, not both.',
        );

  /// A short textual result used as the dialog's accessible name, e.g.
  /// 'Provider OK' or 'Connection failed'.
  final String title;

  /// Optional one-line detail shown under the title. Mutually exclusive with
  /// [content].
  final String? message;

  /// Optional richer detail (for example a column of latency/error lines).
  /// Mutually exclusive with [message].
  final Widget? content;

  /// The semantic outcome; drives both the icon colour and the announcement.
  final StatusTone tone;

  /// Overrides the default icon for [tone].
  final IconData? icon;

  final String actionLabel;

  /// Called when the action is tapped. Defaults to dismissing the dialog.
  final VoidCallback? onAction;

  /// Convenience for `showDialog(context: …, builder: …)`.
  static Future<T?> show<T extends Object?>(
    BuildContext context, {
    required String title,
    String? message,
    Widget? content,
    StatusTone tone = StatusTone.success,
    IconData? icon,
    String actionLabel = 'OK',
    VoidCallback? onAction,
  }) {
    return showDialog<T>(
      context: context,
      builder: (_) => ResultDialog(
        title: title,
        message: message,
        content: content,
        tone: tone,
        icon: icon,
        actionLabel: actionLabel,
        onAction: onAction,
      ),
    );
  }

  static IconData _iconFor(StatusTone tone) => switch (tone) {
        StatusTone.success => Icons.check_circle_outline,
        StatusTone.warning => Icons.warning_amber_rounded,
        StatusTone.danger => Icons.error_outline,
        StatusTone.info => Icons.info_outline,
        StatusTone.neutral => Icons.fact_check_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = tone.style(colors);

    return AlertDialog(
      // Name the dialog through AlertDialog.semanticLabel so the phrase lands
      // on the framework's Semantics(namesRoute: true) node and becomes the
      // dialog's accessible route name ("<Tone>: <title>"). Labelling a nested
      // Semantics(container: true) instead strands the phrase on a separate,
      // non-route boundary node: AlertDialog always supplies its own route name
      // (the generic localized "Alert" label on Android), so the result was
      // never what named the dialog. The icon + title stay ExcludeSemantics so
      // the single name is not read out twice.
      semanticLabel: '${tone.announcedTone}: $title',
      title: Semantics(
        container: true,
        child: ExcludeSemantics(
          child: Row(
            children: [
              // `dot` is the mid-tone role intended for a mark drawn directly
              // on a surface, so it contrasts with the dialog background.
              Icon(icon ?? _iconFor(tone), size: 28, color: style.dot),
              SizedBox(width: AppSpacing.xs),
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
      content: _buildContent(theme),
      actions: [
        FilledButton(
          onPressed: onAction ?? () => Navigator.of(context).pop(),
          // M3 buttons default to 40dp; keep a 48dp minimum tap target.
          style: FilledButton.styleFrom(
            minimumSize: AppTheme.buttonMinimumSize,
          ),
          child: Text(actionLabel),
        ),
      ],
    );
  }

  Widget? _buildContent(ThemeData theme) {
    final text = message;
    final extra = content;
    if (text == null && extra == null) return null;

    // The optional `content` can be a tall column of latency/error lines and
    // `message` can be a long backend error string. Inside a mainAxisSize.min
    // dialog neither has a height bound, so at large OS text scaling / with the
    // on-screen keyboard open they clip and push the 48dp action off-screen.
    // Cap and scroll the body with the shared pattern (as AsyncActionDialog
    // does) so tall detail scrolls and the action stays reachable.
    return DialogScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (text != null)
            Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          if (text != null && extra != null)
            const SizedBox(height: AppSpacing.sm),
          ?extra,
        ],
      ),
    );
  }
}
