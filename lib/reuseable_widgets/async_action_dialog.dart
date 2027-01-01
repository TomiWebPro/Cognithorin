import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';
import 'dialog_scroll_view.dart';
import 'loading_button.dart';
import 'status_banner.dart';
import 'status_indicator.dart';

/// A themed form dialog that performs async work without losing the user's
/// input.
///
/// Across the audit a single defective pattern kept recurring in the
/// create/save dialogs (notes #463, alarms #470, the view/edit-note Save #432,
/// the settings-shell dialogs #431 and `apps_tab._configureApp` #396). The
/// primary action is written as:
///
/// ```dart
/// onPressed: () async {
///   Navigator.pop(ctx);              // dialog + its controllers torn down
///   setState(() => _items.insert(0, optimisticItem));
///   try {
///     await api.post(...);           // write happens *after* the pop
///   } catch (e) {
///     // only removes the optimistic row + a transient SnackBar: the typed
///     // title/content/max are already gone, so retry means retyping all of it
///   }
/// }
/// ```
///
/// The same dialogs also create `TextEditingController`s in `showDialog`'s
/// builder and never dispose them (#322/#315), pin `fontSize: 13` and
/// `isDense: true` on their fields, and flash the result away before the user
/// can read it.
///
/// [AsyncActionDialog] fixes the whole class in one place:
///
///  * [onConfirm] runs **while the dialog is still mounted**; the route is
///    popped only on success, so on failure every controller still holds what
///    the user typed and the form is ready to retry;
///  * the confirm action is a [LoadingButton] — its label never disappears, it
///    shows a themed in-progress spinner, keeps a >= 48dp target and blocks
///    double submission;
///  * a failure is rendered as an inline, themed [StatusBanner] pinned just
///    above the actions — outside the scrollable form, so it stays visible even
///    on a tall form or with the keyboard open — and as a live region, so the
///    error is announced too, instead of a transient SnackBar;
///  * [controllers] created for the form are disposed when the dialog closes,
///    once, regardless of how it closes (confirm / cancel / barrier);
///  * [content] is wrapped in [DialogScrollView] by default so a taller form
///    (or the on-screen keyboard at large OS text scaling) scrolls instead of
///    overflowing, with the child's own semantics left untouched;
///  * the OS back gesture / barrier tap cannot dismiss a request in flight
///    ([PopScope]), so an async write is never orphaned by a stray back.
///
/// Ownership of the *fields* stays with the calling screen — pass them as
/// [content] using your dept's themed inputs and pass their controllers in
/// [controllers] so this widget owns their lifecycle. Do not dispose those
/// controllers yourself.
class AsyncActionDialog extends StatefulWidget {
  const AsyncActionDialog({
    super.key,
    required this.title,
    required this.content,
    required this.onConfirm,
    this.confirmLabel = 'Save',
    this.busyLabel = 'Saving…',
    this.cancelLabel = 'Cancel',
    this.controllers = const <TextEditingController>[],
    this.scrollContent = true,
    this.semanticLabel,
    this.formatError,
  }) : assert(title != '', 'title must not be empty');

  /// The dialog's title, also its accessible name (unless [semanticLabel] is
  /// supplied), e.g. 'Create Note'.
  final String title;

  /// The form body. It is kept mounted for the whole request, so any
  /// controllers it uses retain their values if [onConfirm] fails.
  final Widget content;

  /// Performs the write. Called while the dialog is mounted. A returned
  /// `Future` that completes means success (the dialog then pops with `true`);
  /// an thrown error is caught, formatted and shown inline so the user can
  /// retry without retyping.
  final Future<void> Function() onConfirm;

  /// Visible label of the confirming action, e.g. 'Create' or 'Save'.
  final String confirmLabel;

  /// Label shown on the confirm action while [onConfirm] is in flight.
  final String busyLabel;

  /// Label of the cancelling action.
  final String cancelLabel;

  /// Controllers created for [content]. They are disposed once when this
  /// dialog closes; the caller must not dispose them again.
  final List<TextEditingController> controllers;

  /// Whether to cap and scroll [content] to a fraction of the viewport.
  /// Defaults to true so a tall form never overflows the dialog.
  final bool scrollContent;

  /// Overrides the default accessible name ([title]).
  final String? semanticLabel;

  /// Optional formatter turning a caught error into a short, friendly message.
  /// Falls back to [defaultErrorMessage] when omitted.
  final String Function(Object error)? formatError;

  /// Converts a caught error into a readable inline message.
  ///
  /// Delegates to the shared [AppErrorMessage] formatter — the app's single
  /// source of truth for friendly error wording — so this dialog can never
  /// drift from the snackbars/banners that use the same helper.
  static String defaultErrorMessage(Object error) =>
      AppErrorMessage.friendly(error);

  /// Shows the dialog and returns `true` only when [onConfirm] succeeded.
  /// A cancel, barrier dismissal or failure returns `false`.
  static Future<bool> show(
    BuildContext context, {
    required String title,
    required Widget content,
    required Future<void> Function() onConfirm,
    String confirmLabel = 'Save',
    String busyLabel = 'Saving…',
    String cancelLabel = 'Cancel',
    List<TextEditingController> controllers = const <TextEditingController>[],
    bool scrollContent = true,
    String? semanticLabel,
    String Function(Object error)? formatError,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AsyncActionDialog(
        title: title,
        content: content,
        onConfirm: onConfirm,
        confirmLabel: confirmLabel,
        busyLabel: busyLabel,
        cancelLabel: cancelLabel,
        controllers: controllers,
        scrollContent: scrollContent,
        semanticLabel: semanticLabel,
        formatError: formatError,
      ),
    );
    return confirmed ?? false;
  }

  @override
  State<AsyncActionDialog> createState() => _AsyncActionDialogState();
}

class _AsyncActionDialogState extends State<AsyncActionDialog> {
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    // The dialog route owns these controllers (they were created for its
    // form), so release them here no matter how the route closes.
    for (final controller in widget.controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy) return; // Block double submission while a write is in flight.
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onConfirm();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error =
            (widget.formatError ?? AsyncActionDialog.defaultErrorMessage)(error);
        _busy = false;
      });
      return; // Keep the dialog (and every controller's value) for a retry.
    }
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  Widget _buildContent() {
    final sized = SizedBox(width: double.maxFinite, child: widget.content);
    final form = widget.scrollContent ? DialogScrollView(child: sized) : sized;

    // Pin the failure banner OUTSIDE the scrollable form, directly above the
    // actions. Inside the scroll view a long form (or the on-screen keyboard at
    // a large OS text scale) can leave the error below the fold: assistive tech
    // hears its live-region announcement, but a sighted user sees no visible
    // feedback and cannot tell why the confirm did nothing. Keeping it here
    // makes the error always visible and reachable while the form still
    // scrolls. It remains a single danger-toned StatusBanner live region, so
    // the spoken announcement is unchanged.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Flexible lets the capped form give up height to the pinned banner
        // instead of overflowing the dialog's own max-height constraint.
        Flexible(child: form),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.sm),
          StatusBanner(message: _error!, tone: StatusTone.danger),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return PopScope(
      // Do not let a back gesture/barrier tap tear down a request in flight.
      canPop: !_busy,
      child: AlertDialog(
        // Name the dialog through AlertDialog.semanticLabel so the phrase lands
        // on the framework's Semantics(namesRoute: true) node and becomes the
        // dialog's accessible route name, matching ConfirmDialog/ResultDialog.
        // Labelling a nested Semantics(container: true) instead strands the
        // phrase on a separate, non-route boundary node: AlertDialog always
        // supplies its own route name (the generic localized "Alert" label on
        // Android), so the title was never what named the dialog. The visual
        // title stays ExcludeSemantics so the single name is not read twice.
        semanticLabel: widget.semanticLabel ?? widget.title,
        title: Semantics(
          container: true,
          child: ExcludeSemantics(
            child: Text(
              widget.title,
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        content: _buildContent(),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(false),
            style: TextButton.styleFrom(
              minimumSize: AppTheme.buttonMinimumSize,
            ),
            child: Text(tr(widget.cancelLabel)),
          ),
          LoadingButton(
            label: tr(widget.confirmLabel),
            busyLabel: tr(widget.busyLabel),
            busy: _busy,
            onPressed: _confirm,
          ),
        ],
      ),
    );
  }
}
