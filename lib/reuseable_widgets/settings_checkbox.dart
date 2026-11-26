import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'status_indicator.dart';

/// A themed, accessible label + checkbox row for settings and config forms.
///
/// Checkboxes are the one form control in the app that still had no shared
/// counterpart: switches, sliders, chips, text fields and buttons all have a
/// themed, accessible wrapper in this dept, but config forms hand-roll a bare
/// `CheckboxListTile`. Across the audit that pattern has recurred with the same
/// defects (the boolean fields of the configure-app dialog are the canonical
/// example, #451):
///
///  * `dense: true` plus `CheckboxListTile`'s reduced vertical padding gives a
///    sub-48dp tap target, failing Material 3 / WCAG 2.5.8 — and the theme-level
///    48dp button/`IconButton` defaults (pass 33) do not cover it;
///  * the label/helper text pin raw `fontSize: 13/11` literals, ignoring the
///    text theme and the OS text-scaling accessibility setting;
///  * the box colour is left to the framework default, so it ignores the
///    ambient [ColorScheme] and can look wrong in dark mode;
///  * the label is a separate semantics node from the checkbox, so assistive
///    technology announces a context-free "checkbox, checked" with no idea
///    what it controls.
///
/// [SettingsCheckbox] fixes all four in one place, mirroring [SettingsSwitch]:
///
///  * a real [Checkbox] keeps its default padded (>= 48dp) tap target — never
///    `dense`/`shrinkWrap`/compact density — so the whole control is reachable;
///  * [MergeSemantics] folds the label (and optional helper text) into the
///    checkbox's own node, so it announces e.g. "Verbose logging, checkbox,
///    checked" and stays toggleable;
///  * the checked fill uses `colorScheme.primary` with an `onPrimary` check
///    mark — a guaranteed-contrast pair in both light and dark schemes — and
///    the unchecked outline uses `colorScheme.outline`; a disabled box
///    (null [onChanged]) is muted in every state so it is never mistaken for a
///    live control, even when checked;
///  * typography uses `textTheme` tokens and spacing uses [AppSpacing];
///  * the whole row — label and helper text included — is tappable, exactly
///    like Material's `CheckboxListTile`, so a user who taps the large, obvious
///    text label (rather than the small box) still toggles the setting. The
///    [Checkbox] keeps its own handler too; Flutter's gesture arena gives a tap
///    directly on the box to the checkbox and a tap anywhere else to the row,
///    so either gesture toggles exactly once. Both handlers live inside the
///    [MergeSemantics] boundary, so assistive technology still sees one toggle
///    node, not a separate inert "button".
///
/// A null [onChanged] renders a disabled checkbox; use [helperText] to explain
/// why it cannot be toggled. An optional decorative [icon] can be tinted with
/// a semantic [iconTone] (it is excluded from the semantics tree because the
/// [label] already names the control).
///
/// Per-screen adoption remains with each owning dept.
class SettingsCheckbox extends StatelessWidget {
  const SettingsCheckbox({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.helperText,
    this.icon,
    this.iconTone,
    this.checkboxFirst = true,
    this.padding = const EdgeInsets.symmetric(vertical: AppSpacing.xs),
  });

  /// The visible label, which is merged into the checkbox's accessible name,
  /// e.g. 'Verbose logging' or 'Require authentication'.
  final String label;

  /// The current checked state.
  final bool value;

  /// Called with the new value when toggled. Pass null for a disabled checkbox.
  final ValueChanged<bool>? onChanged;

  /// Optional secondary line, e.g. 'Unavailable without an API key', used to
  /// explain a disabled checkbox or add context to the label. It is merged into
  /// the same semantics node as the label.
  final String? helperText;

  /// Optional leading/trailing decorative icon. Excluded from the semantics
  /// tree because [label] already names the control.
  final IconData? icon;

  /// Optional semantic role used to tint [icon] with a theme-derived colour
  /// (e.g. warning for a risky option). Ignored when [icon] is null. Falls back
  /// to `onSurfaceVariant` when omitted.
  final StatusTone? iconTone;

  /// Whether the checkbox appears before the label (the Material convention,
  /// and the default) or after it. Defaults to true.
  final bool checkboxFirst;

  /// Padding around the whole row. Defaults to the tight vertical rhythm from
  /// [AppSpacing].
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final enabled = onChanged != null;

    final labelStyle = theme.textTheme.bodyLarge?.copyWith(
      color: enabled
          ? colors.onSurface
          : colors.onSurface.withValues(alpha: AppTheme.disabledLabelAlpha),
      fontWeight: FontWeight.w500,
    );
    final helperStyle = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );

    final checkbox = Checkbox(
      value: value,
      // `Checkbox.onChanged` is typed `ValueChanged<bool?>` even for a
      // non-tristate box; the value is never null here, so adapt to the
      // caller-friendly non-null callback.
      onChanged: enabled ? (v) => onChanged!(v ?? value) : null,
      // Guaranteed-contrast pair from the ambient scheme: `primary` fill with
      // an `onPrimary` check mark reads correctly in both light and dark. The
      // unchecked box uses a visible scheme-derived outline.
      //
      // Every state is resolved explicitly — including `WidgetState.disabled`.
      // The old local colours ignored it, so a *checked but disabled* box was
      // painted with the full `primary`/`onPrimary` enabled pair and looked
      // identical to a live control: the disabled state was not conveyed at
      // all, contradicting this widget's own "a null onChanged renders a
      // disabled checkbox" contract and bypassing the muted disabled roles
      // the app's `checkboxTheme` defines. Resolve the disabled state to a
      // muted surface fill, a low-emphasis check and a muted outline so it is
      // unmistakably inactive in both light and dark, while enabled boxes keep
      // the strong, guaranteed-contrast pair. All values come from the
      // ambient [ColorScheme]/[AppTheme] tokens — no new raw literals.
      fillColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.disabled)) {
          return colors.surfaceContainerHighest;
        }
        return states.contains(WidgetState.selected) ? colors.primary : null;
      }),
      checkColor: enabled
          ? colors.onPrimary
          : colors.onSurface.withValues(alpha: AppTheme.disabledContentAlpha),
      side: BorderSide(
        color: !enabled
            ? colors.onSurface.withValues(alpha: AppTheme.disabledContentAlpha)
            : value
            ? colors.primary
            : colors.outline,
        width: 2,
      ),
      // Deliberately no `visualDensity: compact` / shrinkWrap / dense: the
      // default padded target is >= 48dp, which is the whole point of this
      // widget (#451).
    );

    final visualIcon = icon == null
        ? null
        : ExcludeSemantics(
            child: Icon(
              icon,
              size: 18,
              color: iconTone?.style(colors).dot ?? colors.onSurfaceVariant,
            ),
          );

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: labelStyle),
        if (helperText != null) ...[
          const SizedBox(height: AppSpacing.xxs),
          Text(helperText!, style: helperStyle),
        ],
      ],
    );

    return MergeSemantics(
      // Make the entire row tappable, not just the Checkbox box: the visible
      // label is by far the largest target and users expect tapping it to
      // toggle the setting (the behaviour of Material's CheckboxListTile).
      // The InkWell is INSIDE MergeSemantics so its tap action and the
      // Checkbox's toggle action fold into the one accessible node. A direct
      // tap on the box is claimed by the Checkbox's own recognizer (the real
      // handler above); a tap anywhere else is claimed by this InkWell.
      // Exactly one of them fires, so a tap never toggles twice.
      //
      // The row must NOT be a second keyboard Tab stop. `Checkbox` builds its
      // own `FocusableActionDetector` focus node, so a focusable `InkWell`
      // here gave one logical control two Tab stops: Enter on the row toggled
      // it on, Tab then landed on the inner box (same control), and a second
      // Enter silently toggled it back off (WCAG 2.4.3 focus order). Setting
      // `canRequestFocus: false` leaves the box's focus node as the single
      // keyboard stop — it already paints the focus ring and handles
      // Enter/Space through `ActivateIntent` — while the whole row stays
      // pointer-tappable. Mirrors the single-visible-focus-stop fix for the
      // Settings sidebar (UX-REVIEW #303 regression).
      child: InkWell(
        canRequestFocus: false,
        onTap: enabled ? () => onChanged!(!value) : null,
        child: Padding(
          padding: padding,
          child: Row(
            children: [
              if (checkboxFirst) ...[
                checkbox,
                if (visualIcon != null) ...[
                  visualIcon,
                  const SizedBox(width: AppSpacing.xxs),
                ],
                Expanded(child: text),
              ] else ...[
                Expanded(child: text),
                if (visualIcon != null) ...[
                  const SizedBox(width: AppSpacing.xxs),
                  visualIcon,
                ],
                checkbox,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
