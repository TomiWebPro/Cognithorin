import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../l10n/l10n.dart';
import '../theme/theme.dart';
import 'app_snack_bar.dart';
import 'inline_action_button.dart';

/// A themed, accessible "label + selectable value + Copy" field for secrets,
/// passkeys, tokens and other values a user needs to read or copy.
///
/// `connection_tab` and `connect_screen` hand-roll this pattern repeatedly
/// (the Password / Passkey rows, the monospace passkey box). Across the audit
/// that pattern has recurred with the same defects:
///
///  * the Copy action is a `TextButton.icon` shrunk below 48dp with
///    `minimumSize: Size.zero` / `tapTargetSize: shrinkWrap` (pass-22
///    "Copy Passkey", pass-23 password "Copy" findings);
///  * the value and label pin `fontSize: 11/12/13` and `fontFamily: monospace`
///    inline, ignoring the theme and the OS text-scaling setting;
///  * the passkey box hardcodes `colorScheme.surfaceContainerHighest` with no
///    themed radius token and has no semantics, so a screen reader never hears
///    what the value is;
///  * the decorative copy `Icon` leaks into the semantics tree;
///  * `_copyToClipboard` reports "… copied to clipboard" even when the value is
///    empty (e.g. a passkey with no password), giving false confirmation.
///
/// [CopyableValueField] fixes all of these in one place:
///
///  * the Copy action is an [InlineActionButton], so its target is >= 48dp, its
///    decorative icon is excluded and a null value yields a disabled button
///    with a spoken [emptyHint] instead of a dead affordance;
///  * the label/value are visual-only copies of a single labelled [Semantics]
///    node (the value stays [SelectableText] for manual copying), so the field
///    is announced once and coherently;
///  * typography uses `textTheme` tokens, spacing uses [AppSpacing], and the
///    value box derives its colour and radius from the ambient [ColorScheme],
///    so the field reads correctly in light and dark schemes. Monospace values
///    use [AppTypography.monospaceFamilies], which resolves to a real fixed-
///    width font on every platform (a bare `fontFamily: 'monospace'` silently
///    renders as sans-serif on iOS/macOS/Windows);
///  * copying shows themed success feedback through [AppSnackBar] only once
///    the platform clipboard confirms the write. A rejected write (e.g.
///    clipboard access denied while the app is backgrounded) shows an
///    actionable [copyErrorMessage] instead of a false "copied" confirmation,
///    and an empty value never fires at all.
///
/// Pass a [semanticLabel] when the value is a secret and should not be echoed
/// aloud (e.g. `'Passkey, available to copy'`). Per-screen adoption remains
/// with the owning depts.
class CopyableValueField extends StatelessWidget {
  const CopyableValueField({
    super.key,
    required this.label,
    required this.value,
    this.semanticLabel,
    this.monospace = true,
    this.maxLines,
    this.actionLabel = 'Copy',
    this.copiedMessage,
    this.emptyHint = 'Nothing to copy',
    this.copyErrorMessage = 'Could not copy — select the value to copy it manually',
  }) : assert(label != '', 'label must not be empty');

  /// The visible field name, e.g. 'Password' or 'Passkey'. It also names the
  /// Copy action's accessible label ('Copy Passkey').
  final String label;

  /// The value to display and copy. When empty the Copy action is disabled and
  /// no success toast is shown.
  final String value;

  /// Overrides the default `'$label: $value'` announcement. Use this for
  /// secrets that should not be spoken aloud, e.g.
  /// `'Passkey, available to copy'`.
  final String? semanticLabel;

  /// Whether the value uses the monospace font family. Defaults to true, which
  /// suits passkeys, tokens and identifiers.
  final bool monospace;

  /// Optional maximum number of lines for the value before it is ellipsised.
  /// Leave null to let a long passkey wrap freely.
  final int? maxLines;

  /// Visible label of the Copy action, e.g. 'Copy' or 'Copy Passkey'.
  final String actionLabel;

  /// Overrides the default `'$label copied to clipboard'` success message.
  final String? copiedMessage;

  /// Spoken hint exposed when the value is empty and Copy is disabled.
  final String emptyHint;

  /// Friendly, actionable message shown when the platform clipboard rejects
  /// the write (e.g. access denied). The value stays [SelectableText], so
  /// telling the user they can still select it offers a real recovery path.
  final String copyErrorMessage;

  Future<void> _copy(BuildContext context) async {
    if (value.isEmpty) return; // Never confirm a copy that did nothing.
    try {
      // Clipboard.setData is a platform call and can fail (e.g. Android 10+
      // denies clipboard access while the app is in the background). Awaiting
      // it means a rejected write is never reported as a success.
      await Clipboard.setData(ClipboardData(text: value));
    } catch (_) {
      if (!context.mounted) return;
      AppSnackBar.show(
        context,
        message: tr(copyErrorMessage),
        kind: AppFeedback.error,
      );
      return;
    }
    if (!context.mounted) return;
    AppSnackBar.show(
      context,
      message: copiedMessage ?? tr('{0} copied to clipboard', [label]),
      kind: AppFeedback.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasValue = value.isNotEmpty;

    final valueStyle = theme.textTheme.bodyMedium?.copyWith(
      // Leave `fontFamily` null and let the ordered fallback list pick the
      // first monospace family installed on the current platform. A bare
      // `fontFamily: 'monospace'` is a no-op on iOS/macOS/Windows, where secrets
      // then rendered in the default sans-serif.
      fontFamilyFallback: monospace ? AppTypography.monospaceFamilies : null,
      color: hasValue ? colors.onSurface : colors.onSurfaceVariant,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // One labelled node speaks the field once; the label/value visuals are
        // excluded so they are not announced a second time. The value stays
        // selectable for manual copying. This mirrors DetailRow/EmptyState.
        Semantics(
          container: true,
          label: semanticLabel ?? '$label: ${hasValue ? value : tr('empty')}',
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                  ),
                  child: hasValue
                      ? SelectableText(
                          value,
                          maxLines: maxLines,
                          style: valueStyle,
                        )
                      : Text('—', style: valueStyle),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xxs),
        // Keep the action outside the labelled node so it stays an
        // individually actionable, correctly-named control for assistive tech.
        Align(
          alignment: Alignment.centerRight,
          child: InlineActionButton(
            icon: Icons.copy,
            label: tr(actionLabel),
            semanticLabel: tr('Copy {0}', [label]),
            onPressed: hasValue ? () => _copy(context) : null,
            disabledHint: hasValue ? null : tr(emptyHint),
          ),
        ),
      ],
    );
  }
}
