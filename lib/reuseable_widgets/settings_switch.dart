import 'package:flutter/material.dart';

import '../theme/app_look.dart';
import '../theme/look_tag.dart';
import '../theme/theme.dart';
import 'status_indicator.dart';

/// A themed, accessible label + toggle row for settings.
///
/// Almost every settings screen hand-rolls this as a `Row` of a sibling label
/// `Text` and a bare [Switch]. Across the audit that pattern has recurred with
/// the same five defects:
///
///  * the label is a separate semantics node, so assistive technology announces
///    a context-free "switch, on/off" with no idea what it controls (pass-9
///    `agents_tab` finding, pass-1 `security_tab` finding);
///  * `materialTapTargetSize: shrinkWrap` in a 32px box gives a sub-48dp target
///    (pass-2 `agents_tab`/`apps_tab` findings);
///  * the on-state is tinted with a hardcoded `Colors.green` / orange, ignoring
///    dark mode and contrast (pass-10 `_buildPauseToggle` finding);
///  * a disabled switch (`onChanged: null`) shows no reason why it cannot be
///    toggled (pass-21 `security_tab` finding);
///  * the label pins `fontSize: 13`, ignoring the text theme and OS text
///    scaling.
///
/// [SettingsSwitch] fixes all five in one place, mirroring how
/// [SwitchListTile] uses [MergeSemantics]:
///
///  * [MergeSemantics] folds the label (and optional helper text) into the
///    switch's own toggle node, so it announces e.g. "Notes Tab, switch, on"
///    and stays toggleable;
///  * the [Switch] keeps the default padded (>= 48dp) tap target — never
///    `shrinkWrap`;
///  * the on-state colours come from the ambient [ColorScheme] (or an optional
///    semantic [activeTone]), so they read correctly in light and dark;
///  * a [helperText] explains a disabled state;
///  * typography uses `textTheme` tokens and spacing uses [AppSpacing];
///  * the whole row — label and helper text included — is tappable, exactly
///    like Material's `SwitchListTile`, so a user who taps the large, obvious
///    text label (rather than the small thumb) still toggles the setting. The
///    `Switch` keeps its own handler too; Flutter's gesture arena gives a tap
///    directly on the thumb to the switch and a tap anywhere else to the row,
///    so either gesture toggles exactly once. Both handlers live inside the
///    [MergeSemantics] boundary, so assistive technology still sees one toggle
///    node, not a separate inert "button".
///
/// Pass a null [onChanged] to render a disabled switch. Per-screen adoption
/// remains with each owning dept.
class SettingsSwitch extends StatelessWidget {
  const SettingsSwitch({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.helperText,
    this.icon,
    this.iconTone,
    this.activeTone,
    this.padding = const EdgeInsets.symmetric(vertical: AppSpacing.xs),
  });

  /// The visible label, which doubles as the switch's accessible name, e.g.
  /// 'Notes Tab' or 'Resume Agent'.
  final String label;

  /// The current on/off state.
  final bool value;

  /// Called with the new value when toggled. Pass null for a disabled switch.
  final ValueChanged<bool>? onChanged;

  /// Optional secondary line, e.g. 'Unavailable: no cipher installed', used to
  /// explain a disabled switch or add context to the label. It is merged into
  /// the same semantics node as the label.
  final String? helperText;

  /// Optional leading decorative icon. Excluded from the semantics tree
  /// because [label] already names the control.
  final IconData? icon;

  /// Optional semantic role used to tint [icon] with a theme-derived colour
  /// (e.g. success/warning for an active/paused state). Ignored when [icon] is
  /// null. Falls back to `onSurfaceVariant` when omitted.
  final StatusTone? iconTone;

  /// Optional semantic role for the on-state of the switch. When supplied, the
  /// thumb/track use that tone's theme-derived colours instead of the scheme's
  /// primary colours (e.g. success for an "active" agent).
  final StatusTone? activeTone;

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

    final activeStyle = activeTone?.style(colors);
    final activeThumb = activeStyle?.dot ?? colors.primary;
    final activeTrack = activeStyle?.container ?? colors.primaryContainer;
    // The Apple look has one switch everywhere; leave its colours to the theme.
    final themed =
        activeTone == null &&
        LookTag.of(context) == AppLook.appleDefault;

    return MergeSemantics(
      // Make the entire row tappable, not just the Switch thumb: the visible
      // label is by far the largest target and users expect tapping it to
      // toggle the setting (the behaviour of Material's SwitchListTile).
      // The InkWell is INSIDE MergeSemantics so its tap action and the Switch's
      // toggle action fold into the one accessible node. A direct tap on the
      // thumb is claimed by the Switch's own recognizer (the real onChanged
      // below); a tap anywhere else is claimed by this InkWell. Exactly one
      // of them fires, so a tap never toggles twice.
      //
      // The row must NOT be a second keyboard Tab stop. `Switch` builds its
      // own `FocusableActionDetector` focus node, so a focusable `InkWell`
      // here gave one logical control two Tab stops: Enter on the row toggled
      // it on, Tab then landed on the inner thumb (same control), and a
      // second Enter silently toggled it back off (WCAG 2.4.3 focus order).
      // `canRequestFocus: false` leaves the switch's focus node as the single
      // keyboard stop — it paints the focus ring and handles Enter/Space via
      // `ActivateIntent` — while the whole row stays pointer-tappable.
      // Mirrors the single-visible-focus-stop fix for the Settings sidebar
      // (UX-REVIEW #303 regression).
      child: InkWell(
        canRequestFocus: false,
        onTap: enabled ? () => onChanged!(!value) : null,
        child: Padding(
          padding: padding,
          child: Row(
            children: [
              if (icon != null) ...[
                ExcludeSemantics(
                  child: Icon(
                    icon,
                    size: 18,
                    color:
                        iconTone?.style(colors).dot ?? colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label, style: labelStyle),
                    if (helperText != null) ...[
                      const SizedBox(height: AppSpacing.xxs),
                      Text(helperText!, style: helperStyle),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Switch(
                value: value,
                onChanged: onChanged,
                activeThumbColor: themed ? null : activeThumb,
                activeTrackColor: themed ? null : activeTrack,
                // Deliberately no `shrinkWrap`: the default padded target is
                // >= 48dp, which is required for an interactive toggle.
              ),
            ],
          ),
        ),
      ),
    );
  }
}
